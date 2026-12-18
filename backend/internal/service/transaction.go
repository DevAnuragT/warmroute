package service

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	jitter "math/rand/v2"
	"strings"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

func key(table repository.Table, pk, sk string) repository.Key {
	return repository.Key{Table: table, PK: pk, SK: sk}
}

func check(k repository.Key, version int64) repository.Write {
	return repository.Write{Key: k, Action: repository.Check, Version: version}
}

func create(k repository.Key, value any) repository.Write {
	return repository.Write{Key: k, Action: repository.Create, Value: value}
}

func replace(k repository.Key, value any, previous int64) repository.Write {
	return repository.Write{Key: k, Action: repository.Replace, Value: value, Version: previous}
}

func (s Reservations) execute(ctx context.Context, actor domain.Actor, action, requestID, correlationID string,
	payload any, prepare func(*reservation) error) (domain.IdempotencyResult, error) {
	if !ValidRequestID(requestID) {
		return failure(correlationID, invalid())
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return failure(correlationID, invalid())
	}
	sum := sha256.Sum256(body)
	hash := hex.EncodeToString(sum[:])
	resultKey := key(repository.Idempotency, actor.Scope+"#"+actor.User.UserID, action+"#"+strings.ToLower(requestID))
	userKey := key(repository.Users, actor.Scope, actor.User.CognitoSub)

	const attempts = 5
	for attempt := 0; ; attempt++ {
		if attempt > 0 {
			// Never retry under a changed membership, even if the new role
			// could have performed the same action with a fresh request.
			var current domain.User
			err := s.Store.Get(ctx, userKey, &current)
			if errors.Is(err, repository.ErrNotFound) || (err == nil && current.Version != actor.User.Version) {
				return failure(correlationID, forbidden())
			}
			if err != nil {
				return failure(correlationID, err)
			}
		}
		if result, err := s.replay(ctx, resultKey, hash, actor); !errors.Is(err, repository.ErrNotFound) {
			if err != nil {
				return failure(correlationID, err)
			}
			return result, nil
		}

		nowTime := time.Now().UTC()
		tx := reservation{store: s.Store, actor: actor, now: domain.SortTime(nowTime), clock: nowTime}
		err := prepare(&tx)
		if err == nil {
			// One last read above classifies a lost race even after the
			// final retry. Remaining contention is a retryable outage.
			if attempt == attempts {
				return failure(correlationID, repository.ErrContention)
			}
			if action == "CLAIM" {
				guard, err := repository.AdvanceMissionGuard(ctx, s.Store, actor.Scope, actor.User.UserID)
				if err != nil {
					return failure(correlationID, err)
				}
				tx.writes = append(tx.writes, guard)
			}
			tx.writes = append(tx.writes, repository.Write{Key: userKey, Action: repository.Check, Version: actor.User.Version, GuardRole: actor.User.Role})
			var result domain.IdempotencyResult
			result, err = tx.commit(ctx, action, correlationID, resultKey, hash)
			if err == nil {
				return result, nil
			}
		}
		if attempt >= attempts || (!errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention)) {
			// A duplicate may have won between our first read and a failed
			// precondition. A lost transaction response is ambiguous too.
			result, lookupErr := s.replay(ctx, resultKey, hash, actor)
			if lookupErr == nil {
				return result, nil
			}
			if !errors.Is(lookupErr, repository.ErrNotFound) {
				return failure(correlationID, lookupErr)
			}
			return failure(correlationID, err)
		}
		select {
		case <-ctx.Done():
			return failure(correlationID, ctx.Err())
		case <-time.After(jitter.N(10 * time.Millisecond << attempt)):
		}
	}
}

func (s Reservations) replay(ctx context.Context, k repository.Key, hash string, actor domain.Actor) (domain.IdempotencyResult, error) {
	var saved domain.IdempotencyResult
	if err := s.Store.Get(ctx, k, &saved); err != nil {
		return domain.IdempotencyResult{}, err
	}
	if saved.CanonicalPayloadHash != hash {
		return domain.IdempotencyResult{}, conflict("KEY_REUSED", "Use a new idempotency key for a different request.")
	}
	var mission domain.Mission
	if err := json.Unmarshal([]byte(saved.Response), &mission); err != nil {
		return domain.IdempotencyResult{}, err
	}
	if actor.User.Role == domain.Volunteer && mission.VolunteerID != actor.User.UserID ||
		actor.User.Role == domain.Coordinator && !assigned(actor.User.AssignedPointIDs, mission.PointID) {
		return domain.IdempotencyResult{}, forbidden()
	}
	return saved, nil
}

func (tx *reservation) commit(ctx context.Context, action, correlationID string, resultKey repository.Key, hash string) (domain.IdempotencyResult, error) {
	scope := tx.actor.Scope
	m := tx.mission
	m.ByVolunteerPK, m.ByVolunteerSK, m.ByStatusPK, m.ByStatusSK = "", "", "", ""
	response, err := json.Marshal(m)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	m.ByVolunteerPK, m.ByStatusPK = scope+"#"+m.VolunteerID, scope+"#"+m.Status
	m.ByVolunteerSK = m.UpdatedAt + "#" + m.MissionID
	m.ByStatusSK = m.ByVolunteerSK
	missionKey := key(repository.Missions, scope, m.MissionID)
	b, batch, demand := tx.bundle, tx.batch, tx.demand
	status, delta := 201, b.Quantity
	if m.Status == domain.Reserved {
		b.Status, b.MissionID = domain.Reserved, m.MissionID
		tx.writes = append(tx.writes, create(missionKey, m))
	} else {
		status, delta = 200, -b.Quantity
		b.Status, b.MissionID = domain.Available, ""
		tx.writes = append(tx.writes, replace(missionKey, m, m.Version-1))
	}
	pointPK := scope + "#" + b.PointID
	b.ByStatusPK, b.ByStatusSK = pointPK+"#"+b.Status, b.ItemType+"#"+b.BundleID
	batch.Available -= delta
	batch.Reserved += delta
	demand.Committed += delta
	for _, record := range []*domain.Versioned{&b.Versioned, &batch.Versioned, &demand.Versioned} {
		record.Version++
		record.UpdatedAt = tx.now
	}
	event := domain.InventoryEvent{
		EventID: rand.Text(), Actor: tx.actor.User.UserID, Action: action,
		ItemType: b.ItemType, Quantity: b.Quantity, Before: tx.batch, After: batch,
		BatchID: b.BatchID, MissionID: m.MissionID, CorrelationID: correlationID, CreatedAt: tx.now,
	}
	result := domain.IdempotencyResult{
		CanonicalPayloadHash: hash, StatusCode: status, Response: string(response), CreatedAt: tx.now,
	}
	if resultKey.PK != "" {
		tx.writes = append(tx.writes, create(resultKey, result))
	}
	tx.writes = append(tx.writes,
		replace(key(repository.Bundles, pointPK, b.BundleID), b, tx.bundle.Version),
		replace(key(repository.Batches, pointPK, b.BatchID), batch, tx.batch.Version),
		replace(key(repository.Demands, scope, demand.ShelterID+"#"+b.ItemType), demand, tx.demand.Version),
		create(key(repository.InventoryEvents, scope, tx.now+"#"+event.EventID), event),
	)
	return result, tx.store.Transact(ctx, tx.writes)
}
