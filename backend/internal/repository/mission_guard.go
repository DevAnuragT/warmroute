package repository

import (
	"context"
	"errors"
)

// AdvanceMissionGuard serializes mission creation with role changes that need
// to establish that a volunteer has no active missions.
func AdvanceMissionGuard(ctx context.Context, store Store, scope, sub string) (Write, error) {
	key := Key{Table: Users, PK: scope + "#mission-guards", SK: sub}
	var guard struct {
		Version int64 `json:"version"`
	}
	err := store.Get(ctx, key, &guard)
	if errors.Is(err, ErrNotFound) {
		guard.Version = 1
		return Write{Key: key, Action: Create, Value: guard}, nil
	}
	if err != nil {
		return Write{}, err
	}
	previous := guard.Version
	guard.Version++
	return Write{Key: key, Action: Replace, Version: previous, Value: guard}, nil
}
