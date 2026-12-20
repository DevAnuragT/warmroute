package transport

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type ReservationExpirer interface {
	ExpireScope(ctx context.Context, scope string, query repository.Queryer, now time.Time, correlationID string) (int, error)
}

type Worker struct {
	Scope  string
	Stream DemandStream
	Expiry ReservationExpirer
	Query  repository.Queryer
}

func (w Worker) Handle(ctx context.Context, raw json.RawMessage) (any, error) {
	var envelope struct {
		Records    json.RawMessage `json:"Records"`
		ID         string          `json:"id"`
		Source     string          `json:"source"`
		DetailType string          `json:"detail-type"`
		Time       time.Time       `json:"time"`
	}
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return nil, err
	}
	if len(envelope.Records) > 0 && string(envelope.Records) != "null" {
		var ddb events.DynamoDBEvent
		if err := json.Unmarshal(raw, &ddb); err != nil {
			return nil, err
		}
		return w.Stream.Handle(ctx, ddb)
	}
	now := envelope.Time
	if now.IsZero() {
		now = time.Now().UTC()
	}
	correlation := envelope.ID
	if correlation == "" {
		correlation = "scheduled-expiry"
	}
	// A discarded stream record must not strand a pilot demand. Leave time
	// for expiry even if an individual partition is under contention.
	recovery, cancel := context.WithTimeout(ctx, 20*time.Second)
	repairErr := w.recoverDemand(recovery, correlation)
	cancel()
	count, err := w.Expiry.ExpireScope(ctx, w.Scope, w.Query, now, correlation)
	if err = errors.Join(err, repairErr); err != nil {
		return nil, err
	}
	slog.InfoContext(ctx, "reservation expiry sweep", "scope", w.Scope, "expired", count, "correlationId", correlation)
	return struct {
		Expired int `json:"expired"`
	}{Expired: count}, nil
}

// Revisit current base records, never replay a historical allocation. A
// committed prefix remains durable on timeout. Rotate the starting point
// across sweeps so one failing partition cannot starve the others.
func (w Worker) recoverDemand(ctx context.Context, id string) error {
	var pending []domain.Demand
	for cursor := ""; ; {
		var rows []domain.Demand
		next, err := w.Query.QueryPage(ctx, repository.Demands, w.Scope, cursor, 100, &rows)
		if err != nil {
			return err
		}
		for _, d := range rows {
			if d.ReconcileStatus == domain.Pending || d.Committed > d.OutstandingNeed {
				pending = append(pending, d)
			}
		}
		if next == "" {
			break
		}
		if next <= cursor {
			return repository.ErrConflict
		}
		cursor = next
	}
	var failures []error
	start := int(time.Now().Unix() / 300)
	for i := range pending {
		if ctx.Err() != nil {
			return errors.Join(ctx.Err(), errors.Join(failures...))
		}
		d := pending[(i+start)%len(pending)]
		attempt, cancel := context.WithTimeout(ctx, 4*time.Second)
		_, err := w.Stream.Engine.Run(attempt, w.Scope, d.ShelterID, d.ItemType, id)
		cancel()
		if err != nil {
			failures = append(failures, fmt.Errorf("pending demand %s/%s: %w", d.ShelterID, d.ItemType, err))
		}
	}
	slog.InfoContext(ctx, "pending demand sweep", "found", len(pending), "failed", len(failures))
	return errors.Join(failures...)
}
