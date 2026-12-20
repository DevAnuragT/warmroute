package tests

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/catalog"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/lab"
	"warmroute/backend/internal/reconcile"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

// Drop only the completed Lab envelope after real domain transactions.
// Keep the lease until the test explicitly simulates its expiration.
type interruptedLab struct {
	*repository.Dynamo
	lost bool
	key  repository.Key
}

var lostResponse = errors.New("interrupted before result persistence")

func (s *interruptedLab) Transact(ctx context.Context, w []repository.Write) error {
	if !s.lost && len(w) == 1 && strings.HasPrefix(w[0].Key.SK, "LAB_ACTION#") {
		s.key = w[0].Key
		s.lost = true
		return lostResponse
	}
	return s.Dynamo.Transact(ctx, w)
}
func TestResumeLabStepsAfterLostResult(t *testing.T) {
	ctx, client := localDynamo(t)
	base := repository.NewDynamo(client, createTables(t, ctx, client))
	store := &interruptedLab{Dynamo: base}
	const scope = "south-delhi#recovery_test"
	people := seed.Subjects{Coordinator: uuid(101), Volunteer: uuid(102), SecondVolunteer: uuid(103), ShelterManager: uuid(104)}
	if err := seed.Pilot(ctx, base, scope, people); err != nil {
		t.Fatal(err)
	}
	actor, err := (auth.Membership{Store: base, Scope: scope}).Resolve(ctx, map[string]string{"token_use": "access", "sub": people.Coordinator})
	if err != nil {
		t.Fatal(err)
	}
	svc := lab.Service{Store: store, Query: base, Custody: custody.Service{Store: base}, Catalog: catalog.Writes{Store: base}}
	created, err := svc.Create(ctx, actor, uuid(200))
	if err != nil {
		t.Fatal(err)
	}
	var ref lab.Reference
	if err = json.Unmarshal([]byte(created.Response), &ref); err != nil {
		t.Fatal(err)
	}
	for i, name := range []string{"RACE", "PICKUP", "REDUCE_DEMAND", "ACKNOWLEDGE", "DELIVER", "RETRY_CLAIM"} {
		store.lost = false
		do := func() (domain.IdempotencyResult, error) {
			return svc.Action(ctx, actor, ref.RunID, uuid(201+i), "recovery", lab.ActionRequest{Action: name})
		}
		if _, err := do(); !errors.Is(err, lostResponse) {
			t.Fatalf("%s: expected fault, got %v", name, err)
		}
		var problem *domain.Problem
		if _, err := do(); !errors.As(err, &problem) || problem.Code != "LAB_ACTION_BUSY" {
			t.Fatalf("%s lost lease protection: %v", name, err)
		}
		var state struct {
			domain.IdempotencyResult
			Version    int64  `json:"version"`
			LeaseUntil string `json:"leaseUntil"`
		}
		if err := base.Get(ctx, store.key, &state); err != nil {
			t.Fatal(err)
		}
		state.LeaseUntil = ""
		state.Version++
		if err := base.Transact(ctx, []repository.Write{{Key: store.key, Action: repository.Replace, Version: state.Version - 1, Value: state}}); err != nil {
			t.Fatal(err)
		}
		got, err := do()
		if err != nil {
			t.Fatalf("resume %s: %v", name, err)
		}
		replay, err := do()
		if err != nil || replay.Response != got.Response {
			t.Fatalf("replay %s: %v", name, err)
		}
		if name == "REDUCE_DEMAND" {
			if _, err := (reconcile.Engine{Store: base, Query: base}).Run(ctx, "south-delhi#lab_"+ref.RunID, seed.PrimaryShelterID, domain.Blanket, "recovery"); err != nil {
				t.Fatal(err)
			}
		}
	}
	snap, err := svc.Get(ctx, actor, ref.RunID)
	if err != nil || snap.RaceVerdict != "PASSED" || snap.Stage != "COMPLETE" || snap.Batch.Delivered != 40 || snap.Batch.Available != 10 || len(snap.Events) != 10 || snap.ReplayMatched == nil || !*snap.ReplayMatched {
		t.Fatalf("recovery ledger mismatch: %v %v %v", err, snap.Stage, len(snap.Events))
	}
}
