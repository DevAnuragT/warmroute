// Package service owns WarmRoute's reservation transitions.
package service

import (
	"context"
	"crypto/rand"
	"slices"
	"time"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

const DefaultReservationTTL = 30 * time.Minute

type Reservations struct {
	Store repository.Store
	TTL   time.Duration
}

type ClaimRequest struct {
	PointID               string `json:"pointId"`
	BundleID              string `json:"bundleId"`
	ShelterID             string `json:"shelterId"`
	ExpectedBundleVersion *int64 `json:"expectedBundleVersion,omitempty"`
}

type CancelRequest struct {
	ExpectedVersion int64 `json:"expectedVersion"`
}

func ValidID(id string) bool { return domain.ValidID(id) }

func ValidRequestID(id string) bool { return domain.ValidRequestID(id) }

func approved(a domain.Actor) bool {
	return auth.ValidScope(a.Scope) && a.User.Active && a.User.Version > 0 &&
		auth.ValidSubject(a.User.CognitoSub) && a.User.CognitoSub == a.User.UserID
}

func assigned(ids []string, id string) bool { return len(ids) == 0 || slices.Contains(ids, id) }

func (s Reservations) Claim(ctx context.Context, actor domain.Actor, req ClaimRequest, requestID, correlationID string) (domain.IdempotencyResult, error) {
	if !approved(actor) || actor.User.Role != domain.Volunteer {
		return failure(correlationID, forbidden())
	}
	if !ValidID(req.PointID) || !ValidID(req.BundleID) || !ValidID(req.ShelterID) ||
		(req.ExpectedBundleVersion != nil && *req.ExpectedBundleVersion <= 0) {
		return failure(correlationID, invalid())
	}
	if !assigned(actor.User.AssignedPointIDs, req.PointID) || !assigned(actor.User.AssignedShelterIDs, req.ShelterID) {
		return failure(correlationID, forbidden())
	}
	missionID, stopID := rand.Text(), rand.Text()
	ttl := s.TTL
	if ttl <= 0 {
		ttl = DefaultReservationTTL
	}
	return s.execute(ctx, actor, "CLAIM", requestID, correlationID, req, func(tx *reservation) error {
		return tx.claim(ctx, req, missionID, stopID, ttl)
	})
}

func (s Reservations) Cancel(ctx context.Context, actor domain.Actor, missionID string, req CancelRequest, requestID, correlationID string) (domain.IdempotencyResult, error) {
	if !approved(actor) || (actor.User.Role != domain.Volunteer && actor.User.Role != domain.Coordinator) {
		return failure(correlationID, forbidden())
	}
	if !ValidID(missionID) || req.ExpectedVersion <= 0 {
		return failure(correlationID, invalid())
	}
	payload := struct {
		MissionID string `json:"missionId"`
		CancelRequest
	}{missionID, req}
	return s.execute(ctx, actor, "CANCEL", requestID, correlationID, payload, func(tx *reservation) error {
		return tx.cancel(ctx, missionID, req.ExpectedVersion)
	})
}

// Each attempt starts with fresh authoritative reads. A condition on every
// version read makes the entire transition fail if the snapshot changes.
type reservation struct {
	store  repository.Store
	actor  domain.Actor
	now    string
	clock  time.Time
	writes []repository.Write

	bundle  domain.Bundle
	batch   domain.Batch
	demand  domain.Demand
	mission domain.Mission
}

func (tx *reservation) claim(ctx context.Context, req ClaimRequest, missionID, stopID string, ttl time.Duration) error {
	scope := tx.actor.Scope
	pointKey := key(repository.CollectionPoints, scope, req.PointID)
	shelterKey := key(repository.Shelters, scope, req.ShelterID)
	var point domain.Point
	var shelter domain.Shelter
	if err := tx.store.Get(ctx, pointKey, &point); err != nil {
		return err
	}
	if err := tx.store.Get(ctx, shelterKey, &shelter); err != nil {
		return err
	}
	if point.PointID != req.PointID || shelter.ShelterID != req.ShelterID {
		return inconsistent()
	}
	if !point.Open || !shelter.Open {
		return conflict("LOCATION_CLOSED", "The pickup point or shelter is closed.")
	}
	tx.writes = append(tx.writes, check(pointKey, point.Version), check(shelterKey, shelter.Version))

	if err := tx.loadAvailable(ctx, req); err != nil {
		return err
	}
	b := tx.bundle
	if err := tx.loadCounters(ctx, req.ShelterID); err != nil {
		return err
	}
	if tx.batch.Available < b.Quantity {
		return conflict("BUNDLE_TAKEN", "There is no longer enough stock for this bundle.")
	}
	d := tx.demand
	if d.ReconcileStatus != domain.Ready || d.OutstandingNeed-d.Committed < b.Quantity {
		// Strong reads across different items do not share a snapshot.
		// A competing claim may have consumed the demand after our
		// bundle read. Prefer the current bundle conflict in that case.
		if err := tx.loadAvailable(ctx, req); err != nil {
			return err
		}
		return conflict("DEMAND_CHANGED", "This shelter cannot accept the full bundle.")
	}

	v := domain.Versioned{Version: 1, CreatedAt: tx.now, UpdatedAt: tx.now}
	tx.mission = domain.Mission{
		Versioned: v, MissionID: missionID, VolunteerID: tx.actor.User.UserID,
		PointID: b.PointID, BatchID: b.BatchID, BundleID: b.BundleID,
		ItemType: b.ItemType, InitialQty: b.Quantity, Status: domain.Reserved,
		ExpiresAt: domain.SortTime(tx.clock.Add(ttl)),
		PlanVersion: 1, AcknowledgedVersion: 1,
		Stops: []domain.Stop{{StopID: stopID, ShelterID: d.ShelterID, RemainingQty: b.Quantity}},
	}
	commitment := domain.Commitment{Versioned: v, MissionID: missionID, RemainingQty: b.Quantity, PlanVersion: 1}
	tx.writes = append(tx.writes, create(tx.commitmentKey(), commitment))
	return nil
}

func (tx *reservation) cancel(ctx context.Context, missionID string, expected int64) error {
	if err := tx.store.Get(ctx, key(repository.Missions, tx.actor.Scope, missionID), &tx.mission); err != nil {
		return err
	}
	m := &tx.mission
	if tx.actor.User.Role == domain.Coordinator && !assigned(tx.actor.User.AssignedPointIDs, m.PointID) ||
		tx.actor.User.Role == domain.Volunteer && m.VolunteerID != tx.actor.User.UserID {
		return forbidden()
	}
	if m.Version != expected {
		return stale(m.Version)
	}
	return tx.releaseReservation(ctx, missionID)
}

func (tx *reservation) releaseReservation(ctx context.Context, missionID string) error {
	m := &tx.mission
	if m.Status != domain.Reserved {
		return conflict("INVALID_TRANSITION", "Only a reservation awaiting pickup can be cancelled.")
	}
	// Fixed bundles have a single destination until pickup. Do not release
	// partial or already collected stock, even if a record is inconsistent.
	if m.MissionID != missionID || !ValidID(m.PointID) || !ValidID(m.BundleID) ||
		len(m.Stops) != 1 || !ValidID(m.Stops[0].ShelterID) || m.Stops[0].RemainingQty != m.InitialQty ||
		m.Stops[0].DeliveredQty != 0 || m.DeliveredQty != 0 || m.ReturnedQty != 0 ||
		m.RemainingCargo != 0 || m.UnassignedQty != 0 {
		return inconsistent()
	}
	if err := tx.loadBundle(ctx, m.PointID, m.BundleID); err != nil {
		return err
	}
	b := tx.bundle
	if b.MissionID != missionID || b.Status != domain.Reserved || b.Quantity != m.InitialQty ||
		b.ItemType != m.ItemType || b.BatchID != m.BatchID {
		return inconsistent()
	}
	if err := tx.loadCounters(ctx, m.Stops[0].ShelterID); err != nil {
		return err
	}
	var c domain.Commitment
	if err := tx.store.Get(ctx, tx.commitmentKey(), &c); err != nil {
		return err
	}
	if c.MissionID != missionID || c.RemainingQty != m.InitialQty || c.PlanVersion != m.PlanVersion ||
		tx.batch.Reserved < m.InitialQty || tx.demand.Committed < m.InitialQty {
		return inconsistent()
	}

	tx.writes = append(tx.writes, repository.Write{Key: tx.commitmentKey(), Action: repository.Delete, Version: c.Version})
	m.Status = domain.Cancelled
	m.ExpiresAt = ""
	m.Stops[0].RemainingQty = 0
	m.Version++
	m.UpdatedAt = tx.now
	return nil
}

func (tx *reservation) loadAvailable(ctx context.Context, req ClaimRequest) error {
	if err := tx.loadBundle(ctx, req.PointID, req.BundleID); err != nil {
		return err
	}
	b := tx.bundle
	if b.Status != domain.Available || b.MissionID != "" {
		return conflict("BUNDLE_TAKEN", "This bundle is no longer available.")
	}
	if req.ExpectedBundleVersion != nil && b.Version != *req.ExpectedBundleVersion {
		return stale(b.Version)
	}
	return nil
}

func (tx *reservation) loadBundle(ctx context.Context, pointID, bundleID string) error {
	k := key(repository.Bundles, tx.actor.Scope+"#"+pointID, bundleID)
	if err := tx.store.Get(ctx, k, &tx.bundle); err != nil {
		return err
	}
	b := tx.bundle
	if b.PointID != pointID || b.BundleID != bundleID || !ValidID(b.BatchID) ||
		(b.ItemType != domain.Blanket && b.ItemType != domain.Jacket) || b.Quantity <= 0 {
		return inconsistent()
	}
	return nil
}

func (tx *reservation) loadCounters(ctx context.Context, shelterID string) error {
	b, scope := tx.bundle, tx.actor.Scope
	if err := tx.store.Get(ctx, key(repository.Batches, scope+"#"+b.PointID, b.BatchID), &tx.batch); err != nil {
		return err
	}
	if err := tx.store.Get(ctx, key(repository.Demands, scope, shelterID+"#"+b.ItemType), &tx.demand); err != nil {
		return err
	}
	d := tx.demand
	if tx.batch.BatchID != b.BatchID || tx.batch.PointID != b.PointID || tx.batch.ItemType != b.ItemType ||
		!conserved(tx.batch) || d.ShelterID != shelterID || d.ItemType != b.ItemType || d.OutstandingNeed < 0 || d.Committed < 0 {
		return inconsistent()
	}
	return nil
}

// Subtract one bucket at a time so a corrupt sum cannot wrap int64.
func conserved(b domain.Batch) bool {
	left := b.DonatedQty
	for _, qty := range []int64{b.Available, b.Reserved, b.InTransit, b.Delivered} {
		if qty < 0 || qty > left {
			return false
		}
		left -= qty
	}
	return left == 0
}

func (tx *reservation) commitmentKey() repository.Key {
	return key(repository.Commitments, tx.actor.Scope+"#"+tx.demand.ShelterID+"#"+tx.demand.ItemType, tx.mission.MissionID)
}
