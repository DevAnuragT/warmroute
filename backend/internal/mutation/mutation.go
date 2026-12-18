// Package mutation runs one authorized, versioned and idempotent transaction.
package mutation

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

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type Audit struct {
	EventID       string                   `json:"eventId"`
	Actor         string                   `json:"actor"`
	Action        string                   `json:"action"`
	CorrelationID string                   `json:"correlationId"`
	CreatedAt     string                   `json:"createdAt"`
	MissionID     string                   `json:"missionId,omitempty"`
	BatchID       string                   `json:"batchId,omitempty"`
	ShelterID     string                   `json:"shelterId,omitempty"`
	ItemType      string                   `json:"itemType,omitempty"`
	Quantity      int64                    `json:"quantity"`
	Reason        string                   `json:"reason,omitempty"`
	Exception     *domain.CustodyException `json:"exception,omitempty"`
	Before        any                      `json:"before,omitempty"`
	After         any                      `json:"after,omitempty"`
}

type Change struct {
	Writes   []repository.Write
	Status   int
	Response any
	Audit    Audit
}

type Runner struct {
	Store     repository.Store
	GuardRole string
}

func (r Runner) Run(ctx context.Context, actor domain.Actor, operation, requestID, correlationID string, payload any,
	prepare func(context.Context, string) (Change, error), authorizeReplay func(domain.IdempotencyResult) error,
) (domain.IdempotencyResult, error) {
	if !actor.User.Active || actor.User.Version < 1 || actor.User.UserID != actor.User.CognitoSub ||
		!auth.ValidScope(actor.Scope) || !auth.ValidSubject(actor.User.UserID) {
		return domain.IdempotencyResult{}, Forbidden()
	}
	if !domain.ValidRequestID(requestID) {
		return domain.IdempotencyResult{}, Invalid()
	}
	hash, err := Hash(payload)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	key := ResultKey(actor, operation, requestID)
	userKey := MembershipKey(actor)
	replay := func() (domain.IdempotencyResult, error) {
		var previous domain.IdempotencyResult
		if err := r.Store.Get(ctx, key, &previous); err != nil {
			return domain.IdempotencyResult{}, err
		}
		if previous.CanonicalPayloadHash != hash {
			return domain.IdempotencyResult{}, KeyReused()
		}
		if authorizeReplay != nil {
			if err := authorizeReplay(previous); err != nil {
				return domain.IdempotencyResult{}, err
			}
		}
		return previous, nil
	}

	const attempts = 5
	for attempt := 0; ; attempt++ {
		if attempt > 0 {
			var user domain.User
			err := r.Store.Get(ctx, userKey, &user)
			switch {
			case errors.Is(err, repository.ErrNotFound) || err == nil && (!user.Active || user.Version != actor.User.Version || r.GuardRole != "" && user.Role != r.GuardRole):
				return domain.IdempotencyResult{}, Forbidden()
			case err != nil:
				return domain.IdempotencyResult{}, err
			}
		}
		if result, err := replay(); !errors.Is(err, repository.ErrNotFound) {
			return result, err
		}
		now := domain.SortTime(time.Now())
		change, err := prepare(ctx, now)
		if err == nil && attempt < attempts {
			raw, encodeErr := json.Marshal(change.Response)
			if encodeErr != nil {
				return domain.IdempotencyResult{}, encodeErr
			}
			result := domain.IdempotencyResult{
				Response: string(raw), CanonicalPayloadHash: hash, StatusCode: change.Status, CreatedAt: now,
			}
			change.Audit.EventID, change.Audit.Actor, change.Audit.Action = rand.Text(), actor.User.UserID, operation
			change.Audit.CorrelationID, change.Audit.CreatedAt = correlationID, now
			change.Writes = append(change.Writes,
				repository.Write{Key: userKey, Action: repository.Check, Version: actor.User.Version, GuardRole: r.GuardRole},
				repository.Write{Key: repository.Key{Table: repository.InventoryEvents, PK: actor.Scope, SK: now + "#" + change.Audit.EventID},
					Action: repository.Create, Value: change.Audit},
				repository.Write{Key: key, Action: repository.Create, Value: result},
			)
			if err = r.Store.Transact(ctx, change.Writes); err == nil {
				return result, nil
			}
		}
		if err == nil {
			err = repository.ErrContention
		}
		if attempt == attempts || !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
			if result, replayErr := replay(); !errors.Is(replayErr, repository.ErrNotFound) {
				return result, replayErr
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

func Hash(payload any) (string, error) {
	body, err := json.Marshal(payload)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(body)
	return hex.EncodeToString(sum[:]), nil
}

func MembershipKey(actor domain.Actor) repository.Key {
	return repository.Key{Table: repository.Users, PK: actor.Scope, SK: actor.User.CognitoSub}
}

func ResultKey(actor domain.Actor, operation, requestID string) repository.Key {
	return repository.Key{Table: repository.Idempotency, PK: actor.Scope + "#" + actor.User.UserID, SK: operation + "#" + strings.ToLower(requestID)}
}

func Forbidden() *domain.Problem {
	return &domain.Problem{Status: 403, Code: "FORBIDDEN", Message: "You do not have access to this action."}
}

func Invalid() *domain.Problem {
	return &domain.Problem{Status: 400, Code: "INVALID_REQUEST", Message: "Check identifiers, quantities, versions and the idempotency key."}
}

func KeyReused() *domain.Problem {
	return &domain.Problem{Status: 409, Code: "KEY_REUSED", Message: "Use a new idempotency key for a different request."}
}
