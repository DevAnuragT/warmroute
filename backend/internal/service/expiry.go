package service

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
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
	var failures []error
	index, indexed := query.(repository.MissionIndex)
	for cursor := ""; ; {
		var page []domain.Mission
		var next string
		var err error
		if indexed {
			// Bound the read to reservations. Their expiry can be configured per
			// claim, so check the actual deadline instead of assuming a fixed TTL.
			page, next, err = index.MissionCandidates(ctx, scope, "", domain.Reserved, cursor, 100)
		} else {
			next, err = query.QueryPage(ctx, repository.Missions, scope, cursor, 100, &page)
		}
		if err != nil {
			return expired, errors.Join(err, errors.Join(failures...))
		}
		for _, m := range page {
			if m.Status != domain.Reserved || m.ExpiresAt == "" || m.ExpiresAt > cutoff {
				continue
			}
			attempt, cancel := context.WithTimeout(ctx, 4*time.Second)
			released, err := s.ExpireMission(attempt, scope, m.MissionID, now, correlationID)
			cancel()
			if err != nil {
				if ctx.Err() != nil {
					return expired, errors.Join(ctx.Err(), errors.Join(failures...))
				}
				slog.ErrorContext(ctx, "reservation expiry failed", "missionId", m.MissionID, "correlationId", correlationID, "error", err)
				failures = append(failures, fmt.Errorf("expire %s: %w", m.MissionID, err))
				continue
			}
			if released {
				expired++
			}
		}
		if next == "" {
			return expired, errors.Join(failures...)
		}
		if indexed && cursor != "" && next >= cursor || !indexed && next <= cursor {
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
