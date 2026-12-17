package custody

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

const receiptScope = "demo#pilot"

var (
	mk = missionKey(receiptScope, "m")
	bk = repository.Key{Table: repository.Batches, PK: receiptScope + "#p", SK: "stock"}
	uk = repository.Key{Table: repository.Bundles, PK: receiptScope + "#p", SK: "original"}
)

func demandRow(id string) repository.Key {
	return repository.Key{Table: repository.Demands, PK: receiptScope, SK: id + "#BLANKET"}
}
func commitmentRow(id string) repository.Key {
	return repository.Key{Table: repository.Commitments, PK: receiptScope + "#" + id + "#BLANKET", SK: "m"}
}

type receiptStore struct {
	rows   map[repository.Key]any
	events []mutation.Audit
	race   func()
}

func (s *receiptStore) Get(_ context.Context, k repository.Key, dst any) error {
	val, ok := s.rows[k]
	if !ok {
		return repository.ErrNotFound
	}
	raw, err := json.Marshal(val)
	if err != nil {
		return err
	}
	return json.Unmarshal(raw, dst)
}

// Enforce the single action per key constraint and simulate version races.
func (s *receiptStore) Transact(ctx context.Context, writes []repository.Write) error {
	if s.race != nil {
		s.race()
		s.race = nil
	}
	seen := map[repository.Key]bool{}
	for _, w := range writes {
		if seen[w.Key] {
			return fmt.Errorf("duplicate transaction item %v", w.Key)
		}
		seen[w.Key] = true
		var row domain.Versioned
		err := s.Get(ctx, w.Key, &row)
		if w.Action == repository.Create {
			if !errors.Is(err, repository.ErrNotFound) {
				return repository.ErrConflict
			}
		} else if err != nil || w.Version <= 0 || row.Version != w.Version {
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
		if event, ok := w.Value.(mutation.Audit); ok {
			s.events = append(s.events, event)
		}
	}
	return nil
}

func transitStore() *receiptStore {
	s := &receiptStore{rows: map[repository.Key]any{}}
	v := domain.Versioned{Version: 1}
	for _, role := range []string{domain.Coordinator, domain.Volunteer, domain.ShelterManager} {
		u := domain.User{Versioned: v, UserID: role, CognitoSub: role, Role: role, Active: true}
		if role == domain.ShelterManager {
			u.AssignedShelterIDs = []string{"a"}
		}
		s.rows[repository.Key{Table: repository.Users, PK: receiptScope, SK: role}] = u
	}
	m := domain.Mission{Versioned: v, MissionID: "m", VolunteerID: domain.Volunteer, PointID: "p", BatchID: "stock", BundleID: "original", ItemType: domain.Blanket,
		InitialQty: 12, RemainingCargo: 12, UnassignedQty: 2, PlanVersion: 2, AcknowledgedVersion: 2, Status: domain.InTransit,
		Stops: []domain.Stop{{StopID: "first", ShelterID: "a", RemainingQty: 6}, {StopID: "second", ShelterID: "b", RemainingQty: 4}}}
	s.rows[mk] = m
	s.rows[bk] = domain.Batch{Versioned: v, BatchID: "stock", PointID: "p", ItemType: domain.Blanket, DonatedQty: 12, InTransit: 12}
	s.rows[uk] = domain.Bundle{Versioned: v, BundleID: "original", PointID: "p", BatchID: "stock", MissionID: "m", ItemType: domain.Blanket, Quantity: 12, Status: domain.InTransit}
	for _, stop := range m.Stops {
		id := stop.ShelterID
		s.rows[repository.Key{Table: repository.Shelters, PK: receiptScope, SK: id}] = domain.Shelter{Versioned: v, ShelterID: id, Open: true}
		s.rows[demandRow(id)] = domain.Demand{Versioned: v, ShelterID: id, ItemType: domain.Blanket, OutstandingNeed: 10, Committed: stop.RemainingQty, ReconcileStatus: domain.Ready}
		s.rows[commitmentRow(id)] = domain.Commitment{Versioned: v, MissionID: "m", PlanVersion: 1, RemainingQty: stop.RemainingQty}
	}
	return s
}

func (s *receiptStore) request(t *testing.T, role, route, id, body string, num, status int) domain.IdempotencyResult {
	t.Helper()
	key := fmt.Sprintf("10000000-0000-0000-0000-%012d", num)
	u := s.rows[repository.Key{Table: repository.Users, PK: receiptScope, SK: role}].(domain.User)
	events := len(s.events)
	out, err := (Service{Store: s}).HandleReceipt(t.Context(), domain.Actor{Scope: receiptScope, User: u}, route, "m", id, key, "trace", []byte(body))
	var p *domain.Problem
	switch {
	case errors.Is(err, repository.ErrNotFound) && status == 404:
	case errors.As(err, &p) && p.Status == status:
	case err == nil && out.StatusCode == status:
		return out
	default:
		t.Fatalf("%s: want %d, got %d, %v", route, status, out.StatusCode, err)
	}
	if len(s.events) != events {
		t.Fatal("rejected mutation changed state")
	}
	return out
}

const proposalBody = `{"stopId":"first","proposedQty":5,"planVersion":2}`
const confirmBody = `{"actualQty":3,"planVersion":2}`

func (s *receiptStore) propose(t *testing.T) string {
	t.Helper()
	s.request(t, domain.Volunteer, proposeRoute, "", proposalBody, 1, 201)
	return s.rows[mk].(domain.Mission).PendingReceipts[0].ReceiptID
}

func TestReceiptPartialReplayAndNewProposal(t *testing.T) {
	s := transitStore()
	id := s.propose(t)
	s.request(t, domain.Volunteer, proposeRoute, "", proposalBody, 2, 409)
	s.request(t, domain.Volunteer, confirmRoute, id, confirmBody, 1, 403)
	s.request(t, domain.ShelterManager, confirmRoute, id, `{"actualQty":6,"planVersion":2}`, 1, 400)
	out := s.request(t, domain.ShelterManager, confirmRoute, id, confirmBody, 2, 200)
	if replay := s.request(t, domain.ShelterManager, confirmRoute, id, confirmBody, 2, 200); replay != out || len(s.events) != 2 {
		t.Fatal("replay moved stock")
	}
	s.request(t, domain.ShelterManager, confirmRoute, id, `{"actualQty":2,"planVersion":2}`, 2, 409)
	s.request(t, domain.ShelterManager, confirmRoute, id, confirmBody, 3, 409)
	var view receiptResult
	if json.Unmarshal([]byte(out.Response), &view) != nil || len(view.Mission.Stops) != 1 || view.Mission.RemainingCargo != 3 ||
		view.Mission.InitialQty != 6 || view.Receipt.Status != "CONFIRMED" || *view.Receipt.ActualQty != 3 {
		t.Fatal(out.Response)
	}
	m := s.rows[mk].(domain.Mission)
	d := s.rows[demandRow("a")].(domain.Demand)
	if m.DeliveredQty != 3 || m.RemainingCargo != 9 || len(m.PendingReceipts) != 0 || m.PlanVersion != 2 ||
		d.Committed != 3 || d.OutstandingNeed != 7 || s.rows[commitmentRow("a")].(domain.Commitment).RemainingQty != 3 ||
		s.rows[bk].(domain.Batch).Delivered != 3 {
		t.Fatal(m, d)
	}
	s.request(t, domain.Volunteer, proposeRoute, "", `{"stopId":"first","proposedQty":3,"planVersion":2}`, 3, 201)
	if s.rows[mk].(domain.Mission).PendingReceipts[0].ReceiptID == id {
		t.Fatal("receipt ID reused")
	}
}

func TestReceiptDemandRaceAndAssignment(t *testing.T) {
	s := transitStore()
	id := s.propose(t)
	key := repository.Key{Table: repository.Users, PK: receiptScope, SK: domain.ShelterManager}
	u := s.rows[key].(domain.User)
	u.AssignedShelterIDs = []string{"b"}
	s.rows[key] = u
	s.request(t, domain.ShelterManager, confirmRoute, id, confirmBody, 1, 404)
	s.race = func() {
		d := s.rows[demandRow("a")].(domain.Demand)
		d.Version++
		d.ReconcileStatus = domain.Pending
		s.rows[demandRow("a")] = d
	}
	s.request(t, domain.Coordinator, confirmRoute, id, confirmBody, 1, 409)
	if s.race != nil || s.rows[bk].(domain.Batch).InTransit != 12 || len(s.events) != 1 {
		t.Fatal("planned confirmation ignored concurrent demand change")
	}
}

func TestReceiptStalePhysicalHandover(t *testing.T) {
	s := transitStore()
	id := s.propose(t)
	// The old allocation was withdrawn. The shelter still has another mission's commitment.
	m := s.rows[mk].(domain.Mission)
	m.Version++
	m.PlanVersion++
	m.AcknowledgedVersion = m.PlanVersion
	m.UnassignedQty += 6
	m.Stops = m.Stops[1:]
	s.rows[mk] = m
	delete(s.rows, commitmentRow("a"))
	d := s.rows[demandRow("a")].(domain.Demand)
	d.Committed, d.OutstandingNeed = 2, 2
	s.rows[demandRow("a")] = d
	s.request(t, domain.ShelterManager, confirmRoute, id, confirmBody, 1, 409)
	s.request(t, domain.Volunteer, proposeRoute, "", `{"stopId":"second","proposedQty":2,"planVersion":3}`, 10, 409)
	s.request(t, domain.ShelterManager, exceptionRoute, "", fmt.Sprintf(`{"type":"RECEIPT_DISCREPANCY","notes":"verified 10","receiptId":%q,"actualQty":10}`, id), 1, 201)
	if s.rows[bk].(domain.Batch).InTransit != 12 || s.rows[mk].(domain.Mission).Version != 4 ||
		s.rows[mk].(domain.Mission).Exception == nil {
		t.Fatal("exception report changed custody or was not visible")
	}
	resolve := fmt.Sprintf(`{"receiptId":%q,"actualQty":10,"reason":"manager verified","handoverConfirmed":true,"expectedVersion":4}`, id)
	s.request(t, domain.Coordinator, resolveRoute, "", resolve, 1, 200)
	m = s.rows[mk].(domain.Mission)
	d = s.rows[demandRow("a")].(domain.Demand)
	if d.OutstandingNeed != 0 || d.Committed != 2 || d.NeedRevision != 1 || d.ReconcileStatus != domain.Pending ||
		m.PlanVersion != 4 || m.DeliveredQty != 10 || m.UnassignedQty != 0 || m.Stops[0].RemainingQty != 2 ||
		len(m.PendingReceipts) != 0 || s.rows[demandRow("b")].(domain.Demand).Committed != 2 ||
		s.rows[commitmentRow("b")].(domain.Commitment).RemainingQty != 2 || s.rows[bk].(domain.Batch).InTransit != 2 {
		t.Fatal(m, d)
	}
}

func TestReceiptVoidAndReturn(t *testing.T) {
	s := transitStore()
	id := s.propose(t)
	s.request(t, domain.Coordinator, returnRoute, "", `{"quantity":2,"unassignedQty":2,"stops":[],"returnConfirmed":true,"expectedVersion":2}`, 1, 409)
	s.request(t, domain.Coordinator, resolveRoute, "", fmt.Sprintf(`{"receiptId":%q,"reason":"cancelled","handoverConfirmed":false,"expectedVersion":2}`, id), 1, 400)
	s.request(t, domain.Coordinator, resolveRoute, "", fmt.Sprintf(`{"receiptId":%q,"actualQty":0,"reason":"cancelled","handoverConfirmed":false,"expectedVersion":2}`, id), 1, 200)
	if s.rows[bk].(domain.Batch).Version != 1 || s.rows[demandRow("a")].(domain.Demand).Version != 1 {
		t.Fatal("void moved stock")
	}
	s.request(t, domain.Coordinator, returnRoute, "", `{"quantity":4,"unassignedQty":2,"stops":[{"stopId":"second","quantity":1}],"returnConfirmed":true,"expectedVersion":3}`, 1, 400)
	s.request(t, domain.Coordinator, returnRoute, "", `{"quantity":4,"unassignedQty":2,"stops":[{"stopId":"second","quantity":1},{"stopId":"second","quantity":1}],"returnConfirmed":true,"expectedVersion":3}`, 1, 400)
	s.request(t, domain.Coordinator, returnRoute, "", `{"quantity":4,"unassignedQty":2,"stops":[{"stopId":"second","quantity":2}],"returnConfirmed":true,"expectedVersion":3}`, 1, 200)
	if s.rows[uk].(domain.Bundle).Status != domain.InTransit || s.rows[mk].(domain.Mission).RemainingCargo != 8 {
		t.Fatal("partial return released original bundle")
	}
	body := `{"quantity":8,"unassignedQty":0,"stops":[{"stopId":"first","quantity":6},{"stopId":"second","quantity":2}],"returnConfirmed":true,"expectedVersion":4}`
	s.request(t, domain.Coordinator, returnRoute, "", body, 2, 200)
	s.request(t, domain.Coordinator, returnRoute, "", body, 2, 200)
	m := s.rows[mk].(domain.Mission)
	b := s.rows[bk].(domain.Batch)
	if !b.Conserved() || b.Available != 12 || m.Status != domain.Completed || m.ReturnedQty != 12 || len(m.Stops) != 0 ||
		s.rows[uk].(domain.Bundle).Status != domain.Completed || s.rows[commitmentRow("a")] != nil || s.rows[commitmentRow("b")] != nil {
		t.Fatal(m, b)
	}
	total := int64(0)
	for k, row := range s.rows {
		if k.Table == repository.Bundles && k != uk {
			bundle := row.(domain.Bundle)
			if bundle.Status != domain.Available || bundle.BatchID != b.BatchID || bundle.MissionID != "" || bundle.ByStatusPK != uk.PK+"#AVAILABLE" {
				t.Fatal(bundle)
			}
			total += bundle.Quantity
		}
	}
	if total != b.Available || len(s.events) != 4 {
		t.Fatal("return and bundle inventory disagree")
	}
}

func TestStaleProposalSurvivesReplacementStop(t *testing.T) {
	s := transitStore()
	id := s.propose(t)
	m := s.rows[mk].(domain.Mission)
	m.Version++
	m.PlanVersion++
	m.AcknowledgedVersion = m.PlanVersion
	m.Stops[0].StopID = "replacement"
	s.rows[mk] = m
	s.request(t, domain.Volunteer, proposeRoute, "", `{"stopId":"replacement","proposedQty":1,"planVersion":3}`, 2, 409)
	s.request(t, domain.ShelterManager, confirmRoute, id, `{"actualQty":3,"planVersion":3}`, 2, 409)
	s.request(t, domain.Coordinator, resolveRoute, "", fmt.Sprintf(`{"receiptId":%q,"actualQty":3,"reason":"verified","handoverConfirmed":false,"expectedVersion":3}`, id), 1, 400)
	s.request(t, domain.Coordinator, resolveRoute, "", fmt.Sprintf(`{"receiptId":%q,"actualQty":3,"reason":"verified","handoverConfirmed":true,"expectedVersion":3}`, id), 2, 200)
	m = s.rows[mk].(domain.Mission)
	if m.UnassignedQty != 2 || m.Stops[0].RemainingQty != 3 || m.Stops[0].DeliveredQty != 3 ||
		m.Stops[0].StopID != "replacement" || m.Stops[1].RemainingQty != 4 || m.AcknowledgedVersion == m.PlanVersion ||
		s.rows[commitmentRow("a")].(domain.Commitment).PlanVersion != m.PlanVersion {
		t.Fatal(m)
	}
}

func TestFinalReceiptAfterPartialReturn(t *testing.T) {
	s := transitStore()
	s.request(t, domain.Coordinator, returnRoute, "", `{"quantity":6,"unassignedQty":2,"stops":[{"stopId":"second","quantity":4}],"returnConfirmed":true,"expectedVersion":1}`, 1, 200)
	body := `{"stopId":"first","proposedQty":6,"planVersion":3}`
	s.request(t, domain.Volunteer, proposeRoute, "", body, 1, 409)
	u := s.rows[repository.Key{Table: repository.Users, PK: receiptScope, SK: domain.Volunteer}].(domain.User)
	if _, err := (Service{Store: s}).Acknowledge(t.Context(), domain.Actor{Scope: receiptScope, User: u}, "m", "10000000-0000-0000-0000-000000000001", "trace", []byte(`{"planVersion":3}`)); err != nil {
		t.Fatal(err)
	}
	s.request(t, domain.Volunteer, proposeRoute, "", body, 1, 201)
	id := s.rows[mk].(domain.Mission).PendingReceipts[0].ReceiptID
	confirm := `{"actualQty":6,"planVersion":3}`
	s.request(t, domain.ShelterManager, confirmRoute, id, confirm, 1, 200)
	s.request(t, domain.ShelterManager, confirmRoute, id, confirm, 1, 200)
	m := s.rows[mk].(domain.Mission)
	b := s.rows[bk].(domain.Batch)
	if m.Status != domain.Completed || m.RemainingCargo != 0 || len(m.Stops) != 0 || m.ReturnedQty != 6 || m.DeliveredQty != 6 ||
		!b.Conserved() || b.Available != 6 || b.Delivered != 6 || s.rows[uk].(domain.Bundle).Status != domain.Completed ||
		s.rows[commitmentRow("a")] != nil || len(s.events) != 4 {
		t.Fatal(m, b)
	}
}

func TestHandoverQRVerificationAndManualFallback(t *testing.T) {
	s := transitStore()
	proposeRes := s.request(t, domain.Volunteer, proposeRoute, "", `{"stopId":"first","proposedQty":6,"planVersion":2}`, 1, 201)
	var first receiptResult
	if err := json.Unmarshal([]byte(proposeRes.Response), &first); err != nil {
		t.Fatal(err)
	}
	if first.HandoverCode == "" || first.HandoverPayload == "" || first.Receipt.HandoverCodeHash != "" {
		t.Fatalf("expected handover token issued and hash scrubbed: %+v", first)
	}
	if !strings.Contains(proposeRes.Response, first.HandoverCode) || strings.Contains(proposeRes.Response, "handoverCodeHash") {
		t.Fatalf("unexpected response payload leakage: %s", proposeRes.Response)
	}

	id := first.Receipt.ReceiptID

	// ShelterManager cannot rotate the volunteer's QR code.
	s.request(t, domain.ShelterManager, qrRoute, id, `{}`, 1, 403)
	// Volunteer cannot confirm receipt even with the valid QR code.
	s.request(t, domain.Volunteer, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":%q}`, first.HandoverCode), 2, 403)

	// Wrong code, wrong mission QR payload, and expired code are rejected.
	s.request(t, domain.ShelterManager, confirmRoute, id, `{"actualQty":6,"planVersion":2,"handoverCode":"WR-0000000000"}`, 1, 409)
	s.request(t, domain.ShelterManager, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":"warmroute://handover?missionId=other&receiptId=%s&code=%s"}`, id, first.HandoverCode), 2, 409)

	// Force-expire the stored receipt and verify expiry rejection, then rotate via qrRoute.
	rk := repository.Key{Table: repository.Receipts, PK: receiptScope + "#m", SK: id}
	stored := s.rows[rk].(domain.Receipt)
	stored.HandoverCodeExpiresAt = "2020-01-01T00:00:00.000000000Z"
	s.rows[rk] = stored
	s.request(t, domain.ShelterManager, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":%q}`, first.HandoverCode), 3, 409)

	// Rotate QR token and confirm using the full scanned URI payload.
	qrRes := s.request(t, domain.Volunteer, qrRoute, id, `{}`, 2, 200)
	var rotated receiptResult
	if err := json.Unmarshal([]byte(qrRes.Response), &rotated); err != nil {
		t.Fatal(err)
	}
	if rotated.HandoverCode == "" || rotated.HandoverCode == first.HandoverCode {
		t.Fatalf("expected new rotated handover code, got %+v", rotated)
	}
	// Old code no longer works after rotation.
	s.request(t, domain.ShelterManager, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":%q}`, first.HandoverCode), 4, 409)

	// Confirm with new rotated QR URI (different requestKey -> succeeds and marks one-use consumed).
	confirmRes := s.request(t, domain.ShelterManager, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":%q}`, rotated.HandoverPayload), 5, 200)
	var confirmed receiptResult
	if err := json.Unmarshal([]byte(confirmRes.Response), &confirmed); err != nil {
		t.Fatal(err)
	}
	if confirmed.Receipt.VerificationMethod != "QR" || !confirmed.Receipt.HandoverCodeUsed {
		t.Fatalf("expected QR verification recorded: %+v", confirmed.Receipt)
	}
	// Replay with a new requestKey after receipt confirmation is rejected.
	s.request(t, domain.ShelterManager, confirmRoute, id, fmt.Sprintf(`{"actualQty":6,"planVersion":2,"handoverCode":%q}`, rotated.HandoverCode), 6, 409)

	// Second stop confirms via manual fallback (no handoverCode), recording MANUAL.
	prop2 := s.request(t, domain.Volunteer, proposeRoute, "", `{"stopId":"second","proposedQty":4,"planVersion":2}`, 3, 201)
	var second receiptResult
	if err := json.Unmarshal([]byte(prop2.Response), &second); err != nil {
		t.Fatal(err)
	}
	// Reassign shelter b to manager so authorization passes cleanly.
	u := s.rows[repository.Key{Table: repository.Users, PK: receiptScope, SK: domain.ShelterManager}].(domain.User)
	u.AssignedShelterIDs = []string{"a", "b"}
	s.rows[repository.Key{Table: repository.Users, PK: receiptScope, SK: domain.ShelterManager}] = u
	manualRes := s.request(t, domain.ShelterManager, confirmRoute, second.Receipt.ReceiptID, `{"actualQty":4,"planVersion":2}`, 7, 200)
	var manualConfirmed receiptResult
	if err := json.Unmarshal([]byte(manualRes.Response), &manualConfirmed); err != nil {
		t.Fatal(err)
	}
	if manualConfirmed.Receipt.VerificationMethod != "MANUAL" || manualConfirmed.Receipt.HandoverCodeUsed {
		t.Fatalf("expected MANUAL fallback recorded: %+v", manualConfirmed.Receipt)
	}
}
