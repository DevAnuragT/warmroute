package repository

import (
	"context"
	"errors"

	"warmroute/backend/internal/domain"
)

type missionGuard struct {
	Version       int64 `json:"version"`
	OwnersIndexed bool  `json:"ownersIndexed"`
}

func NewMissionGuard(scope, sub string) Write {
	return Write{Key: Key{Table: Users, PK: scope + "#mission-guards", SK: sub}, Action: Create, Value: missionGuard{Version: 1, OwnersIndexed: true}}
}

// AdvanceMissionGuard serializes mission creation with role changes. A legacy
// guard has no coverage marker, so approval must still check the base partition.
func AdvanceMissionGuard(ctx context.Context, store Store, scope, sub string) (Write, error) {
	write := NewMissionGuard(scope, sub)
	var guard missionGuard
	err := store.Get(ctx, write.Key, &guard)
	if errors.Is(err, ErrNotFound) {
		return write, nil
	}
	if err != nil {
		return Write{}, err
	}
	guard.Version++
	return Write{Key: write.Key, Action: Replace, Version: guard.Version - 1, Value: guard}, nil
}

func ownerPartition(scope, sub string) string { return scope + "#active#" + sub }

func ClaimOwner(scope string, m domain.Mission) Write {
	return Write{Key: Key{Table: Missions, PK: ownerPartition(scope, m.VolunteerID), SK: m.MissionID}, Action: Create, Value: struct {
		Version   int64  `json:"version"`
		MissionID string `json:"missionId"`
	}{1, m.MissionID}}
}

func ReleaseOwner(scope string, m domain.Mission) Write {
	return Write{Key: Key{Table: Missions, PK: ownerPartition(scope, m.VolunteerID), SK: m.MissionID}, Action: Delete, Version: 1}
}

// HasActiveMission uses strongly consistent ownership rows. A lagging GSI
// cannot authorize promotion. Read the guard first and commit it with approval.
func HasActiveMission(ctx context.Context, store Store, query Queryer, scope, sub string, guard Write) (bool, error) {
	indexed := guard.Action == Replace && guard.Value.(missionGuard).OwnersIndexed
	partition := scope
	if indexed {
		partition = ownerPartition(scope, sub)
	}
	for cursor := ""; ; {
		var missions []domain.Mission
		next, err := query.QueryPage(ctx, Missions, partition, cursor, 100, &missions)
		if err != nil {
			return false, err
		}
		for _, m := range missions {
			if indexed {
				var current domain.Mission
				if err := store.Get(ctx, Key{Table: Missions, PK: scope, SK: m.MissionID}, &current); err != nil {
					return false, err
				}
				if current.MissionID != m.MissionID || current.VolunteerID != sub {
					return false, ErrConflict
				}
				m = current
			}
			if m.VolunteerID == sub && (m.Status == domain.Reserved || m.Status == domain.InTransit) {
				return true, nil
			}
		}
		if next == "" {
			return false, nil
		}
		if next <= cursor {
			return false, ErrConflict
		}
		cursor = next
	}
}
