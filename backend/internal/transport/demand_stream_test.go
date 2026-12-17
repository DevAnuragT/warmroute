package transport

import (
	"context"
	"errors"
	"slices"
	"testing"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/domain"
)

type tracksDemand struct{ calls []string }

func (t *tracksDemand) Run(_ context.Context, _, shelter, _, _ string) (domain.Demand, error) {
	t.calls = append(t.calls, shelter)
	if shelter == "failed" {
		return domain.Demand{}, errors.New("temporary failure")
	}
	return domain.Demand{ReconcileStatus: domain.Ready}, nil
}

func TestDemandStreamPartialFailures(t *testing.T) {
	makeEvent := func(shelter, previous, seq string) events.DynamoDBEventRecord {
		return events.DynamoDBEventRecord{EventName: "MODIFY", EventID: "stream-" + seq, Change: events.DynamoDBStreamRecord{
			SequenceNumber: seq,
			Keys: map[string]events.DynamoDBAttributeValue{
				"pk": events.NewStringAttribute("south-delhi#stream-spec"),
				"sk": events.NewStringAttribute(shelter + "#" + domain.Blanket),
			},
			OldImage: map[string]events.DynamoDBAttributeValue{"needRevision": events.NewNumberAttribute(previous)},
			NewImage: map[string]events.DynamoDBAttributeValue{
				"needRevision": events.NewNumberAttribute("2"), "committed": events.NewNumberAttribute("40"),
				"outstandingNeed": events.NewNumberAttribute("10"), "reconcileStatus": events.NewStringAttribute(domain.Pending),
			},
		}}
	}
	malformed := makeEvent("invalid", "1", "100")
	delete(malformed.Change.NewImage, "needRevision")
	called := &tracksDemand{}
	result, err := (DemandStream{Engine: called}).Handle(context.Background(), events.DynamoDBEvent{
		Records: []events.DynamoDBEventRecord{
			malformed, makeEvent("commit-only", "2", "101"), makeEvent("failed", "1", "102"), makeEvent("ok", "1", "103"),
		},
	})
	want := []events.DynamoDBBatchItemFailure{{ItemIdentifier: "100"}, {ItemIdentifier: "102"}}
	if err != nil || !slices.Equal(result.BatchItemFailures, want) || !slices.Equal(called.calls, []string{"failed", "ok"}) {
		t.Fatalf("expected only failed sequences, response=%+v calls=%v err=%v", result, called.calls, err)
	}
}
