package custody

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type Service struct {
	Store repository.Store
}

func decodeCustodyPayload(body []byte, dst any) bool {
	decoder := json.NewDecoder(bytes.NewReader(body))
	decoder.DisallowUnknownFields()
	return decoder.Decode(dst) == nil && decoder.Decode(new(any)) == io.EOF
}

func positiveField(body []byte, field string) (int64, bool) {
	decoder := json.NewDecoder(bytes.NewReader(body))
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return 0, false
	}
	if token, err := decoder.Token(); err != nil || token != field {
		return 0, false
	}
	var value int64
	if decoder.Decode(&value) != nil || value < 1 {
		return 0, false
	}
	if token, err := decoder.Token(); err != nil || token != json.Delim('}') {
		return 0, false
	}
	_, err := decoder.Token()
	return value, err == io.EOF
}

func (s Service) getMission(ctx context.Context, scope, missionID string) (domain.Mission, error) {
	var mission domain.Mission
	err := s.Store.Get(ctx, missionKey(scope, missionID), &mission)
	if err != nil {
		return domain.Mission{}, err
	}
	if mission.MissionID != missionID {
		return domain.Mission{}, errors.New("mission identity mismatch")
	}
	return mission, nil
}

func missionKey(scope, id string) repository.Key {
	return repository.Key{Table: repository.Missions, PK: scope, SK: id}
}

func replace(key repository.Key, previous int64, next any) repository.Write {
	return repository.Write{Key: key, Action: repository.Replace, Version: previous, Value: next}
}

func check(key repository.Key, version int64) repository.Write {
	return repository.Write{Key: key, Action: repository.Check, Version: version}
}

func conflict(code, message string) *domain.Problem {
	return &domain.Problem{Status: 409, Code: code, Message: message}
}

func stale(version int64) *domain.Problem {
	return &domain.Problem{Status: 409, Code: "STALE_VERSION", Message: "Refresh the mission and try again.", CurrentVersion: version}
}

func stalePlan(version int64) *domain.Problem {
	return &domain.Problem{Status: 409, Code: "STALE_PLAN", Message: "Refresh and review the updated delivery plan.", CurrentVersion: version}
}

func (s Service) volunteerTransition(ctx context.Context, actor domain.Actor, missionID, operation, key, correlationID string, payload any,
	prepare func(ctx context.Context, before domain.Mission, now string) (mutation.Change, error),
) (domain.IdempotencyResult, error) {
	if actor.User.Role != domain.Volunteer {
		return domain.IdempotencyResult{}, mutation.Forbidden()
	}
	load := func(ctx context.Context) (domain.Mission, error) {
		mission, err := s.getMission(ctx, actor.Scope, missionID)
		if err != nil {
			return domain.Mission{}, err
		}
		if mission.VolunteerID != actor.User.UserID {
			return domain.Mission{}, repository.ErrNotFound
		}
		return mission, nil
	}
	return (mutation.Runner{Store: s.Store}).Run(ctx, actor, operation, key, correlationID, payload,
		func(ctx context.Context, now string) (mutation.Change, error) {
			before, err := load(ctx)
			if err != nil {
				return mutation.Change{}, err
			}
			return prepare(ctx, before, now)
		},
		func(domain.IdempotencyResult) error {
			_, err := load(ctx)
			return err
		},
	)
}
