package transport

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"testing"
	"time"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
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

type tracksExpiry struct {
	scopes []string
	corr   []string
}

func (e *tracksExpiry) ExpireScope(_ context.Context, scope string, _ repository.Queryer, _ time.Time, correlationID string) (int, error) {
	e.scopes = append(e.scopes, scope)
	e.corr = append(e.corr, correlationID)
	return 2, nil
}

func TestWorkerDispatchesStreamAndScheduleEvents(t *testing.T) {
	demand := &tracksDemand{}
	expiry := &tracksExpiry{}
	w := Worker{
		Scope:  "south-delhi#demo",
		Stream: DemandStream{Engine: demand},
		Expiry: expiry, Query: demandFixture{},
	}

	rawSchedule := []byte(`{"id":"evt-123","source":"aws.events","detail-type":"Scheduled Event","time":"2026-12-17T12:30:00Z"}`)
	res, err := w.Handle(context.Background(), rawSchedule)
	if err != nil || len(expiry.scopes) != 1 || expiry.scopes[0] != "south-delhi#demo" || expiry.corr[0] != "evt-123" {
		t.Fatalf("unexpected schedule dispatch: res=%+v err=%v expiry=%+v", res, err, expiry)
	}

	rawStream, err := json.Marshal(events.DynamoDBEvent{
		Records: []events.DynamoDBEventRecord{{
			EventName: "INSERT",
			EventID:   "ddb-1",
			Change: events.DynamoDBStreamRecord{
				SequenceNumber: "1",
				Keys: map[string]events.DynamoDBAttributeValue{
					"pk": events.NewStringAttribute("south-delhi#demo"),
					"sk": events.NewStringAttribute("aiims#" + domain.Blanket),
				},
				NewImage: map[string]events.DynamoDBAttributeValue{
					"needRevision":    events.NewNumberAttribute("2"),
					"committed":       events.NewNumberAttribute("40"),
					"outstandingNeed": events.NewNumberAttribute("10"),
					"reconcileStatus": events.NewStringAttribute(domain.Pending),
				},
			},
		}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.Handle(context.Background(), rawStream); err != nil || !slices.Equal(demand.calls, []string{"aiims"}) {
		t.Fatalf("unexpected stream dispatch: calls=%v err=%v", demand.calls, err)
	}
}

type demandFixture []domain.Demand

func (d demandFixture) QueryPage(_ context.Context, t repository.Table, pk, after string, _ int32, dst any) (string, error) {
	if t != repository.Demands || pk != "south-delhi#demo" {
		return "", errors.New("unexpected partition")
	}
	rows := dst.(*[]domain.Demand)
	if after == "" && len(d) > 1 {
		*rows = d[:1]
		return "a", nil
	}
	if after != "" {
		d = d[1:]
	}
	*rows = d
	return "", nil
}
func TestRecoveryContinuesAfterError(t *testing.T) {
	d := &tracksDemand{}
	e := &tracksExpiry{}
	w := Worker{Scope: "south-delhi#demo", Stream: DemandStream{Engine: d}, Expiry: e, Query: demandFixture{
		{ShelterID: "failed", ReconcileStatus: domain.Pending},
		{ShelterID: "covered", ReconcileStatus: domain.Ready},
		{ShelterID: "excess", Committed: 1, ReconcileStatus: domain.Ready},
	}}
	_, err := w.Handle(t.Context(), []byte(`{"source":"aws.events"}`))
	slices.Sort(d.calls)
	if err == nil || !slices.Equal(d.calls, []string{"excess", "failed"}) || len(e.scopes) != 1 {
		t.Fatalf("calls %v expiry %v err %v", d.calls, e.scopes, err)
	}
}
