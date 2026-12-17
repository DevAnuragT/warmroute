package service

import (
	"context"
	"errors"
	jitter "math/rand/v2"
	"time"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

// ExpireScope releases all overdue unpicked reservations in scope using
// version-conditioned transactions. It never relies on DynamoDB TTL.
func (s Reservations) ExpireScope(ctx context.Context, scope string, query repository.Queryer, now time.Time, correlationID string) (int, error) {
	if !auth.ValidScope(scope) {
		return 0, invalid()
	}
	cutoff := domain.SortTime(now.UTC())
	expired := 0
	for cursor := ""; ; {
		var page []domain.Mission
		next, err := query.QueryPage(ctx, repository.Missions, scope, cursor, 100, &page)
		if err != nil {
			return expired, err
		}
		for _, m := range page {
			if m.Status != domain.Reserved || m.ExpiresAt == "" || m.ExpiresAt > cutoff {
				continue
			}
			released, err := s.ExpireMission(ctx, scope, m.MissionID, now, correlationID)
			if err != nil {
				return expired, err
			}
			if released {
				expired++
			}
		}
		if next == "" {
			return expired, nil
		}
		if next <= cursor {
			return expired, repository.ErrConflict
		}
		cursor = next
	}
}

// ExpireMission releases a single unpicked reservation if its expiresAt has passed.
func (s Reservations) ExpireMission(ctx context.Context, scope, missionID string, now time.Time, correlationID string) (bool, error) {
	if !auth.ValidScope(scope) || !ValidID(missionID) {
		return false, invalid()
	}
	cutoff := domain.SortTime(now.UTC())
	const attempts = 5
	for attempt := 0; attempt < attempts; attempt++ {
		if err := ctx.Err(); err != nil {
			return false, err
		}
		tx := reservation{
			store: s.Store,
			actor: domain.Actor{Scope: scope, User: domain.User{UserID: "EXPIRY_WORKER"}},
			now:   domain.SortTime(time.Now().UTC()),
			clock: now.UTC(),
		}
		if err := s.Store.Get(ctx, key(repository.Missions, scope, missionID), &tx.mission); err != nil {
			if errors.Is(err, repository.ErrNotFound) {
				return false, nil
			}
			return false, err
		}
		if tx.mission.Status != domain.Reserved || tx.mission.ExpiresAt == "" || tx.mission.ExpiresAt > cutoff {
			return false, nil
		}
		if err := tx.releaseReservation(ctx, missionID); err != nil {
			if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
				return false, err
			}
		} else {
			_, err := tx.commit(ctx, "EXPIRE_RESERVATION", correlationID, repository.Key{}, "")
			if err == nil {
				return true, nil
			}
			if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
				return false, err
			}
		}
		select {
		case <-ctx.Done():
			return false, ctx.Err()
		case <-time.After(jitter.N(10 * time.Millisecond << attempt)):
		}
	}
	return false, repository.ErrContention
}
