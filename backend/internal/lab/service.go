package lab

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

const maxRuns = 10
const raceCap = 20

type Service struct {
	Store   repository.Store
	Query   repository.Queryer
	Custody Custody
	Catalog Catalog
}

type Custody interface {
	Pickup(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error)
	Acknowledge(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error)
	HandleReceipt(ctx context.Context, actor domain.Actor, route, missionID, receiptID, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error)
}

type Catalog interface {
	Apply(ctx context.Context, actor domain.Actor, routeKey, id, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error)
}

type Reference struct {
	RunID     string `json:"runId"`
	CreatedAt string `json:"createdAt"`
}

type run struct {
	Reference
	Scope string `json:"scope"`
}

type runCounter struct {
	Starts  []int64 `json:"starts"`
	Version int64   `json:"version"`
}

// Legacy lifetime counters have no timestamps. Their version still
// guards the first rolling-window write, but historical runs never expire.
func (c *runCounter) prune(now time.Time) {
	live := c.Starts[:0]
	for _, t := range c.Starts {
		if t > now.Add(-time.Hour).Unix() {
			live = append(live, t)
		}
	}
	c.Starts = live
}

func (s Service) Budget(ctx context.Context, actor domain.Actor) (map[string]int, error) {
	if !canUse(actor) {
		return nil, mutation.Forbidden()
	}
	var c runCounter
	err := s.Store.Get(ctx, ownerKey(actor, "LAB_COUNTER"), &c)
	if err != nil && !errors.Is(err, repository.ErrNotFound) {
		return nil, err
	}
	c.prune(time.Now())
	return map[string]int{"remaining": max(0, maxRuns-len(c.Starts)), "limit": maxRuns}, nil
}

func canUse(actor domain.Actor) bool {
	return actor.User.Role == domain.Coordinator && actor.User.Active && actor.User.LabEnabled
}

func ownerKey(actor domain.Actor, sk string) repository.Key {
	return repository.Key{Table: repository.Idempotency, PK: actor.Scope + "#" + actor.User.UserID, SK: sk}
}

func (s Service) Create(ctx context.Context, actor domain.Actor, requestID string) (domain.IdempotencyResult, error) {
	if !canUse(actor) {
		return domain.IdempotencyResult{}, mutation.Forbidden()
	}
	if !domain.ValidRequestID(requestID) {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	key := mutation.ResultKey(actor, "LAB_CREATE", requestID)
	counterKey := ownerKey(actor, "LAB_COUNTER")
	for range 5 {
		var saved domain.IdempotencyResult
		if err := s.Store.Get(ctx, key, &saved); !errors.Is(err, repository.ErrNotFound) {
			return saved, err
		}
		var counter runCounter
		err := s.Store.Get(ctx, counterKey, &counter)
		if err != nil && !errors.Is(err, repository.ErrNotFound) {
			return domain.IdempotencyResult{}, err
		}
		t := time.Now()
		counter.prune(t)
		if len(counter.Starts) >= maxRuns {
			return domain.IdempotencyResult{}, &domain.Problem{Status: 429, Code: "LAB_RUN_LIMIT", Message: "Ten runs in the last hour. Try again when the oldest run leaves that window."}
		}
		org, _, _ := strings.Cut(actor.Scope, "#")
		id := strings.ToLower(rand.Text())
		now := domain.SortTime(time.Now())
		record := run{Reference: Reference{RunID: id, CreatedAt: now}, Scope: org + "#lab_" + id}
		response, err := json.Marshal(record.Reference)
		if err != nil {
			return domain.IdempotencyResult{}, err
		}
		saved = domain.IdempotencyResult{CanonicalPayloadHash: "lab-create", Response: string(response), StatusCode: 201, CreatedAt: now}
		extra := []repository.Write{
			{Key: mutation.MembershipKey(actor), Action: repository.Check, Version: actor.User.Version},
			{Key: ownerKey(actor, "LAB_RUN#"+id), Action: repository.Create, Value: record},
			{Key: key, Action: repository.Create, Value: saved},
		}
		change := repository.Replace
		if counter.Version == 0 {
			change = repository.Create
		}
		extra = append(extra, repository.Write{Key: counterKey, Action: change, Version: counter.Version,
			Value: runCounter{Starts: append(counter.Starts, t.Unix()), Version: counter.Version + 1}})
		extra = append(extra, extraActors(record.Scope, now)...)
		err = seed.PilotWithWrites(ctx, s.Store, record.Scope, seed.Subjects{
			Coordinator: "lab-coordinator", Volunteer: volunteerID(0), SecondVolunteer: volunteerID(1), ShelterManager: "lab-shelter-a",
		}, extra)
		if err == nil {
			return saved, nil
		}
		if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
			var replay domain.IdempotencyResult
			if lookupErr := s.Store.Get(ctx, key, &replay); lookupErr == nil {
				return replay, nil
			}
			return domain.IdempotencyResult{}, err
		}
	}
	return domain.IdempotencyResult{}, repository.ErrContention
}

func extraActors(scope, time string) []repository.Write {
	initial := domain.Versioned{Version: 1, CreatedAt: time, UpdatedAt: time}
	volunteers := []domain.User{
		{UserID: "lab-shelter-b", Role: domain.ShelterManager, AssignedShelterIDs: []string{seed.AlternativeShelterID}},
	}
	for n := 2; n < raceCap; n++ {
		volunteers = append(volunteers, domain.User{UserID: volunteerID(n), Role: domain.Volunteer})
	}
	writes := make([]repository.Write, 0, len(volunteers))
	for _, actor := range volunteers {
		actor.Active, actor.CognitoSub, actor.Versioned, actor.Name = true, actor.UserID, initial, actor.UserID
		writes = append(writes, repository.Write{Key: repository.Key{Table: repository.Users, PK: scope, SK: actor.UserID},
			Action: repository.Create, Value: actor})
	}
	return writes
}

func volunteerID(n int) string { return fmt.Sprintf("lab-volunteer-%02d", n+1) }

func (s Service) lookup(ctx context.Context, actor domain.Actor, id string) (run, error) {
	if !canUse(actor) {
		return run{}, mutation.Forbidden()
	}
	if !domain.ValidID(id) {
		return run{}, mutation.Invalid()
	}
	var record run
	err := s.Store.Get(ctx, ownerKey(actor, "LAB_RUN#"+id), &record)
	return record, err
}

func (s Service) labActor(ctx context.Context, scope, sub string) (domain.Actor, error) {
	var member domain.User
	err := s.Store.Get(ctx, repository.Key{Table: repository.Users, PK: scope, SK: sub}, &member)
	if err != nil {
		return domain.Actor{}, err
	}
	return domain.Actor{Scope: scope, User: member}, nil
}
