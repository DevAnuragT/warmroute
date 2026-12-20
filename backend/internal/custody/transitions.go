package custody

import (
	"context"
	"errors"
	"slices"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type pickupRequest struct {
	MissionID       string `json:"missionId"`
	ExpectedVersion int64  `json:"expectedVersion"`
}

type ackRequest struct {
	MissionID   string `json:"missionId"`
	PlanVersion int64  `json:"planVersion"`
}

func (s Service) Pickup(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error) {
	version, ok := positiveField(body, "expectedVersion")
	if !ok || !domain.ValidID(missionID) {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	input := pickupRequest{MissionID: missionID, ExpectedVersion: version}
	return s.volunteerTransition(ctx, actor, missionID, "PICKUP", key, correlationID, input,
		func(ctx context.Context, mission domain.Mission, now string) (mutation.Change, error) {
			if mission.Version != input.ExpectedVersion {
				return mutation.Change{}, stale(mission.Version)
			}
			if mission.Status != domain.Reserved {
				return mutation.Change{}, conflict("INVALID_TRANSITION", "Only a reserved mission can be picked up.")
			}
			if mission.ExpiresAt != "" && mission.ExpiresAt <= now {
				return mutation.Change{}, conflict("RESERVATION_EXPIRED", "The pickup deadline has passed. Refresh to find another offer.")
			}
			if mission.AcknowledgedVersion != mission.PlanVersion {
				return mutation.Change{}, stalePlan(mission.PlanVersion)
			}
			if len(actor.User.AssignedPointIDs) > 0 && !slices.Contains(actor.User.AssignedPointIDs, mission.PointID) ||
				len(actor.User.AssignedShelterIDs) > 0 && (len(mission.Stops) != 1 || !slices.Contains(actor.User.AssignedShelterIDs, mission.Stops[0].ShelterID)) {
				return mutation.Change{}, mutation.Forbidden()
			}
			return s.preparePickup(ctx, actor.Scope, mission, now)
		})
}

func (s Service) Acknowledge(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error) {
	version, ok := positiveField(body, "planVersion")
	if !ok || !domain.ValidID(missionID) {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	input := ackRequest{MissionID: missionID, PlanVersion: version}
	return s.volunteerTransition(ctx, actor, missionID, "ACKNOWLEDGE_PLAN", key, correlationID, input,
		func(_ context.Context, before domain.Mission, now string) (mutation.Change, error) {
			if before.Status != domain.InTransit {
				return mutation.Change{}, conflict("INVALID_TRANSITION", "This mission has no active delivery plan.")
			}
			if before.PlanVersion != input.PlanVersion {
				return mutation.Change{}, stalePlan(before.PlanVersion)
			}
			after := before
			after.AcknowledgedVersion = input.PlanVersion
			after.Version++
			after.UpdatedAt = now
			after.SetIndexes(actor.Scope)
			return mutation.Change{
				Status: 200, Response: after.Public(),
				Writes: []repository.Write{replace(missionKey(actor.Scope, missionID), before.Version, after)},
				Audit: mutation.Audit{MissionID: missionID, BatchID: before.BatchID, ItemType: before.ItemType,
					Before: before.Public(), After: after.Public()},
			}, nil
		})
}

func (s Service) preparePickup(ctx context.Context, scope string, before domain.Mission, now string) (mutation.Change, error) {
	if before.InitialQty < 1 || before.DeliveredQty != 0 || before.ReturnedQty != 0 || before.RemainingCargo != 0 ||
		before.UnassignedQty != 0 || len(before.Stops) != 1 || before.Stops[0].RemainingQty != before.InitialQty {
		return mutation.Change{}, errors.New("reserved mission violates custody invariants")
	}
	stop := before.Stops[0]
	pointKey := repository.Key{Table: repository.CollectionPoints, PK: scope, SK: before.PointID}
	shelterKey := repository.Key{Table: repository.Shelters, PK: scope, SK: stop.ShelterID}
	demandKey := repository.Key{Table: repository.Demands, PK: scope, SK: stop.ShelterID + "#" + before.ItemType}
	commitKey := repository.Key{Table: repository.Commitments, PK: scope + "#" + demandKey.SK, SK: before.MissionID}
	pointPartition := scope + "#" + before.PointID
	batchKey := repository.Key{Table: repository.Batches, PK: pointPartition, SK: before.BatchID}
	bundleKey := repository.Key{Table: repository.Bundles, PK: pointPartition, SK: before.BundleID}
	var point domain.Point
	var shelter domain.Shelter
	var demand domain.Demand
	var commitment domain.Commitment
	var batch domain.Batch
	var bundle domain.Bundle
	for _, read := range []struct {
		key  repository.Key
		dest any
	}{
		{pointKey, &point}, {shelterKey, &shelter}, {demandKey, &demand}, {commitKey, &commitment}, {batchKey, &batch}, {bundleKey, &bundle},
	} {
		if err := s.Store.Get(ctx, read.key, read.dest); err != nil {
			// A concurrent cancellation can remove the commitment before the
			// rest of this optimistic snapshot has been read.
			if errors.Is(err, repository.ErrNotFound) && read.key == commitKey {
				latest, readErr := s.getMission(ctx, scope, before.MissionID)
				if readErr == nil && latest.Version != before.Version {
					return mutation.Change{}, repository.ErrConflict
				}
			}
			return mutation.Change{}, err
		}
	}
	if !point.Open || !shelter.Open || demand.ReconcileStatus != domain.Ready || demand.Committed > demand.OutstandingNeed {
		return mutation.Change{}, conflict("DEMAND_CHANGED", "This reservation needs review before pickup.")
	}
	if batch.PointID != before.PointID || batch.BatchID != before.BatchID || batch.ItemType != before.ItemType ||
		!batch.Conserved() || batch.Reserved < before.InitialQty ||
		bundle.Status != domain.Reserved || bundle.MissionID != before.MissionID ||
		bundle.Quantity != before.InitialQty || bundle.BatchID != before.BatchID || bundle.ItemType != before.ItemType ||
		commitment.MissionID != before.MissionID || commitment.RemainingQty != before.InitialQty ||
		demand.Committed < before.InitialQty {
		latest, err := s.getMission(ctx, scope, before.MissionID)
		if err == nil && latest.Version != before.Version {
			return mutation.Change{}, repository.ErrConflict
		}
		return mutation.Change{}, errors.New("reservation stock or commitment mismatch")
	}
	after := before
	after.Status, after.ExpiresAt, after.RemainingCargo = domain.InTransit, "", before.InitialQty
	after.Version++
	after.UpdatedAt = now
	after.SetIndexes(scope)
	nextBatch := batch
	nextBatch.Reserved -= before.InitialQty
	nextBatch.InTransit += before.InitialQty
	nextBatch.Version++
	nextBatch.UpdatedAt = now
	bundle.Status, bundle.ByStatusPK = domain.InTransit, pointPartition+"#"+domain.InTransit
	bundle.Version++
	bundle.UpdatedAt = now
	pickup := replace(missionKey(scope, before.MissionID), before.Version, after)
	pickup.RequireUnexpiredReservation = before.ExpiresAt != ""
	return mutation.Change{
		Status: 200, Response: after.Public(),
		Writes: []repository.Write{
			pickup, replace(batchKey, batch.Version, nextBatch),
			replace(bundleKey, bundle.Version-1, bundle), check(pointKey, point.Version), check(shelterKey, shelter.Version),
			check(demandKey, demand.Version), check(commitKey, commitment.Version),
		},
		Audit: mutation.Audit{MissionID: before.MissionID, BatchID: before.BatchID, ShelterID: stop.ShelterID,
			ItemType: before.ItemType, Quantity: before.InitialQty, Before: batch, After: nextBatch},
	}, nil
}
