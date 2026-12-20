package service

import (
	"context"
	"encoding/json"
	"slices"
	"testing"
	"time"

	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

func (s *scriptedStore) QueryPage(_ context.Context, table repository.Table, pk, after string, _ int32, dst any) (string, error) {
	var keys []string
	for k := range s.rows {
		if k.Table == table && k.PK == pk && k.SK > after {
			keys = append(keys, k.SK)
		}
	}
	if len(keys) == 0 {
		return "", nil
	}
	slices.Sort(keys)
	var items []any
	for _, sk := range keys {
		items = append(items, s.rows[key(table, pk, sk)])
	}
	raw, err := json.Marshal(items)
	if err != nil {
		return "", err
	}
	return "", json.Unmarshal(raw, dst)
}

func TestClaimSetsExpiryAndExpireScopeReleasesOnlyOverdueReservedMissions(t *testing.T) {
	store, volunteer := fixture(t)
	s := Reservations{Store: store, TTL: 15 * time.Minute}

	// Claim primary bundle (40 blankets) and small bundle (10 blankets).
	claim1, err := s.Claim(t.Context(), volunteer, offer, requestID, "trace")
	if err != nil {
		t.Fatal(err)
	}
	var m1 domain.Mission
	if err := json.Unmarshal([]byte(claim1.Response), &m1); err != nil || m1.ExpiresAt == "" {
		t.Fatalf("expected expiresAt on claim, got %+v err=%v", m1, err)
	}

	claim2, err := s.Claim(t.Context(), volunteer, ClaimRequest{
		PointID: seed.PointID, BundleID: seed.SmallBundleID, ShelterID: seed.AlternativeShelterID,
	}, "20a1da8c-5d9a-4391-ac26-c8d61967b3f5", "trace")
	if err != nil {
		t.Fatal(err)
	}
	var m2 domain.Mission
	if err := json.Unmarshal([]byte(claim2.Response), &m2); err != nil {
		t.Fatal(err)
	}

	// Pick up mission 2 before expiry; it must never be expired once IN_TRANSIT.
	if _, err := (custody.Service{Store: store}).Pickup(
		t.Context(), volunteer, m2.MissionID, "30a1da8c-5d9a-4391-ac26-c8d61967b3f5", "trace", []byte(`{"expectedVersion":1}`),
	); err != nil {
		t.Fatal(err)
	}
	picked := store.rows[key(repository.Missions, scope, m2.MissionID)].(domain.Mission)
	if picked.ExpiresAt != "" || picked.Status != domain.InTransit {
		t.Fatalf("expected pickup to clear expiresAt, got %+v", picked)
	}

	// Before expiry: nothing released.
	n, err := s.ExpireScope(t.Context(), scope, store, time.Now().UTC().Add(5*time.Minute), "corr-early")
	if err != nil || n != 0 {
		t.Fatalf("expected 0 expired before TTL, got %d err=%v", n, err)
	}

	// After expiry: only unpicked mission 1 is released.
	n, err = s.ExpireScope(t.Context(), scope, store, time.Now().UTC().Add(20*time.Minute), "corr-late")
	if err != nil || n != 1 {
		t.Fatalf("expected 1 expired after TTL, got %d err=%v", n, err)
	}

	released := store.rows[key(repository.Missions, scope, m1.MissionID)].(domain.Mission)
	batch := store.rows[key(repository.Batches, scope+"#"+seed.PointID, seed.BatchID)].(domain.Batch)
	bundle := store.rows[key(repository.Bundles, scope+"#"+seed.PointID, seed.PrimaryBundleID)].(domain.Bundle)
	demand := store.rows[key(repository.Demands, scope, seed.PrimaryShelterID+"#"+domain.Blanket)].(domain.Demand)

	if released.Status != domain.Cancelled || released.ExpiresAt != "" ||
		bundle.Status != domain.Available || bundle.MissionID != "" ||
		batch.Available != 40 || batch.Reserved != 0 || batch.InTransit != 10 ||
		demand.Committed != 0 ||
		store.rows[key(repository.Commitments, scope+"#"+seed.PrimaryShelterID+"#"+domain.Blanket, m1.MissionID)] != nil {
		t.Fatalf("unexpected post-expiry state: mission=%+v batch=%+v bundle=%+v demand=%+v", released, batch, bundle, demand)
	}

	// Re-running expiry is a no-op.
	n, err = s.ExpireScope(t.Context(), scope, store, time.Now().UTC().Add(25*time.Minute), "corr-repeat")
	if err != nil || n != 0 {
		t.Fatalf("expected 0 on repeat sweep, got %d err=%v", n, err)
	}
}

func TestPickupDeadlineAndIndependentExpiryFailures(t *testing.T) {
	store, volunteer := fixture(t)
	reservations := Reservations{Store: store}
	claim, err := reservations.Claim(t.Context(), volunteer, offer, requestID, "trace")
	if err != nil {
		t.Fatal(err)
	}
	var m domain.Mission
	if err := json.Unmarshal([]byte(claim.Response), &m); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC()
	m.ExpiresAt = domain.SortTime(now)
	k := key(repository.Missions, scope, m.MissionID)
	store.rows[k] = m
	_, err = (custody.Service{Store: store}).Pickup(t.Context(), volunteer, m.MissionID, requestID, "trace", []byte(`{"expectedVersion":1}`))
	if p, ok := err.(*domain.Problem); !ok || p.Code != "RESERVATION_EXPIRED" || p.Status != 409 || store.writes != 1 {
		t.Fatalf("overdue pickup before sweep: %v writes=%d", err, store.writes)
	}
	if n, err := reservations.ExpireScope(t.Context(), scope, store, now.Add(-time.Nanosecond), "earlier"); err != nil || n != 0 {
		t.Fatalf("early release %d %v", n, err)
	}
	// This broken reservation sorts before generated IDs. The valid reservation
	// must still release at equality and the failure must be returned for retry.
	bad := domain.Mission{MissionID: "-broken", Status: domain.Reserved, ExpiresAt: m.ExpiresAt}
	store.rows[key(repository.Missions, scope, bad.MissionID)] = bad
	n, err := reservations.ExpireScope(t.Context(), scope, store, now, "deadline")
	if n != 1 || err == nil || store.rows[k].(domain.Mission).Status != domain.Cancelled {
		t.Fatalf("expired=%d err=%v", n, err)
	}
}
