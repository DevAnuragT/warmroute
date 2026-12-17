package transport

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type Repair struct {
	Store  repository.Store
	Engine DemandReconciler
}

type RepairRequest struct {
	ItemType string `json:"itemType"`
}

type repairRecord struct {
	domain.IdempotencyResult
	Version int64 `json:"version"`
}

func (r Repair) Run(ctx context.Context, actor domain.Actor, shelterID, requestID, correlationID string, input RepairRequest) (domain.IdempotencyResult, error) {
	if actor.User.Role != domain.Coordinator || len(actor.User.AssignedPointIDs) > 0 {
		return domain.IdempotencyResult{}, mutation.Forbidden()
	}
	if !domain.ValidID(shelterID) || !domain.ValidRequestID(requestID) || (input.ItemType != domain.Blanket && input.ItemType != domain.Jacket) {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	hash, err := mutation.Hash(struct {
		ShelterID string
		RepairRequest
	}{shelterID, input})
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	key := mutation.ResultKey(actor, "RECONCILE_DEMAND", requestID)
	var saved repairRecord
	if err := r.Store.Get(ctx, key, &saved); err != nil {
		if !errors.Is(err, repository.ErrNotFound) {
			return domain.IdempotencyResult{}, err
		}
		var demand domain.Demand
		if err := r.Store.Get(ctx, repository.Key{Table: repository.Demands, PK: actor.Scope, SK: shelterID + "#" + input.ItemType}, &demand); err != nil {
			return domain.IdempotencyResult{}, err
		}
		saved = repairRecord{
			IdempotencyResult: domain.IdempotencyResult{CanonicalPayloadHash: hash, CreatedAt: domain.SortTime(time.Now())},
			Version:           1,
		}
		// Reserve this key before a repair can commit any individual mission change.
		err = r.Store.Transact(ctx, []repository.Write{
			{Key: mutation.MembershipKey(actor), Action: repository.Check, Version: actor.User.Version},
			{Key: key, Action: repository.Create, Value: saved},
		})
		if err != nil {
			if readErr := r.Store.Get(ctx, key, &saved); readErr != nil {
				return domain.IdempotencyResult{}, err
			}
		}
	}
	if saved.CanonicalPayloadHash != hash {
		return domain.IdempotencyResult{}, mutation.KeyReused()
	}
	if saved.StatusCode != 0 {
		return saved.IdempotencyResult, nil
	}

	demand, err := r.Engine.Run(ctx, actor.Scope, shelterID, input.ItemType, correlationID)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	body, err := json.Marshal(demand)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	saved.StatusCode, saved.Response = 200, string(body)
	saved.Version++
	if err := r.Store.Transact(ctx, []repository.Write{{Key: key, Action: repository.Replace, Version: saved.Version - 1, Value: saved}}); err != nil {
		var winner repairRecord
		if readErr := r.Store.Get(ctx, key, &winner); readErr != nil || winner.StatusCode == 0 {
			return domain.IdempotencyResult{}, err
		}
		return winner.IdempotencyResult, nil
	}
	return saved.IdempotencyResult, nil
}
