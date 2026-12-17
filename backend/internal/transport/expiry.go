package transport

import (
	"context"
	"encoding/json"
	"log/slog"
	"time"

	"github.com/aws/aws-lambda-go/events"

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
	count, err := w.Expiry.ExpireScope(ctx, w.Scope, w.Query, now, correlation)
	if err != nil {
		return nil, err
	}
	slog.InfoContext(ctx, "reservation expiry sweep", "scope", w.Scope, "expired", count, "correlationId", correlation)
	return struct {
		Expired int `json:"expired"`
	}{Expired: count}, nil
}
