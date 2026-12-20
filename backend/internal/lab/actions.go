package lab

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
)

type ActionRequest struct {
	Action   string `json:"action"`
	Attempts int    `json:"attempts,omitempty"`
}

type Attempt struct {
	Actor      string `json:"actor"`
	StatusCode int    `json:"statusCode"`
	Code       string `json:"code,omitempty"`
	DurationMs int64  `json:"durationMs"`
}

type ActionResponse struct {
	Action        string    `json:"action"`
	Snapshot      Snapshot  `json:"snapshot"`
	Attempts      []Attempt `json:"attempts,omitempty"`
	ReplayMatched *bool     `json:"replayMatched,omitempty"`
}

type actionRecord struct {
	domain.IdempotencyResult
	Version    int64  `json:"version"`
	LeaseUntil string `json:"leaseUntil,omitempty"`
}

var requiredStage = map[string]string{
	"RACE": "READY", "PICKUP": "CLAIMED", "REDUCE_DEMAND": "IN_TRANSIT", "ACKNOWLEDGE": "PLAN_UPDATED", "DELIVER": "ACKNOWLEDGED", "RETRY_CLAIM": "",
}

func (s Service) Action(ctx context.Context, actor domain.Actor, runID, requestID, correlationID string, request ActionRequest) (domain.IdempotencyResult, error) {
	record, err := s.lookup(ctx, actor, runID)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	stage, valid := requiredStage[request.Action]
	if !domain.ValidRequestID(requestID) || !valid || request.Action != "RACE" && request.Attempts != 0 {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	if request.Action == "RACE" {
		if request.Attempts == 0 {
			request.Attempts = 2
		}
		if request.Attempts < 2 || request.Attempts > raceCap {
			return domain.IdempotencyResult{}, mutation.Invalid()
		}
	}
	hash, err := mutation.Hash(struct {
		RunID string
		ActionRequest
	}{runID, request})
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	key := ownerKey(actor, "LAB_ACTION#"+record.RunID+"#"+request.Action)
	bindingKey := mutation.ResultKey(actor, "LAB_ACTION_REQUEST", requestID)
	state, err := s.reserveAction(ctx, actor, record, key, bindingKey, hash, stage, request.Action)
	if err != nil || state.StatusCode != 0 {
		return state.IdempotencyResult, err
	}

	result, err := s.perform(ctx, record, request, correlationID)
	if err != nil {
		released := state
		released.LeaseUntil, released.Version = "", released.Version+1
		_ = s.Store.Transact(ctx, []repository.Write{{Key: key, Action: repository.Replace, Version: state.Version, Value: released}})
		return domain.IdempotencyResult{}, err
	}
	body, err := json.Marshal(result)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	state.Response, state.StatusCode, state.Version, state.LeaseUntil = string(body), 200, state.Version+1, ""
	if err := s.Store.Transact(ctx, []repository.Write{{Key: key, Action: repository.Replace, Version: state.Version - 1, Value: state}}); err != nil {
		var winner actionRecord
		if readErr := s.Store.Get(ctx, key, &winner); readErr != nil || winner.StatusCode == 0 {
			return domain.IdempotencyResult{}, err
		}
		return winner.IdempotencyResult, nil
	}
	return state.IdempotencyResult, nil
}

func (s Service) reserveAction(ctx context.Context, actor domain.Actor, record run, key, bindingKey repository.Key,
	hash, requiredStage, action string,
) (actionRecord, error) {
	// Only one invocation may run a step at a time. The lease exceeds the
	// API Lambda timeout, so a later retry can recover an interrupted step.
	const leaseDuration = 30 * time.Second
	for range 5 {
		var binding domain.IdempotencyResult
		err := s.Store.Get(ctx, bindingKey, &binding)
		missingBinding := errors.Is(err, repository.ErrNotFound)
		if err != nil && !missingBinding {
			return actionRecord{}, err
		}
		if !missingBinding && binding.CanonicalPayloadHash != hash {
			return actionRecord{}, mutation.KeyReused()
		}
		var state actionRecord
		err = s.Store.Get(ctx, key, &state)
		missingState := errors.Is(err, repository.ErrNotFound)
		if err != nil && !missingState {
			return actionRecord{}, err
		}
		if !missingState && state.CanonicalPayloadHash != hash {
			return actionRecord{}, mutation.KeyReused()
		}

		now := time.Now()
		if state.StatusCode == 0 && state.LeaseUntil > domain.SortTime(now) {
			return actionRecord{}, &domain.Problem{Status: 503, Code: "LAB_ACTION_BUSY", Message: "This Lab step is still running. Try again shortly.", Retryable: true}
		}
		if state.StatusCode != 0 && !missingBinding {
			return state, nil
		}
		if missingState {
			snapshot, err := s.snapshot(ctx, record)
			if err != nil {
				return actionRecord{}, err
			}
			if action == "PICKUP" {
				evidence, err := s.Get(ctx, actor, record.RunID)
				if err != nil {
					return actionRecord{}, err
				}
				if evidence.RaceVerdict != "PASSED" {
					return actionRecord{}, &domain.Problem{Status: 409, Code: "RACE_UNVERIFIED", Message: "The race did not establish exclusive custody. Review the results before proceeding."}
				}
			}
			if requiredStage != "" && requiredStage != snapshot.Stage || action == "RETRY_CLAIM" && snapshot.Mission == nil {
				// The concurrent writer may already have progressed the
				// stage, in which case the stored action is authoritative.
				if err := s.Store.Get(ctx, key, &state); err == nil {
					continue
				} else if !errors.Is(err, repository.ErrNotFound) {
					return actionRecord{}, err
				}
				return actionRecord{}, &domain.Problem{Status: 409, Code: "LAB_STAGE", Message: "Finish the preceding Lab step first."}
			}
			state.IdempotencyResult = domain.IdempotencyResult{CanonicalPayloadHash: hash, CreatedAt: domain.SortTime(now)}
		}
		writes := []repository.Write{{Key: mutation.MembershipKey(actor), Action: repository.Check, Version: actor.User.Version}}
		if missingBinding {
			writes = append(writes, repository.Write{Key: bindingKey, Action: repository.Create, Value: domain.IdempotencyResult{
				CanonicalPayloadHash: hash, CreatedAt: domain.SortTime(now),
			}})
		}
		if state.StatusCode == 0 {
			action := repository.Replace
			if missingState {
				action = repository.Create
			}
			previous := state.Version
			state.Version++
			state.LeaseUntil = domain.SortTime(now.Add(leaseDuration))
			writes = append(writes, repository.Write{Key: key, Action: action, Version: previous, Value: state})
		}
		err = s.Store.Transact(ctx, writes)
		if err == nil {
			return state, nil
		}
		if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
			return actionRecord{}, err
		}
	}
	return actionRecord{}, repository.ErrContention
}

func (s Service) perform(ctx context.Context, record run, request ActionRequest, correlationID string) (ActionResponse, error) {
	result := ActionResponse{Action: request.Action}
	if request.Action == "RACE" {
		attempts, err := s.race(ctx, record, request.Attempts, correlationID)
		if err != nil {
			return ActionResponse{}, err
		}
		result.Attempts = attempts
	} else {
		current, err := s.snapshot(ctx, record)
		if err != nil {
			return ActionResponse{}, err
		}
		if current.Mission == nil {
			return ActionResponse{}, repository.ErrNotFound
		}
		mission := *current.Mission
		switch request.Action {
		case "PICKUP":
			actor, err := s.labActor(ctx, record.Scope, mission.VolunteerID)
			if err != nil {
				return ActionResponse{}, err
			}
			_, err = s.Custody.Pickup(ctx, actor, mission.MissionID, uuidFor(record.RunID, "pickup"), correlationID, []byte(`{"expectedVersion":1}`))
			if err != nil {
				return ActionResponse{}, err
			}
		case "REDUCE_DEMAND":
			actor, err := s.labActor(ctx, record.Scope, "lab-shelter-a")
			if err != nil {
				return ActionResponse{}, err
			}
			_, err = s.Catalog.Apply(ctx, actor, "PATCH /v1/shelters/{id}/demand", seed.PrimaryShelterID, uuidFor(record.RunID, "reduce-demand"), correlationID,
				[]byte(`{"itemType":"BLANKET","outstandingNeed":10,"urgency":"HIGH","notes":"Simulated need reduction","expectedVersion":2}`))
			if err != nil {
				return ActionResponse{}, err
			}
		case "ACKNOWLEDGE":
			actor, err := s.labActor(ctx, record.Scope, mission.VolunteerID)
			if err != nil {
				return ActionResponse{}, err
			}
			_, err = s.Custody.Acknowledge(ctx, actor, mission.MissionID, uuidFor(record.RunID, "acknowledge"), correlationID,
				[]byte(fmt.Sprintf(`{"planVersion":%d}`, mission.PlanVersion)))
			if err != nil {
				return ActionResponse{}, err
			}
		case "DELIVER":
			if err := s.deliver(ctx, record, mission, correlationID); err != nil {
				return ActionResponse{}, err
			}
		case "RETRY_CLAIM":
			matched, err := s.retryClaim(ctx, record, mission.VolunteerID, correlationID)
			if err != nil {
				return ActionResponse{}, err
			}
			result.ReplayMatched = &matched
		}
	}
	next, err := s.snapshot(ctx, record)
	if err != nil {
		return ActionResponse{}, err
	}
	if request.Action == "RACE" {
		next.RaceAttempts = result.Attempts
		next.RaceVerdict = raceVerdict(result.Attempts, next)
	}
	result.Snapshot = next
	return result, nil
}

func (s Service) race(ctx context.Context, record run, count int, correlationID string) ([]Attempt, error) {
	actors := make([]domain.Actor, count)
	for i := range actors {
		actor, err := s.labActor(ctx, record.Scope, volunteerID(i))
		if err != nil {
			return nil, err
		}
		actors[i] = actor
	}
	attempts := make([]Attempt, count)
	start := make(chan struct{})
	var group sync.WaitGroup
	reservation := service.Reservations{Store: s.Store}
	for i, actor := range actors {
		group.Add(1)
		go func() {
			defer group.Done()
			<-start
			t0 := time.Now()
			result, err := reservation.Claim(ctx, actor, claimRequest(), claimKey(record, actor.User.UserID), correlationID)
			attempt := Attempt{Actor: actor.User.UserID, StatusCode: result.StatusCode, DurationMs: time.Since(t0).Milliseconds()}
			var problem *domain.Problem
			if errors.As(err, &problem) {
				attempt.StatusCode, attempt.Code = problem.Status, problem.Code
			} else if err != nil {
				attempt.StatusCode, attempt.Code = 503, "UNAVAILABLE"
			}
			attempts[i] = attempt
		}()
	}
	close(start)
	group.Wait()
	for _, attempt := range attempts {
		if attempt.StatusCode == 201 {
			return attempts, nil
		}
	}
	return nil, repository.ErrContention
}

func (s Service) deliver(ctx context.Context, record run, mission domain.Mission, correlationID string) error {
	if mission.Status == domain.Completed {
		return nil
	}
	volunteer, err := s.labActor(ctx, record.Scope, mission.VolunteerID)
	if err != nil {
		return err
	}
	for _, stop := range mission.Stops {
		if stop.RemainingQty == 0 {
			continue
		}
		proposalBody, err := json.Marshal(struct {
			StopID      string `json:"stopId"`
			ProposedQty int64  `json:"proposedQty"`
			PlanVersion int64  `json:"planVersion"`
		}{stop.StopID, stop.RemainingQty, mission.PlanVersion})
		if err != nil {
			return err
		}
		proposed, err := s.Custody.HandleReceipt(ctx, volunteer, "POST /v1/missions/{id}/receipts", mission.MissionID, "",
			uuidFor(record.RunID, "propose-"+stop.StopID), correlationID, proposalBody)
		if err != nil {
			return err
		}
		var data struct {
			Receipt domain.Receipt `json:"receipt"`
		}
		if err := json.Unmarshal([]byte(proposed.Response), &data); err != nil {
			return err
		}
		managerID := "lab-shelter-a"
		if stop.ShelterID == seed.AlternativeShelterID {
			managerID = "lab-shelter-b"
		}
		manager, err := s.labActor(ctx, record.Scope, managerID)
		if err != nil {
			return err
		}
		_, err = s.Custody.HandleReceipt(ctx, manager, "POST /v1/missions/{id}/receipts/{receiptId}/confirm", mission.MissionID, data.Receipt.ReceiptID,
			uuidFor(record.RunID, "confirm-"+stop.StopID), correlationID,
			[]byte(fmt.Sprintf(`{"actualQty":%d,"planVersion":%d}`, data.Receipt.ProposedQty, mission.PlanVersion)))
		if err != nil {
			return err
		}
	}
	return nil
}

func (s Service) retryClaim(ctx context.Context, record run, winner, correlationID string) (bool, error) {
	actor, err := s.labActor(ctx, record.Scope, winner)
	if err != nil {
		return false, err
	}
	key := claimKey(record, winner)
	var original domain.IdempotencyResult
	if err := s.Store.Get(ctx, mutation.ResultKey(actor, "CLAIM", key), &original); err != nil {
		return false, err
	}
	again, err := (service.Reservations{Store: s.Store}).Claim(ctx, actor, claimRequest(), key, correlationID)
	if err != nil {
		return false, err
	}
	return again.Response == original.Response && again.StatusCode == original.StatusCode, nil
}

func claimRequest() service.ClaimRequest {
	return service.ClaimRequest{PointID: seed.PointID, BundleID: seed.PrimaryBundleID, ShelterID: seed.PrimaryShelterID}
}

func claimKey(record run, actor string) string { return uuidFor(record.RunID, "claim-"+actor) }

func uuidFor(runID, operation string) string {
	hash := sha256.Sum256([]byte(runID + "#" + operation))
	hash[6] = hash[6]&0x0f | 0x50
	hash[8] = hash[8]&0x3f | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", hash[:4], hash[4:6], hash[6:8], hash[8:10], hash[10:16])
}
