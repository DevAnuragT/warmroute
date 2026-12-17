package transport

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/service"
)

type DemandReconciler interface {
	Run(ctx context.Context, scope, shelterID, itemType, correlationID string) (domain.Demand, error)
}

type DemandStream struct {
	Engine DemandReconciler
}

func (s DemandStream) Handle(ctx context.Context, event events.DynamoDBEvent) (events.DynamoDBEventResponse, error) {
	started := time.Now()
	response := events.DynamoDBEventResponse{BatchItemFailures: []events.DynamoDBBatchItemFailure{}}
	for _, record := range event.Records {
		if err := s.process(ctx, record); err != nil {
			slog.Error("demand reconciliation needs repair", "eventId", record.EventID, "sequence", record.Change.SequenceNumber, "error", err)
			if record.Change.SequenceNumber == "" {
				return response, fmt.Errorf("stream record missing sequence number: %w", err)
			}
			response.BatchItemFailures = append(response.BatchItemFailures, events.DynamoDBBatchItemFailure{
				ItemIdentifier: record.Change.SequenceNumber,
			})
		}
	}
	slog.InfoContext(ctx, "demand stream batch", "records", len(event.Records), "failed", len(response.BatchItemFailures), "latencyMs", time.Since(started).Milliseconds())
	return response, nil
}

func (s DemandStream) process(ctx context.Context, record events.DynamoDBEventRecord) error {
	switch record.EventName {
	case string(events.DynamoDBOperationTypeInsert), string(events.DynamoDBOperationTypeModify):
	case string(events.DynamoDBOperationTypeRemove):
		return nil
	default:
		return fmt.Errorf("unexpected event name %q", record.EventName)
	}
	next := record.Change.NewImage
	revision, err := streamInteger(next["needRevision"])
	if err != nil {
		return fmt.Errorf("invalid need revision: %w", err)
	}
	if record.EventName == string(events.DynamoDBOperationTypeModify) {
		old, err := streamInteger(record.Change.OldImage["needRevision"])
		if err != nil {
			return fmt.Errorf("invalid prior need revision: %w", err)
		}
		if old == revision {
			return nil
		}
	}
	status, ok := streamString(next["reconcileStatus"])
	committed, committedErr := streamInteger(next["committed"])
	need, needErr := streamInteger(next["outstandingNeed"])
	if !ok || committedErr != nil || needErr != nil {
		return errors.New("invalid demand attributes")
	}
	if status == domain.Ready && committed <= need {
		return nil
	}
	scope, scopeOK := streamString(record.Change.Keys["pk"])
	demandKey, keyOK := streamString(record.Change.Keys["sk"])
	shelterID, item, found := strings.Cut(demandKey, "#")
	if !scopeOK || !keyOK || !found || !auth.ValidScope(scope) || !service.ValidID(shelterID) ||
		(item != domain.Blanket && item != domain.Jacket) {
		return errors.New("invalid demand stream key")
	}
	_, err = s.Engine.Run(ctx, scope, shelterID, item, record.EventID)
	return err
}

func streamString(value events.DynamoDBAttributeValue) (string, bool) {
	if value.DataType() != events.DataTypeString {
		return "", false
	}
	return value.String(), true
}

func streamInteger(value events.DynamoDBAttributeValue) (int64, error) {
	if value.DataType() != events.DataTypeNumber {
		return 0, errors.New("expected integer")
	}
	return value.Int64()
}
