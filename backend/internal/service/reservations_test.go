package service

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

const (
	scope     = "test#pilot"
	requestID = "10a1da8c-5d9a-4391-ac26-c8d61967b3f5"
)

var offer = ClaimRequest{PointID: seed.PointID, BundleID: seed.PrimaryBundleID, ShelterID: seed.PrimaryShelterID}

// Script transaction failures at the repository boundary. Actual condition
// expressions and concurrency are exercised in the DynamoDB integration tests.
type scriptedStore struct {
	rows        map[repository.Key]any
	writes      int
	beforeRead  func(repository.Key)
	beforeWrite func([]repository.Write) error
}

func (s *scriptedStore) Get(_ context.Context, k repository.Key, dest any) error {
	if s.beforeRead != nil {
		s.beforeRead(k)
	}
	v, ok := s.rows[k]
	if !ok {
		return repository.ErrNotFound
	}
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return json.Unmarshal(raw, dest)
}

func (s *scriptedStore) apply(writes []repository.Write) {
	for _, w := range writes {
		switch w.Action {
		case repository.Delete:
			delete(s.rows, w.Key)
		case repository.Create, repository.Replace:
			s.rows[w.Key] = w.Value
		}
	}
}

func (s *scriptedStore) Transact(_ context.Context, writes []repository.Write) error {
	s.writes++
	if s.beforeWrite != nil {
		if err := s.beforeWrite(writes); err != nil {
			return err
		}
	}
	s.apply(writes)
	return nil
}

func fixture(t *testing.T) (*scriptedStore, domain.Actor) {
	t.Helper()
	store := &scriptedStore{rows: make(map[repository.Key]any)}
	subjects := seed.Subjects{Volunteer: "alice", SecondVolunteer: "bob", Coordinator: "cam", ShelterManager: "sal"}
	if err := seed.Pilot(t.Context(), store, scope, subjects); err != nil {
		t.Fatal(err)
	}
	store.writes = 0
	return store, domain.Actor{Scope: scope, User: store.rows[key(repository.Users, scope, subjects.Volunteer)].(domain.User)}
}

func problem(t *testing.T, err error, status int, code string) {
	t.Helper()
	var p *domain.Problem
	if !errors.As(err, &p) || p.Status != status || p.Code != code || p.CorrelationID != "trace" || p.Retryable != (status == 503) {
		t.Fatalf("wanted %d %s, got %#v", status, code, err)
	}
}

func TestLostResponseReplaysAcrossCancellation(t *testing.T) {
	store, actor := fixture(t)
	s := Reservations{Store: store}
	store.beforeWrite = func(writes []repository.Write) error {
		store.apply(writes)
		return errors.New("timeout after commit")
	}
	claim, err := s.Claim(t.Context(), actor, offer, requestID, "trace")
	var m domain.Mission
	if err != nil || claim.StatusCode != 201 || json.Unmarshal([]byte(claim.Response), &m) != nil ||
		m.Status != domain.Reserved || m.InitialQty != 40 || strings.Contains(claim.Response, "byVolunteer") {
		t.Fatalf("claim %+v, %v", claim, err)
	}

	// Releasing a reservation must still work after a closure or need cut.
	delete(store.rows, key(repository.CollectionPoints, scope, offer.PointID))
	delete(store.rows, key(repository.Shelters, scope, offer.ShelterID))
	demandKey := key(repository.Demands, scope, offer.ShelterID+"#"+domain.Blanket)
	d := store.rows[demandKey].(domain.Demand)
	d.OutstandingNeed, d.ReconcileStatus = 0, domain.Pending
	d.Version++
	d.NeedRevision++
	store.rows[demandKey] = d
	cancel := func(id string) (domain.IdempotencyResult, error) {
		return s.Cancel(t.Context(), actor, id, CancelRequest{ExpectedVersion: m.Version}, requestID, "trace")
	}
	result, err := cancel(m.MissionID)
	if err != nil || result.StatusCode != 200 || strings.Contains(result.Response, "byStatus") {
		t.Fatalf("cancel %+v, %v", result, err)
	}
	terminal := store.rows[key(repository.Missions, scope, m.MissionID)].(domain.Mission)
	updated := store.rows[demandKey].(domain.Demand)
	if terminal.Status != domain.Cancelled || terminal.Stops[0].RemainingQty != 0 || updated.Committed != 0 ||
		updated.NeedRevision != d.NeedRevision || updated.ReconcileStatus != domain.Pending {
		t.Fatalf("mission %+v demand %+v", terminal, updated)
	}
	if got, err := cancel(m.MissionID); err != nil || got != result {
		t.Fatalf("cancel replay %+v %v", got, err)
	}
	_, err = cancel("different")
	problem(t, err, 409, "KEY_REUSED")
	if got, err := s.Claim(t.Context(), actor, offer, strings.ToUpper(requestID), "retry"); err != nil || got != claim || store.writes != 2 {
		t.Fatalf("claim replay %+v %v, writes %d", got, err, store.writes)
	}
}

func TestContention(t *testing.T) {
	for _, tc := range []struct {
		name     string
		status   int
		code     string
		attempts int
	}{
		{"lost demand", 409, "DEMAND_CHANGED", 1},
		{"membership change", 403, "FORBIDDEN", 1},
		{"busy", 503, "UNAVAILABLE", 5},
		{"outage", 503, "UNAVAILABLE", 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			store, actor := fixture(t)
			store.beforeWrite = func(writes []repository.Write) error {
				switch tc.name {
				case "lost demand":
					k := key(repository.Demands, scope, offer.ShelterID+"#"+domain.Blanket)
					d := store.rows[k].(domain.Demand)
					d.Version++
					d.OutstandingNeed--
					store.rows[k] = d
				case "membership change":
					u := actor.User
					u.Active = false
					u.Version++
					store.rows[key(repository.Users, scope, u.UserID)] = u
				case "busy":
					return repository.ErrContention
				case "outage":
					return errors.New("private provider details")
				}
				return repository.ErrConflict
			}
			_, err := (Reservations{Store: store}).Claim(t.Context(), actor, offer, requestID, "trace")
			problem(t, err, tc.status, tc.code)
			if store.writes != tc.attempts || strings.Contains(err.Error(), "private") {
				t.Fatalf("attempts %d error %v", store.writes, err)
			}
		})
	}
}

func TestValidationAndCustody(t *testing.T) {
	store, actor := fixture(t)
	s := Reservations{Store: store}
	for _, id := range []string{"", "x#y", "x/y", " ", "a\nb"} {
		bad := offer
		bad.PointID = id
		_, err := s.Claim(t.Context(), actor, bad, requestID, "trace")
		problem(t, err, 400, "INVALID_REQUEST")
	}
	_, err := s.Claim(t.Context(), actor, offer, "invalid", "trace")
	problem(t, err, 400, "INVALID_REQUEST")
	const missionID = "on-the-road"
	m := domain.Mission{Versioned: domain.Versioned{Version: 2}, MissionID: missionID, VolunteerID: actor.User.UserID, Status: domain.InTransit}
	k := key(repository.Missions, scope, missionID)
	store.rows[k] = m
	cancel := func(user domain.Actor) error {
		_, err := s.Cancel(t.Context(), user, missionID, CancelRequest{ExpectedVersion: 2}, requestID, "trace")
		return err
	}
	problem(t, cancel(actor), 409, "INVALID_TRANSITION")
	other := domain.Actor{Scope: scope, User: store.rows[key(repository.Users, scope, "bob")].(domain.User)}
	problem(t, cancel(other), 403, "FORBIDDEN")
	m.Status, m.RemainingCargo = domain.Reserved, 1
	store.rows[k] = m
	problem(t, cancel(actor), 409, "INVENTORY_CONFLICT")
	if store.writes != 0 {
		t.Fatalf("unexpected writes %d", store.writes)
	}
}

func TestClaimWonBetweenStockAndDemandReads(t *testing.T) {
	for bundleID, want := range map[string]string{
		seed.PrimaryBundleID: "BUNDLE_TAKEN",
		seed.SmallBundleID:   "DEMAND_CHANGED",
	} {
		t.Run(bundleID, func(t *testing.T) {
			store, actor := fixture(t)
			s := Reservations{Store: store}
			store.beforeRead = func(k repository.Key) {
				if k.Table != repository.Demands {
					return
				}
				store.beforeRead = nil
				other := domain.Actor{Scope: scope, User: store.rows[key(repository.Users, scope, "bob")].(domain.User)}
				if _, err := s.Claim(t.Context(), other, offer, requestID, "winner"); err != nil {
					t.Fatal(err)
				}
			}
			req := offer
			req.BundleID = bundleID
			_, err := s.Claim(t.Context(), actor, req, requestID, "trace")
			problem(t, err, 409, want)
			if store.writes != 1 {
				t.Fatalf("expected just the winning write, got %d", store.writes)
			}
		})
	}
}
