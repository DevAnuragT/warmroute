package tests

import (
	"context"
	"fmt"
	"os"
	"testing"
	"time"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodbstreams"
	streamTypes "github.com/aws/aws-sdk-go-v2/service/dynamodbstreams/types"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/catalog"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/lab"
	"warmroute/backend/internal/reconcile"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func TestLabAgainstDynamoDBAndDemandStream(t *testing.T) {
	ctx, client := localDynamo(t)
	tables := createTables(t, ctx, client)
	store := repository.NewDynamo(client, tables)
	const scope = "south-delhi#lab-integration"
	people := seed.Subjects{Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4)}
	if err := seed.Pilot(ctx, store, scope, people); err != nil {
		t.Fatal(err)
	}
	engine := reconcile.Engine{Store: store, Query: store}
	receiptService := custody.Service{Store: store}
	catalogService := catalog.Writes{Store: store}
	api := transport.API{
		Membership: auth.Membership{Store: store, Scope: scope}, Reservations: service.Reservations{Store: store},
		Browse: browse.Reads{Store: store, Query: store}, Custody: receiptService, Catalog: catalogService,
		Reassigner: engine, Repair: transport.Repair{Store: store, Engine: engine},
		Lab: lab.Service{Store: store, Query: store, Custody: receiptService, Catalog: catalogService},
	}

	const create = "POST /v1/lab/runs"
	const get = "GET /v1/lab/runs/{id}"
	const action = "POST /v1/lab/runs/{id}/actions"
	invokeCoordinator := func(route, id, body string, key int) events.APIGatewayV2HTTPResponse {
		return invoke(ctx, api, route, people.Coordinator, "access", uuid(key), id, body)
	}
	expectCode(t, invoke(ctx, api, create, people.Volunteer, "access", uuid(40), "", `{}`), 403, "FORBIDDEN")
	refResponse := invokeCoordinator(create, "", `{}`, 41)
	ref := decodeResponse[lab.Reference](t, refResponse, 201)
	if replay := invokeCoordinator(create, "", `{}`, 41); replay.StatusCode != 201 || replay.Body != refResponse.Body {
		t.Fatalf("create replay: %d %s", replay.StatusCode, replay.Body)
	}

	getSnapshot := func() lab.Snapshot {
		t.Helper()
		return decodeResponse[lab.Snapshot](t, invokeCoordinator(get, ref.RunID, "", 42), 200)
	}
	step := func(name string, key int) lab.ActionResponse {
		t.Helper()
		body := fmt.Sprintf(`{"action":%q}`, name)
		return decodeResponse[lab.ActionResponse](t, invokeCoordinator(action, ref.RunID, body, key), 200)
	}
	assert := func(s lab.Snapshot, stage string, available, reserved, transit, delivered int64) {
		t.Helper()
		if s.Stage != stage || s.Batch.Available != available || s.Batch.Reserved != reserved || s.Batch.InTransit != transit || s.Batch.Delivered != delivered ||
			!s.Integrity.BatchConserved || !s.Integrity.CargoConserved || !s.Integrity.CommitmentsConserved {
			t.Fatalf("unexpected %s snapshot: %+v", stage, s)
		}
	}
	assert(getSnapshot(), "READY", 50, 0, 0, 0)
	race := decodeResponse[lab.ActionResponse](t, invokeCoordinator(action, ref.RunID, `{"action":"RACE","attempts":20}`, 43), 200)
	assert(race.Snapshot, "CLAIMED", 10, 40, 0, 0)
	var won, conflicts int
	for _, a := range race.Attempts {
		if a.StatusCode == 201 {
			won++
		}
		if a.StatusCode == 409 && a.Code == "BUNDLE_TAKEN" {
			conflicts++
		}
	}
	if won != 1 || conflicts != 19 {
		t.Fatalf("unexpected lab race: %+v", race.Attempts)
	}
	t.Log("Lab race recorded one actual claim and 19 bundle conflicts")
	expectCode(t, invokeCoordinator(action, ref.RunID, `{"action":"PICKUP"}`, 43), 409, "KEY_REUSED")
	assert(step("PICKUP", 44).Snapshot, "IN_TRANSIT", 10, 0, 40, 0)
	assert(step("REDUCE_DEMAND", 45).Snapshot, "RECONCILING", 10, 0, 40, 0)

	const uuidKey = "LAB_RUN#"
	var run struct {
		Scope string `json:"scope"`
	}
	if err := store.Get(ctx, repository.Key{Table: repository.Idempotency, PK: scope + "#" + people.Coordinator, SK: uuidKey + ref.RunID}, &run); err != nil {
		t.Fatal(err)
	}
	streamRecord := demandReductionRecord(t, ctx, client, tables[repository.Demands], run.Scope)
	handler := transport.DemandStream{Engine: engine}
	for i := 0; i < 2; i++ {
		result, err := handler.Handle(ctx, events.DynamoDBEvent{Records: []events.DynamoDBEventRecord{streamRecord}})
		if err != nil || len(result.BatchItemFailures) != 0 {
			t.Fatalf("stream attempt %d: %+v %v", i+1, result, err)
		}
	}
	updated := getSnapshot()
	assert(updated, "PLAN_UPDATED", 10, 0, 40, 0)
	m := updated.Mission
	if m == nil || m.PlanVersion != 2 || m.AcknowledgedVersion != 1 || m.PlanChange == nil || len(m.Stops) != 2 ||
		m.Stops[0].ShelterID != seed.PrimaryShelterID || m.Stops[0].RemainingQty != 10 ||
		m.Stops[1].ShelterID != seed.AlternativeShelterID || m.Stops[1].RemainingQty != 30 {
		t.Fatalf("unexpected revised mission: %+v", m)
	}
	t.Log("Demand stream replay preserved A=10, B=30 and 40 in transit")
	var labUser domain.User
	if err := store.Get(ctx, repository.Key{Table: repository.Users, PK: run.Scope, SK: m.VolunteerID}, &labUser); err != nil {
		t.Fatal(err)
	}
	_, err := receiptService.Acknowledge(ctx, domain.Actor{Scope: run.Scope, User: labUser}, m.MissionID, uuid(47), "stale-ack", []byte(`{"planVersion":1}`))
	if problem, ok := err.(*domain.Problem); !ok || problem.Code != "STALE_PLAN" {
		t.Fatalf("stale acknowledgement accepted: %v", err)
	}
	assert(step("ACKNOWLEDGE", 46).Snapshot, "ACKNOWLEDGED", 10, 0, 40, 0)
	complete := step("DELIVER", 48).Snapshot
	assert(complete, "COMPLETE", 10, 0, 0, 40)
	replay := step("RETRY_CLAIM", 49)
	if replay.ReplayMatched == nil || !*replay.ReplayMatched {
		t.Fatal("lab claim replay did not match the winning result")
	}
	assert(replay.Snapshot, "COMPLETE", 10, 0, 0, 40)
	persisted := getSnapshot()
	if len(persisted.RaceAttempts) != 20 || persisted.ReplayMatched == nil || !*persisted.ReplayMatched {
		t.Fatal("Lab evidence was lost after a fresh GET")
	}

	pilot := decodeResponse[browse.Dashboard](t, invokeCoordinator("GET /v1/dashboard", "", "", 50), 200)
	if len(pilot.Stock) != 2 || pilot.Stock[0].Available != 50 || pilot.Stock[0].Delivered != 0 || pilot.ActiveMissionCount != 0 {
		t.Fatalf("Lab activity leaked into pilot workspace: %+v", pilot)
	}
}

func demandReductionRecord(t *testing.T, ctx context.Context, client *dynamodb.Client, table, scope string) events.DynamoDBEventRecord {
	t.Helper()
	desc, err := client.DescribeTable(ctx, &dynamodb.DescribeTableInput{TableName: aws.String(table)})
	if err != nil || desc.Table.LatestStreamArn == nil {
		t.Fatalf("demand stream unavailable: %v", err)
	}
	port := os.Getenv("WARMROUTE_DYNAMODB_LOCAL_PORT")
	stream := dynamodbstreams.New(dynamodbstreams.Options{Region: "us-east-1", BaseEndpoint: aws.String("http://127.0.0.1:" + port),
		Credentials: credentials.NewStaticCredentialsProvider("warmroute", "local", "")})
	arn := desc.Table.LatestStreamArn
	info, err := stream.DescribeStream(ctx, &dynamodbstreams.DescribeStreamInput{StreamArn: arn})
	if err != nil {
		t.Fatal(err)
	}
	if len(info.StreamDescription.Shards) == 0 {
		t.Fatal("no demand stream shards")
	}
	var iterators []*string
	for _, shard := range info.StreamDescription.Shards {
		iterator, err := stream.GetShardIterator(ctx, &dynamodbstreams.GetShardIteratorInput{
			StreamArn: arn, ShardId: shard.ShardId, ShardIteratorType: streamTypes.ShardIteratorTypeTrimHorizon})
		if err != nil {
			t.Fatal(err)
		}
		iterators = append(iterators, iterator.ShardIterator)
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		for i, iterator := range iterators {
			if iterator == nil {
				continue
			}
			page, err := stream.GetRecords(ctx, &dynamodbstreams.GetRecordsInput{ShardIterator: iterator, Limit: aws.Int32(100)})
			if err != nil {
				t.Fatal(err)
			}
			iterators[i] = page.NextShardIterator
			for _, record := range page.Records {
				change := record.Dynamodb
				if change == nil {
					continue
				}
				keys, latest, previous := streamAttrs(change.Keys), streamAttrs(change.NewImage), streamAttrs(change.OldImage)
				if keys["pk"].String() == scope && keys["sk"].String() == seed.PrimaryShelterID+"#"+domain.Blanket &&
					latest["needRevision"].DataType() == events.DataTypeNumber && latest["needRevision"].Number() == "2" &&
					previous["needRevision"].DataType() == events.DataTypeNumber && previous["needRevision"].Number() == "1" {
					return events.DynamoDBEventRecord{EventID: aws.ToString(record.EventID), EventName: string(record.EventName),
						Change: events.DynamoDBStreamRecord{Keys: keys, NewImage: latest, OldImage: previous, SequenceNumber: aws.ToString(change.SequenceNumber)}}
				}
			}
		}
		select {
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		case <-time.After(25 * time.Millisecond):
		}
	}
	t.Fatal("did not observe the manager demand reduction in DynamoDB Streams")
	return events.DynamoDBEventRecord{}
}

func streamAttrs(values map[string]streamTypes.AttributeValue) map[string]events.DynamoDBAttributeValue {
	result := make(map[string]events.DynamoDBAttributeValue, len(values))
	for key, value := range values {
		switch value := value.(type) {
		case *streamTypes.AttributeValueMemberS:
			result[key] = events.NewStringAttribute(value.Value)
		case *streamTypes.AttributeValueMemberN:
			result[key] = events.NewNumberAttribute(value.Value)
		}
	}
	return result
}
