package tests

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func TestReservationRaceAndCancellation(t *testing.T) {
	ctx, client := localDynamo(t)
	tables := createTables(t, ctx, client)
	verifyReservationRace(t, ctx, client, tables, "south-delhi#integration")
}

// TestAWSReservationRace is opt-in for the approved test stack. It keeps
// audit rows under a new isolated scope for independently checking outcomes.
func TestAWSReservationRace(t *testing.T) {
	if os.Getenv("WARMROUTE_VERIFY_AWS") != "1" {
		t.Skip("set WARMROUTE_VERIFY_AWS=1 only with approved AWS test access and budget")
	}
	scope := os.Getenv("WARMROUTE_VERIFY_AWS_SCOPE")
	_, workspace, _ := strings.Cut(scope, "#")
	if !auth.ValidScope(scope) || !strings.HasPrefix(workspace, "audit_") {
		t.Fatal("provide a fresh audit_ workspace in WARMROUTE_VERIFY_AWS_SCOPE")
	}
	tables, err := repository.TablesFromEnv()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	cfg, err := config.LoadDefaultConfig(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Region == "" || cfg.BaseEndpoint != nil || os.Getenv("AWS_ENDPOINT_URL_DYNAMODB") != "" {
		t.Fatal("configure an AWS region and remove DynamoDB endpoint overrides")
	}
	t.Logf("AWS region %s, isolated evidence scope %s", cfg.Region, scope)
	verifyReservationRace(t, ctx, dynamodb.NewFromConfig(cfg), tables, scope)
}

func verifyReservationRace(t *testing.T, ctx context.Context, client *dynamodb.Client, tables map[repository.Table]string, scope string) {
	t.Helper()
	store := repository.NewDynamo(client, tables)
	subjects := seed.Subjects{
		Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4),
	}
	if err := seed.Pilot(ctx, store, scope, subjects); err != nil {
		t.Fatal(err)
	}
	if err := seed.Pilot(ctx, store, scope, subjects); !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
		t.Fatalf("second seed should conflict, got %v", err)
	}
	initial := domain.Versioned{Version: 1, CreatedAt: domain.SortTime(time.Now()), UpdatedAt: domain.SortTime(time.Now())}
	const count = 100
	var volunteers []repository.Write
	for i := range count {
		sub := uuid(i + 100)
		volunteers = append(volunteers, repository.Write{
			Key:    repository.Key{Table: repository.Users, PK: scope, SK: sub},
			Action: repository.Create,
			Value:  domain.User{Versioned: initial, UserID: sub, CognitoSub: sub, Active: true, Role: domain.Volunteer},
		})
	}
	if err := store.Transact(ctx, volunteers); err != nil {
		t.Fatal(err)
	}
	api := transport.API{
		Membership:   auth.Membership{Store: store, Scope: scope},
		Reservations: service.Reservations{Store: store},
	}

	const claim = "POST /v1/missions/claim"
	const cancelRoute = "POST /v1/missions/{id}/cancel"
	body := fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q,"expectedBundleVersion":1}`, seed.PointID, seed.PrimaryBundleID, seed.PrimaryShelterID)
	for _, wanted := range []struct {
		label    string
		route    string
		sub      string
		tokenUse string
		code     int
	}{
		{"unapproved membership", "GET /v1/me", uuid(5), "access", 403},
		{"wrong token type", "GET /v1/me", subjects.Volunteer, "id", 401},
		{"approved shelter manager profile", "GET /v1/me", subjects.ShelterManager, "access", 200},
		{"wrong role cannot claim", claim, subjects.ShelterManager, "access", 403},
	} {
		resp := invoke(ctx, api, wanted.route, wanted.sub, wanted.tokenUse, uuid(500), "", body)
		if resp.StatusCode != wanted.code {
			t.Fatalf("%s: %d %s", wanted.label, resp.StatusCode, resp.Body)
		}
	}

	start := make(chan struct{})
	results := make([]events.APIGatewayV2HTTPResponse, count)
	var racers sync.WaitGroup
	for i := range results {
		racers.Add(1)
		go func(i int) {
			defer racers.Done()
			<-start
			results[i] = invoke(ctx, api, claim, uuid(i+100), "access", uuid(i+1000), "", body)
		}(i)
	}
	close(start)
	racers.Wait()
	winner := -1
	for i, resp := range results {
		if resp.StatusCode == 201 {
			if winner != -1 {
				t.Fatalf("multiple claims succeeded: %d and %d", winner, i)
			}
			winner = i
			continue
		}
		expectCode(t, resp, 409, "BUNDLE_TAKEN")
	}
	if winner == -1 {
		t.Fatal("no successful claim")
	}
	t.Logf("100 independent attempts: 1 committed claim, 99 bundle conflicts")
	claimKey, volunteer := uuid(winner+1000), uuid(winner+100)
	var mission domain.Mission
	if err := json.Unmarshal([]byte(results[winner].Body), &mission); err != nil {
		t.Fatal(err)
	}
	if mission.VolunteerID != volunteer || mission.Status != domain.Reserved || mission.InitialQty != 40 ||
		mission.PlanVersion != 1 || mission.AcknowledgedVersion != 1 || len(mission.Stops) != 1 || mission.Stops[0].RemainingQty != 40 {
		t.Fatalf("unexpected claim: %s", results[winner].Body)
	}

	checkState := func(available, reserved int64, expectedVersion int64) {
		t.Helper()
		var batch domain.Batch
		if err := store.Get(ctx, repository.Key{Table: repository.Batches, PK: scope + "#" + seed.PointID, SK: seed.BatchID}, &batch); err != nil {
			t.Fatal(err)
		}
		if batch.Available != available || batch.Reserved != reserved || batch.Version != expectedVersion ||
			batch.DonatedQty != batch.Available+batch.Reserved+batch.InTransit+batch.Delivered || batch.DonatedQty != 50 {
			t.Fatalf("bad batch counters: %+v", batch)
		}
		var demand domain.Demand
		if err := store.Get(ctx, repository.Key{Table: repository.Demands, PK: scope, SK: seed.PrimaryShelterID + "#" + domain.Blanket}, &demand); err != nil {
			t.Fatal(err)
		}
		if demand.Committed != reserved || demand.OutstandingNeed != 40 || demand.Version != expectedVersion {
			t.Fatalf("bad demand counters: %+v", demand)
		}
		var bundle domain.Bundle
		if err := store.Get(ctx, repository.Key{Table: repository.Bundles, PK: scope + "#" + seed.PointID, SK: seed.PrimaryBundleID}, &bundle); err != nil {
			t.Fatal(err)
		}
		wantedStatus, wantedMission := domain.Available, ""
		if reserved != 0 {
			wantedStatus, wantedMission = domain.Reserved, mission.MissionID
		}
		if bundle.Status != wantedStatus || bundle.MissionID != wantedMission || bundle.Quantity != 40 {
			t.Fatalf("bad bundle state: %+v", bundle)
		}
		var commitment domain.Commitment
		err := store.Get(ctx, repository.Key{Table: repository.Commitments, PK: scope + "#" + seed.PrimaryShelterID + "#" + domain.Blanket, SK: mission.MissionID}, &commitment)
		if reserved == 0 && err != repository.ErrNotFound || reserved > 0 && (err != nil || commitment.RemainingQty != reserved) {
			t.Fatalf("bad commitment: %+v (%v)", commitment, err)
		}
	}

	checkState(10, 40, 2)
	replay := invoke(ctx, api, claim, volunteer, "access", claimKey, "", body)
	if replay.StatusCode != 201 || replay.Body != results[winner].Body {
		t.Fatalf("claim replay changed: %d %s", replay.StatusCode, replay.Body)
	}
	otherBody := fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q}`, seed.PointID, seed.SmallBundleID, seed.PrimaryShelterID)
	expectCode(t, invoke(ctx, api, claim, volunteer, "access", claimKey, "", otherBody), 409, "KEY_REUSED")
	expectCode(t, invoke(ctx, api, claim, subjects.Volunteer, "access", uuid(600), "", otherBody), 409, "DEMAND_CHANGED")
	checkState(10, 40, 2)

	const versionOne = `{"expectedVersion":1}`
	unauthorized := invoke(ctx, api, cancelRoute, subjects.Volunteer, "access", uuid(602), mission.MissionID, versionOne)
	if unauthorized.StatusCode != 403 && unauthorized.StatusCode != 404 {
		t.Fatalf("another volunteer could cancel: %d %s", unauthorized.StatusCode, unauthorized.Body)
	}
	expectCode(t, invoke(ctx, api, cancelRoute, volunteer, "access", uuid(603), mission.MissionID, `{"expectedVersion":2}`), 409, "STALE_VERSION")
	checkState(10, 40, 2)

	cancelled := invoke(ctx, api, cancelRoute, volunteer, "access", uuid(604), mission.MissionID, versionOne)
	if cancelled.StatusCode != 200 {
		t.Fatalf("cancel: %d %s", cancelled.StatusCode, cancelled.Body)
	}
	var terminal domain.Mission
	if err := json.Unmarshal([]byte(cancelled.Body), &terminal); err != nil || terminal.Status != domain.Cancelled || terminal.Version != 2 {
		t.Fatalf("unexpected cancellation: %s (%v)", cancelled.Body, err)
	}
	replayedCancel := invoke(ctx, api, cancelRoute, volunteer, "access", uuid(604), mission.MissionID, versionOne)
	if replayedCancel.StatusCode != 200 || replayedCancel.Body != cancelled.Body {
		t.Fatalf("cancel replay changed: %d %s", replayedCancel.StatusCode, replayedCancel.Body)
	}
	checkState(50, 0, 3)
	audit, err := client.Query(ctx, &dynamodb.QueryInput{
		TableName: aws.String(tables[repository.InventoryEvents]), ConsistentRead: aws.Bool(true),
		KeyConditionExpression:    aws.String("pk = :scope"),
		ExpressionAttributeValues: map[string]types.AttributeValue{":scope": &types.AttributeValueMemberS{Value: scope}},
	})
	if err != nil || audit.Count != 3 {
		t.Fatalf("expected seed, claim and cancel events, result=%v error=%v", audit, err)
	}
	// Each bundle fits when read alone. Together they exceed the 40-item need.
	var capacityRace [2]events.APIGatewayV2HTTPResponse
	claimBodies := []string{
		fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q}`, seed.PointID, seed.PrimaryBundleID, seed.PrimaryShelterID),
		otherBody,
	}
	start = make(chan struct{})
	for i := range capacityRace {
		racers.Add(1)
		go func(i int) {
			defer racers.Done()
			<-start
			capacityRace[i] = invoke(ctx, api, claim, uuid(100+i), "access", uuid(610+i), "", claimBodies[i])
		}(i)
	}
	close(start)
	racers.Wait()
	var secondMission domain.Mission
	accepted := 0
	for _, resp := range capacityRace {
		if resp.StatusCode != 201 {
			expectCode(t, resp, 409, "DEMAND_CHANGED")
			continue
		}
		accepted++
		if err := json.Unmarshal([]byte(resp.Body), &secondMission); err != nil {
			t.Fatal(err)
		}
	}
	if accepted != 1 {
		t.Fatalf("distinct bundles exceeded demand or never reserved: %+v", capacityRace)
	}
	var demand domain.Demand
	if err := store.Get(ctx, repository.Key{Table: repository.Demands, PK: scope, SK: seed.PrimaryShelterID + "#" + domain.Blanket}, &demand); err != nil ||
		demand.Committed != secondMission.InitialQty || demand.Committed > demand.OutstandingNeed {
		t.Fatalf("concurrent claims corrupted demand: %+v (%v)", demand, err)
	}
	secondScope := api
	secondScope.Membership.Scope = "south-delhi#different-workspace"
	outside := invoke(ctx, secondScope, cancelRoute, secondMission.VolunteerID, "access", uuid(612), secondMission.MissionID, versionOne)
	expectCode(t, outside, 403, "ACCESS_NOT_APPROVED")

}

func uuid(number int) string { return fmt.Sprintf("00000000-0000-4000-8000-%012x", number) }

func invoke(ctx context.Context, api transport.API, route, sub, tokenUse, key, missionID, body string) events.APIGatewayV2HTTPResponse {
	return invokeWithQuery(ctx, api, route, sub, tokenUse, key, missionID, body, nil)
}

func invokeWithQuery(ctx context.Context, api transport.API, route, sub, tokenUse, key, id, body string, query map[string]string) events.APIGatewayV2HTTPResponse {
	result, _ := api.Handle(ctx, events.APIGatewayV2HTTPRequest{
		RouteKey: route, Body: body, PathParameters: map[string]string{"id": id}, QueryStringParameters: query,
		Headers: map[string]string{"Idempotency-Key": key},
		RequestContext: events.APIGatewayV2HTTPRequestContext{
			RequestID: key,
			Authorizer: &events.APIGatewayV2HTTPRequestContextAuthorizerDescription{
				JWT: &events.APIGatewayV2HTTPRequestContextAuthorizerJWTDescription{Claims: map[string]string{"sub": sub, "token_use": tokenUse}},
			},
		},
	})
	return result
}

func expectCode(t *testing.T, response events.APIGatewayV2HTTPResponse, status int, code string) {
	t.Helper()
	var problem domain.Problem
	if err := json.Unmarshal([]byte(response.Body), &problem); err != nil || response.StatusCode != status || problem.Code != code {
		t.Fatalf("want %d %s, got %d %s", status, code, response.StatusCode, response.Body)
	}
}

func localDynamo(t *testing.T) (context.Context, *dynamodb.Client) {
	t.Helper()
	portText := os.Getenv("WARMROUTE_DYNAMODB_LOCAL_PORT")
	if portText == "" {
		t.Skip("set WARMROUTE_DYNAMODB_LOCAL_PORT to run against DynamoDB Local")
	}
	port, err := strconv.Atoi(portText)
	if err != nil || port < 1 || port > 65535 {
		t.Fatal("invalid DynamoDB Local port")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	t.Cleanup(cancel)
	client := dynamodb.New(dynamodb.Options{
		Region: "us-east-1", BaseEndpoint: aws.String(fmt.Sprintf("http://127.0.0.1:%d", port)),
		Credentials: credentials.NewStaticCredentialsProvider("warmroute", "local", ""),
	})
	return ctx, client
}

func createTables(t *testing.T, ctx context.Context, client *dynamodb.Client) map[repository.Table]string {
	t.Helper()
	prefix := fmt.Sprintf("warmroute-test-%d-", time.Now().UnixNano())
	tables := make(map[repository.Table]string, len(repository.Tables))
	for _, table := range repository.Tables {
		name := prefix + string(table)
		input := &dynamodb.CreateTableInput{
			TableName: &name, BillingMode: types.BillingModePayPerRequest,
			AttributeDefinitions: []types.AttributeDefinition{
				{AttributeName: aws.String("pk"), AttributeType: types.ScalarAttributeTypeS},
				{AttributeName: aws.String("sk"), AttributeType: types.ScalarAttributeTypeS},
			},
			KeySchema: []types.KeySchemaElement{
				{AttributeName: aws.String("pk"), KeyType: types.KeyTypeHash},
				{AttributeName: aws.String("sk"), KeyType: types.KeyTypeRange},
			},
		}
		if table == repository.Missions {
			for _, suffix := range []string{"Status", "Volunteer"} {
				pk, sk := "by"+suffix+"Pk", "by"+suffix+"Sk"
				input.AttributeDefinitions = append(input.AttributeDefinitions, types.AttributeDefinition{AttributeName: &pk, AttributeType: types.ScalarAttributeTypeS}, types.AttributeDefinition{AttributeName: &sk, AttributeType: types.ScalarAttributeTypeS})
				input.GlobalSecondaryIndexes = append(input.GlobalSecondaryIndexes, types.GlobalSecondaryIndex{
					IndexName: aws.String("By" + suffix), KeySchema: []types.KeySchemaElement{{AttributeName: &pk, KeyType: types.KeyTypeHash}, {AttributeName: &sk, KeyType: types.KeyTypeRange}},
					Projection: &types.Projection{ProjectionType: types.ProjectionTypeAll},
				})
			}
		}
		if table == repository.Demands {
			input.StreamSpecification = &types.StreamSpecification{StreamEnabled: aws.Bool(true), StreamViewType: types.StreamViewTypeNewAndOldImages}
		}
		_, err := client.CreateTable(ctx, input)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() {
			cleanup, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			if _, err := client.DeleteTable(cleanup, &dynamodb.DeleteTableInput{TableName: &name}); err != nil {
				t.Errorf("clean up %s: %v", name, err)
			}
		})
		tables[table] = name
	}
	return tables
}

func TestReservationExpiryAndPickupRace(t *testing.T) {
	ctx, client := localDynamo(t)
	tables := createTables(t, ctx, client)
	store := repository.NewDynamo(client, tables)
	const scope = "south-delhi#expiry"
	subjects := seed.Subjects{
		Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4),
	}
	if err := seed.Pilot(ctx, store, scope, subjects); err != nil {
		t.Fatal(err)
	}
	res := service.Reservations{Store: store, TTL: 5 * time.Minute}
	api := transport.API{
		Membership:   auth.Membership{Store: store, Scope: scope},
		Reservations: res,
		Custody:      custody.Service{Store: store},
	}

	claim40 := invoke(ctx, api, "POST /v1/missions/claim", subjects.Volunteer, "access", uuid(10), "",
		fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q,"expectedBundleVersion":1}`, seed.PointID, seed.PrimaryBundleID, seed.PrimaryShelterID))
	if claim40.StatusCode != 201 {
		t.Fatalf("claim40 failed: %d %s", claim40.StatusCode, claim40.Body)
	}
	var m40 domain.Mission
	if err := json.Unmarshal([]byte(claim40.Body), &m40); err != nil || m40.ExpiresAt == "" {
		t.Fatalf("expected expiresAt on claim40: %s err=%v", claim40.Body, err)
	}

	claim10 := invoke(ctx, api, "POST /v1/missions/claim", subjects.SecondVolunteer, "access", uuid(11), "",
		fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q,"expectedBundleVersion":1}`, seed.PointID, seed.SmallBundleID, seed.AlternativeShelterID))
	if claim10.StatusCode != 201 {
		t.Fatalf("claim10 failed: %d %s", claim10.StatusCode, claim10.Body)
	}
	var m10 domain.Mission
	if err := json.Unmarshal([]byte(claim10.Body), &m10); err != nil {
		t.Fatal(err)
	}

	// Race pickup of m40 against expiry sweep of the scope.
	start := make(chan struct{})
	var wg sync.WaitGroup
	var pickupResp events.APIGatewayV2HTTPResponse
	var expiredCount int
	var expireErr error
	wg.Add(2)
	go func() {
		defer wg.Done()
		<-start
		pickupResp = invoke(ctx, api, "POST /v1/missions/{id}/pickup", subjects.Volunteer, "access", uuid(12), m40.MissionID, `{"expectedVersion":1}`)
	}()
	go func() {
		defer wg.Done()
		<-start
		expiredCount, expireErr = res.ExpireScope(ctx, scope, store, time.Now().UTC().Add(10*time.Minute), "corr-race")
	}()
	close(start)
	wg.Wait()
	if expireErr != nil {
		t.Fatalf("expire error: %v", expireErr)
	}

	var batch domain.Batch
	if err := store.Get(ctx, repository.Key{Table: repository.Batches, PK: scope + "#" + seed.PointID, SK: seed.BatchID}, &batch); err != nil {
		t.Fatal(err)
	}
	if pickupResp.StatusCode == 200 {
		// Pickup won m40 (40 inTransit), expiry released m10 (10 available).
		if expiredCount != 1 || batch.Available != 10 || batch.Reserved != 0 || batch.InTransit != 40 {
			t.Fatalf("pickup-won mismatch: expired=%d batch=%+v", expiredCount, batch)
		}
	} else {
		// Expiry won both m40 and m10 (50 available).
		if pickupResp.StatusCode != 409 || expiredCount != 2 || batch.Available != 50 || batch.Reserved != 0 || batch.InTransit != 0 {
			t.Fatalf("expiry-won mismatch: pickup=%d %s expired=%d batch=%+v", pickupResp.StatusCode, pickupResp.Body, expiredCount, batch)
		}
	}
}
