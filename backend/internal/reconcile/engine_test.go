package reconcile

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"testing"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

const scope = "demo#test"

var v1 = domain.Versioned{Version: 1}

type records struct {
	rows         map[repository.Key]any
	events       []mutation.Audit
	beforeCommit func()
}

func (s *records) Get(_ context.Context, k repository.Key, dst any) error {
	v, ok := s.rows[k]
	if !ok {
		return repository.ErrNotFound
	}
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return json.Unmarshal(raw, dst)
}

// One row per page forces all three queries to follow continuations.
func (s *records) QueryPage(_ context.Context, table repository.Table, pk, after string, _ int32, dst any) (string, error) {
	var keys []string
	for k := range s.rows {
		if k.Table == table && k.PK == pk && k.SK > after {
			keys = append(keys, k.SK)
		}
	}
	if len(keys) == 0 {
		return "", nil
	}
	sk := slices.Min(keys)
	raw, err := json.Marshal([]any{s.rows[key(table, pk, sk)]})
	if err != nil {
		return "", err
	}
	return sk, json.Unmarshal(raw, dst)
}

func (s *records) Transact(ctx context.Context, writes []repository.Write) error {
	if s.beforeCommit != nil {
		s.beforeCommit()
		s.beforeCommit = nil
	}
	seen := make(map[repository.Key]bool)
	for _, w := range writes {
		if seen[w.Key] {
			return errors.New("two actions on one key")
		}
		seen[w.Key] = true
		var row domain.Versioned
		err := s.Get(ctx, w.Key, &row)
		if w.Action == repository.Create {
			if err != repository.ErrNotFound {
				return repository.ErrConflict
			}
		} else if err != nil || row.Version != w.Version {
			return repository.ErrConflict
		}
	}
	for _, w := range writes {
		switch w.Action {
		case repository.Create, repository.Replace:
			s.rows[w.Key] = w.Value
		case repository.Delete:
			delete(s.rows, w.Key)
		}
		if w.Key.Table == repository.InventoryEvents {
			s.events = append(s.events, w.Value.(mutation.Audit))
		}
	}
	return nil
}

func demandKey(id string) repository.Key { return key(repository.Demands, scope, id+"#BLANKET") }
func commitmentKey(id, mission string) repository.Key {
	return key(repository.Commitments, scope+"#"+id+"#BLANKET", mission)
}
func missionKey(id string) repository.Key { return key(repository.Missions, scope, id) }

func (s *records) location(id, urgency string, need, committed int64, lat float64) {
	s.rows[key(repository.Shelters, scope, id)] = domain.Shelter{Versioned: v1, ShelterID: id, Open: true, Lat: &lat, Lng: new(float64)}
	status := domain.Ready
	if committed > need {
		status = domain.Pending
	}
	s.rows[demandKey(id)] = domain.Demand{Versioned: v1, ShelterID: id, ItemType: domain.Blanket, Urgency: urgency, OutstandingNeed: need, Committed: committed, ReconcileStatus: status}
}

func fixture() (*records, Engine) {
	s := &records{rows: make(map[repository.Key]any)}
	s.location("source", "HIGH", 2, 10, 0)
	s.rows[key(repository.Users, scope, "vol")] = domain.User{Versioned: v1, UserID: "vol", CognitoSub: "vol", Role: domain.Volunteer, Active: true}
	s.rows[missionKey("a")] = domain.Mission{Versioned: v1, MissionID: "a", VolunteerID: "vol", ItemType: domain.Blanket, PointID: "point",
		Status: domain.InTransit, InitialQty: 10, RemainingCargo: 10, PlanVersion: 2, AcknowledgedVersion: 2,
		Stops:           []domain.Stop{{StopID: "original", ShelterID: "source", RemainingQty: 10}},
		PendingReceipts: []domain.PendingReceipt{{ReceiptID: "receipt", PlanVersion: 2, ShelterID: "source", StopID: "original"}},
	}
	s.rows[commitmentKey("source", "a")] = domain.Commitment{Versioned: v1, MissionID: "a", PlanVersion: 1, RemainingQty: 10}
	return s, Engine{Store: s, Query: s}
}

func TestReleaseWholeReservationBeforeTransit(t *testing.T) {
	s, e := fixture()
	s.location("source", "HIGH", 12, 14, 0)
	s.rows[missionKey("z")] = domain.Mission{Versioned: v1, MissionID: "z", ItemType: domain.Blanket, Status: domain.Reserved,
		PointID: "p", BatchID: "batch", BundleID: "bundle", InitialQty: 4, PlanVersion: 1,
		Stops: []domain.Stop{{StopID: "z", ShelterID: "source", RemainingQty: 4}}}
	s.rows[commitmentKey("source", "z")] = domain.Commitment{Versioned: v1, MissionID: "z", PlanVersion: 1, RemainingQty: 4}
	batchKey := key(repository.Batches, scope+"#p", "batch")
	bundleKey := key(repository.Bundles, scope+"#p", "bundle")
	s.rows[batchKey] = domain.Batch{Versioned: v1, PointID: "p", BatchID: "batch", ItemType: domain.Blanket, DonatedQty: 14, Reserved: 4, InTransit: 10}
	s.rows[bundleKey] = domain.Bundle{Versioned: v1, PointID: "p", BatchID: "batch", BundleID: "bundle", ItemType: domain.Blanket, Status: domain.Reserved, MissionID: "z", Quantity: 4}
	d, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr")
	if err != nil || d.Committed != 10 || d.ReconcileStatus != domain.Ready {
		t.Fatal(d, err)
	}
	if s.rows[missionKey("a")].(domain.Mission).Version != 1 || s.rows[missionKey("z")].(domain.Mission).Status != domain.Cancelled ||
		s.rows[commitmentKey("source", "z")] != nil || s.rows[bundleKey].(domain.Bundle).Status != domain.Available {
		t.Fatal(s.rows)
	}
	stock := s.rows[batchKey].(domain.Batch)
	if stock.Available != 4 || stock.Reserved != 0 || stock.InTransit != 10 || len(s.events) != 1 {
		t.Fatal(stock, s.events)
	}
}

func TestRerouteRanksAndLimitsStopsAndPreservesHistory(t *testing.T) {
	s, e := fixture()
	for _, id := range []string{"y", "z", "x"} {
		s.location(id, "HIGH", 1, 0, 1)
	}
	s.location("a", "HIGH", 2, 0, 2)
	s.location("b", "MEDIUM", 8, 0, 0)
	for range 2 {
		d, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr")
		if err != nil || d.Committed != 2 || d.ReconcileStatus != domain.Ready {
			t.Fatal(d, err)
		}
	}
	m := s.rows[missionKey("a")].(domain.Mission)
	if !validTransit(m) || m.PlanVersion != 3 || m.AcknowledgedVersion != 2 || len(m.Stops) != 5 || m.UnassignedQty != 3 ||
		len(m.PendingReceipts) != 1 || m.PendingReceipts[0].PlanVersion != 2 || len(s.events) != 1 {
		t.Fatal(m, s.events)
	}
	for i, id := range []string{"source", "x", "y", "z", "a"} {
		c := s.rows[commitmentKey(id, "a")].(domain.Commitment)
		if m.Stops[i].ShelterID != id || c.RemainingQty != m.Stops[i].RemainingQty || c.PlanVersion != 3 {
			t.Fatal(m, c)
		}
	}
	if m.Stops[0].StopID != "original" || m.PlanChange == nil || m.PlanChange.PreviousStops[0].RemainingQty != 10 ||
		s.events[0].Before.(snapshot).Stops[0].RemainingQty != 10 || s.events[0].After.(snapshot).UnassignedQty != 3 {
		t.Fatal(m, s.events)
	}
}

func TestConcurrentTargetClosureRecomputesAndMergesOldCommitment(t *testing.T) {
	s, e := fixture()
	s.location("top", "HIGH", 8, 0, 1)
	s.location("second", "LOW", 6, 2, 1)
	m := s.rows[missionKey("a")].(domain.Mission)
	m.InitialQty, m.RemainingCargo = 12, 12
	m.Stops = append(m.Stops, domain.Stop{StopID: "unchanged", ShelterID: "second", RemainingQty: 2})
	s.rows[missionKey("a")] = m
	s.rows[commitmentKey("second", "a")] = domain.Commitment{Versioned: v1, MissionID: "a", PlanVersion: 1, RemainingQty: 2}
	s.beforeCommit = func() {
		k := key(repository.Shelters, scope, "top")
		top := s.rows[k].(domain.Shelter)
		top.Open = false
		top.Version++
		s.rows[k] = top
	}
	if _, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr"); err != nil {
		t.Fatal(err)
	}
	m = s.rows[missionKey("a")].(domain.Mission)
	c := s.rows[commitmentKey("second", "a")].(domain.Commitment)
	if len(s.events) != 1 || s.rows[commitmentKey("top", "a")] != nil || m.UnassignedQty != 4 || len(m.Stops) != 2 ||
		m.Stops[1].StopID != "unchanged" || c.RemainingQty != 6 || c.PlanVersion != 3 || c.Version != 2 || !validTransit(m) {
		t.Fatal(m, c)
	}
}

func TestClosedSourceMissingVolunteerAndStalledRepair(t *testing.T) {
	s, e := fixture()
	s.location("source", "HIGH", 0, 10, 0)
	s.location("other", "HIGH", 10, 0, 1)
	s.rows[key(repository.Shelters, scope, "source")] = domain.Shelter{Versioned: v1, ShelterID: "source"}
	delete(s.rows, key(repository.Users, scope, "vol"))
	c := s.rows[commitmentKey("source", "a")]
	delete(s.rows, commitmentKey("source", "a"))
	if _, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr"); err == nil ||
		s.rows[demandKey("source")].(domain.Demand).ReconcileStatus != domain.Pending {
		t.Fatal("missing commitment was ignored")
	}
	s.rows[commitmentKey("source", "a")] = c
	d, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr")
	m := s.rows[missionKey("a")].(domain.Mission)
	if err != nil || d.Committed != 0 || d.ReconcileStatus != domain.Ready || len(m.Stops) != 0 || m.UnassignedQty != 10 || len(m.PendingReceipts) != 1 {
		t.Fatal(d, err, m)
	}
}

func TestCoordinatorReassignAndReplay(t *testing.T) {
	s, e := fixture()
	if _, err := e.Run(t.Context(), scope, "source", domain.Blanket, "corr"); err != nil {
		t.Fatal(err)
	}
	s.location("dest", "HIGH", 3, 0, 1)
	u := domain.User{Versioned: v1, UserID: "coord", CognitoSub: "coord", Active: true, Role: domain.Coordinator}
	s.rows[key(repository.Users, scope, u.UserID)] = u
	const request = "10a1da8c-5d9a-4391-ac26-c8d61967b3f5"
	reassign := func(user domain.User, body string) (domain.IdempotencyResult, error) {
		return e.Reassign(t.Context(), domain.Actor{Scope: scope, User: user}, "a", request, "corr", []byte(body))
	}
	body := `{"qty":3,"shelterId":"dest","expectedVersion":2}`
	if _, err := reassign(s.rows[key(repository.Users, scope, "vol")].(domain.User), body); err == nil {
		t.Fatal("volunteer reassigned cargo")
	}
	for _, bad := range []string{strings.Replace(body, "3", "4", 1), strings.Replace(body, "3", `3,"qty":3`, 1), strings.Replace(body, "2", "1", 1)} {
		if _, err := reassign(u, bad); err == nil {
			t.Fatal("accepted", bad)
		}
	}
	result, err := reassign(u, body)
	if err != nil || result.StatusCode != 200 {
		t.Fatal(result, err)
	}
	replay, err := reassign(u, `{"expectedVersion":2,"qty":3,"shelterId":"dest"}`)
	if err != nil || result != replay || len(s.events) != 2 {
		t.Fatal(result, replay, err)
	}
	if _, err := reassign(u, strings.Replace(body, "3", "2", 1)); err == nil {
		t.Fatal("reused key accepted")
	}
	m := s.rows[missionKey("a")].(domain.Mission)
	if !validTransit(m) || m.UnassignedQty != 5 || m.PlanVersion != 4 || m.AcknowledgedVersion != 2 ||
		m.PlanChange.PreviousUnassignedQty != 8 || !strings.Contains(m.PlanChange.Reason, "dest") ||
		s.rows[commitmentKey("source", "a")].(domain.Commitment).PlanVersion != 3 {
		t.Fatal(m)
	}
}

func TestCapacityLookaheadWithinUrgency(t *testing.T) {
	tx := change{m: domain.Mission{ItemType: domain.Blanket}}
	var targets []target
	for _, id := range []string{"a", "b", "c", "d", "e", "f"} {
		targets = append(targets, target{shelter: domain.Shelter{Versioned: v1, ShelterID: id, Open: true}, demand: domain.Demand{Versioned: v1, ShelterID: id, ItemType: domain.Blanket, OutstandingNeed: 1, ReconcileStatus: domain.Ready, Urgency: "HIGH"}})
	}
	targets[5].demand.OutstandingNeed = 40
	got := tx.chooseStops(targets, 40)
	if len(got) != 5 || got[4].shelter.ShelterID != "f" || got[0].shelter.ShelterID != "a" {
		t.Fatal(got)
	}
	targets[5].demand.Urgency = "LOW"
	if got := tx.chooseStops(targets, 40); len(got) != 5 || got[4].shelter.ShelterID != "e" {
		t.Fatal(got)
	}
}

func TestMultipleTransitCommitmentsKeepVerifiedSuffix(t *testing.T) {
	s, e := fixture()
	s.location("source", "HIGH", 3, 30, 0)
	s.location("dest", "HIGH", 27, 0, 1)
	for _, id := range []string{"b", "c"} {
		m := s.rows[missionKey("a")].(domain.Mission)
		m.MissionID = id
		s.rows[missionKey(id)] = m
		s.rows[commitmentKey("source", id)] = domain.Commitment{Versioned: v1, MissionID: id, PlanVersion: 1, RemainingQty: 10}
	}
	d, err := e.Run(t.Context(), scope, "source", domain.Blanket, "multi")
	if err != nil || d.Committed != 3 || d.ReconcileStatus != domain.Ready || len(s.events) != 3 {
		t.Fatal(d, err, s.events)
	}
	if s.rows[demandKey("dest")].(domain.Demand).Committed != 27 {
		t.Fatal("misallocated destination")
	}
}
