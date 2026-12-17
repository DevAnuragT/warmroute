package catalog

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	jitter "math/rand/v2"
	"slices"
	"strings"
	"time"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/service"
)

type Writes struct {
	Store repository.Store
}

type writeRequest interface {
	prepare(context.Context, *change) error
}

type change struct {
	store  repository.Store
	scope  string
	now    string
	writes []repository.Write
	result any
	status int
	event  auditEvent
}

type auditEvent struct {
	EventID       string `json:"eventId"`
	Actor         string `json:"actor"`
	Action        string `json:"action"`
	ItemType      string `json:"itemType,omitempty"`
	Quantity      int64  `json:"quantity"`
	Before        any    `json:"before,omitempty"`
	After         any    `json:"after"`
	PointID       string `json:"pointId,omitempty"`
	ShelterID     string `json:"shelterId,omitempty"`
	BatchID       string `json:"batchId,omitempty"`
	CorrelationID string `json:"correlationId"`
	CreatedAt     string `json:"createdAt"`
}

func (w Writes) Apply(ctx context.Context, actor domain.Actor, routeKey, id, requestID, correlationID string, body []byte) (result domain.IdempotencyResult, err error) {
	defer func() {
		if err != nil {
			err = writeProblem(correlationID, err)
		}
	}()
	if !auth.ValidScope(actor.Scope) || !auth.ValidSubject(actor.User.CognitoSub) || !actor.User.Active ||
		actor.User.Version < 1 || actor.User.UserID != actor.User.CognitoSub {
		return result, denied()
	}
	if !service.ValidRequestID(requestID) || (id != "" && !service.ValidID(id)) {
		return result, invalidRequest()
	}
	request, operation, err := parseWrite(actor, routeKey, id, body)
	if err != nil {
		return result, err
	}

	canonical, err := json.Marshal(struct {
		ID      string       `json:"id,omitempty"`
		Request writeRequest `json:"request"`
	}{id, request})
	if err != nil {
		return result, err
	}
	sum := sha256.Sum256(canonical)
	hash := hex.EncodeToString(sum[:])
	resultKey := row(repository.Idempotency, actor.Scope+"#"+actor.User.UserID, operation+"#"+strings.ToLower(requestID))
	userKey := row(repository.Users, actor.Scope, actor.User.CognitoSub)

	const attempts = 5
	for attempt := 0; ; attempt++ {
		if attempt > 0 {
			var current domain.User
			err := w.Store.Get(ctx, userKey, &current)
			if errors.Is(err, repository.ErrNotFound) ||
				(err == nil && (!current.Active || current.Version != actor.User.Version)) {
				return result, denied()
			}
			if err != nil {
				return result, err
			}
		}

		if saved, err := w.replay(ctx, resultKey, hash); !errors.Is(err, repository.ErrNotFound) {
			return saved, err
		}

		tx := change{store: w.Store, scope: actor.Scope, now: domain.SortTime(time.Now())}
		err = request.prepare(ctx, &tx)
		if err == nil && attempt < attempts {
			result, err = tx.commit(ctx, actor.User, operation, correlationID, hash, resultKey, userKey)
			if err == nil {
				return result, nil
			}
		}
		if err == nil {
			err = repository.ErrContention
		}
		if attempt == attempts || (!errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention)) {
			// Recheck after an ambiguous commit or a duplicate request's concurrent state change.
			if saved, lookupErr := w.replay(ctx, resultKey, hash); !errors.Is(lookupErr, repository.ErrNotFound) {
				return saved, lookupErr
			}
			return domain.IdempotencyResult{}, err
		}
		select {
		case <-ctx.Done():
			return domain.IdempotencyResult{}, ctx.Err()
		case <-time.After(jitter.N(10 * time.Millisecond << attempt)):
		}
	}
}

func parseWrite(actor domain.Actor, routeKey, id string, body []byte) (writeRequest, string, error) {
	role := actor.User.Role
	if role != domain.Coordinator && !(role == domain.ShelterManager && routeKey == "PATCH /v1/shelters/{id}/demand") {
		return nil, "", denied()
	}

	switch routeKey {
	case "POST /v1/collection-points", "PATCH /v1/collection-points/{id}":
		create := routeKey == "POST /v1/collection-points"
		r := pointRequest{locationFields: locationFields{ID: id}}
		if create != (id == "") ||
			!readBody(body, &r, "name", "address", "lat", "lng", "hours", "open", "expectedVersion") || !r.valid() {
			return nil, "", invalidRequest()
		}
		if create {
			return r, "POINT_CREATED", nil
		}
		if !pointAllowed(actor, id) {
			return nil, "", denied()
		}
		return r, "POINT_UPDATED", nil
	case "POST /v1/shelters", "PATCH /v1/shelters/{id}":
		create := routeKey == "POST /v1/shelters"
		r := shelterRequest{locationFields: locationFields{ID: id}}
		if create != (id == "") ||
			!readBody(body, &r, "name", "address", "lat", "lng", "contact", "open", "occupancy", "expectedVersion") ||
			!r.valid() || (r.Occupancy.value != nil && *r.Occupancy.value < 0) {
			return nil, "", invalidRequest()
		}
		if create {
			return r, "SHELTER_CREATED", nil
		}
		return r, "SHELTER_UPDATED", nil
	case "PATCH /v1/shelters/{id}/demand":
		r := demandRequest{ID: id}
		if id == "" || !readBody(body, &r, "itemType", "outstandingNeed", "urgency", "notes", "expectedVersion", "occupancy", "expectedShelterVersion") || !r.valid() {
			return nil, "", invalidRequest()
		}
		if role == domain.ShelterManager && !slices.Contains(actor.User.AssignedShelterIDs, id) {
			return nil, "", denied()
		}
		return r, "DEMAND_UPDATED", nil
	case "POST /v1/inventory/donations":
		var r donationRequest
		if id != "" || !readBody(body, &r, "pointId", "itemType", "quantity", "bundleSizes", "notes") || !r.valid() {
			return nil, "", invalidRequest()
		}
		if !pointAllowed(actor, r.PointID) {
			return nil, "", denied()
		}
		return r, "DONATION_CREATED", nil
	default:
		return nil, "", repository.ErrNotFound
	}
}

func pointAllowed(actor domain.Actor, id string) bool {
	return len(actor.User.AssignedPointIDs) == 0 || slices.Contains(actor.User.AssignedPointIDs, id)
}

func (w Writes) replay(ctx context.Context, k repository.Key, hash string) (domain.IdempotencyResult, error) {
	var saved domain.IdempotencyResult
	if err := w.Store.Get(ctx, k, &saved); err != nil {
		return domain.IdempotencyResult{}, err
	}
	if saved.CanonicalPayloadHash != hash {
		return domain.IdempotencyResult{}, problem(409, "KEY_REUSED", "Use a new idempotency key for a different request.")
	}
	return saved, nil
}

func (tx *change) commit(ctx context.Context, user domain.User, operation, correlationID, hash string, resultKey, userKey repository.Key) (domain.IdempotencyResult, error) {
	body, err := json.Marshal(tx.result)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	result := domain.IdempotencyResult{
		CanonicalPayloadHash: hash, StatusCode: tx.status, Response: string(body), CreatedAt: tx.now,
	}
	tx.event.EventID, tx.event.Actor, tx.event.Action = rand.Text(), user.UserID, operation
	tx.event.CorrelationID, tx.event.CreatedAt = correlationID, tx.now
	tx.writes = append(tx.writes,
		repository.Write{Key: userKey, Action: repository.Check, Version: user.Version},
		repository.Write{Key: row(repository.InventoryEvents, tx.scope, tx.now+"#"+tx.event.EventID), Action: repository.Create, Value: tx.event},
		repository.Write{Key: resultKey, Action: repository.Create, Value: result},
	)
	return result, tx.store.Transact(ctx, tx.writes)
}

func row(table repository.Table, pk, sk string) repository.Key {
	return repository.Key{Table: table, PK: pk, SK: sk}
}

func writeProblem(correlationID string, err error) error {
	var p *domain.Problem
	switch {
	case errors.As(err, &p):
		copy := *p
		p = &copy
	case errors.Is(err, repository.ErrNotFound):
		p = problem(404, "NOT_FOUND", "The requested record was not found.")
	default:
		p = problem(503, "UNAVAILABLE", "Please retry with the same idempotency key.")
		p.Retryable = true
	}
	p.CorrelationID = correlationID
	return p
}

func problem(status int, code, message string) *domain.Problem {
	return &domain.Problem{Status: status, Code: code, Message: message}
}

func invalidRequest() *domain.Problem {
	return problem(400, "INVALID_REQUEST", "Check the request fields, identifiers, version and idempotency key.")
}

func denied() *domain.Problem {
	return problem(403, "FORBIDDEN", "You do not have access to this action.")
}

func staleVersion(version int64) *domain.Problem {
	p := problem(409, "STALE_VERSION", "Refresh before trying again.")
	p.CurrentVersion = version
	return p
}
