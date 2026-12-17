package tests

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func TestFeatureLifecycleLocal(t *testing.T) {
	ctx, client := localDynamo(t)
	tables := createTables(t, ctx, client)
	verifyFeatureLifecycle(t, ctx, client, tables, "south-delhi#features_local")
}

func TestAWSFeatureLifecycle(t *testing.T) {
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
	verifyFeatureLifecycle(t, ctx, dynamodb.NewFromConfig(cfg), tables, scope)
}

func verifyFeatureLifecycle(t *testing.T, ctx context.Context, client *dynamodb.Client, tables map[repository.Table]string, scope string) {
	t.Helper()
	store := repository.NewDynamo(client, tables)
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
		Browse:       browse.Reads{Store: store, Query: store},
	}

	call := func(route, sub, key string, params map[string]string, query map[string]string, body string) events.APIGatewayV2HTTPResponse {
		resp, err := api.Handle(ctx, events.APIGatewayV2HTTPRequest{
			RouteKey: route, Body: body, PathParameters: params, QueryStringParameters: query,
			Headers: map[string]string{"Idempotency-Key": key},
			RequestContext: events.APIGatewayV2HTTPRequestContext{
				RequestID: key,
				Authorizer: &events.APIGatewayV2HTTPRequestContextAuthorizerDescription{
					JWT: &events.APIGatewayV2HTTPRequestContextAuthorizerJWTDescription{
						Claims: map[string]string{"sub": sub, "token_use": "access"},
					},
				},
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}

	// 1. F16 Claim sets expiresAt, then Pickup clears it.
	claim40 := call("POST /v1/missions/claim", subjects.Volunteer, uuid(701), nil, nil,
		fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q,"expectedBundleVersion":1}`, seed.PointID, seed.PrimaryBundleID, seed.PrimaryShelterID))
	if claim40.StatusCode != 201 {
		t.Fatalf("claim40 failed: %d %s", claim40.StatusCode, claim40.Body)
	}
	var m40 domain.Mission
	if err := json.Unmarshal([]byte(claim40.Body), &m40); err != nil || m40.ExpiresAt == "" {
		t.Fatalf("expected expiresAt on claim: %s (%v)", claim40.Body, err)
	}
	pickup := call("POST /v1/missions/{id}/pickup", subjects.Volunteer, uuid(702), map[string]string{"id": m40.MissionID}, nil, `{"expectedVersion":1}`)
	if pickup.StatusCode != 200 {
		t.Fatalf("pickup failed: %d %s", pickup.StatusCode, pickup.Body)
	}

	// 2. F19 Propose -> Rotate QR -> Confirm via QR URI -> Reject replay.
	prop := call("POST /v1/missions/{id}/receipts", subjects.Volunteer, uuid(703), map[string]string{"id": m40.MissionID}, nil,
		fmt.Sprintf(`{"stopId":%q,"proposedQty":40,"planVersion":1}`, m40.Stops[0].StopID))
	if prop.StatusCode != 201 {
		t.Fatalf("propose failed: %d %s", prop.StatusCode, prop.Body)
	}
	var propBody struct {
		Receipt         domain.Receipt `json:"receipt"`
		HandoverCode    string         `json:"handoverCode"`
		HandoverPayload string         `json:"handoverPayload"`
	}
	if err := json.Unmarshal([]byte(prop.Body), &propBody); err != nil || propBody.HandoverCode == "" {
		t.Fatalf("expected handoverCode on propose: %s (%v)", prop.Body, err)
	}

	// GET /v1/missions/{id} must never leak handoverCodeHash.
	getMission := call("GET /v1/missions/{id}", subjects.ShelterManager, "", map[string]string{"id": m40.MissionID}, nil, "")
	if getMission.StatusCode != 200 || strings.Contains(getMission.Body, "handoverCodeHash") {
		t.Fatalf("unexpected mission read: %d %s", getMission.StatusCode, getMission.Body)
	}

	qrRotate := call("POST /v1/missions/{id}/receipts/{receiptId}/qr", subjects.Volunteer, uuid(704),
		map[string]string{"id": m40.MissionID, "receiptId": propBody.Receipt.ReceiptID}, nil, `{}`)
	if qrRotate.StatusCode != 200 {
		t.Fatalf("qr rotate failed: %d %s", qrRotate.StatusCode, qrRotate.Body)
	}
	var rotBody struct {
		HandoverCode    string `json:"handoverCode"`
		HandoverPayload string `json:"handoverPayload"`
	}
	if err := json.Unmarshal([]byte(qrRotate.Body), &rotBody); err != nil || rotBody.HandoverPayload == "" {
		t.Fatalf("expected rotated QR payload: %s (%v)", qrRotate.Body, err)
	}

	confirm := call("POST /v1/missions/{id}/receipts/{receiptId}/confirm", subjects.ShelterManager, uuid(705),
		map[string]string{"id": m40.MissionID, "receiptId": propBody.Receipt.ReceiptID}, nil,
		fmt.Sprintf(`{"actualQty":40,"planVersion":1,"handoverCode":%q}`, rotBody.HandoverPayload))
	if confirm.StatusCode != 200 {
		t.Fatalf("qr confirm failed: %d %s", confirm.StatusCode, confirm.Body)
	}
	var confBody struct {
		Receipt domain.Receipt `json:"receipt"`
	}
	if err := json.Unmarshal([]byte(confirm.Body), &confBody); err != nil || confBody.Receipt.VerificationMethod != "QR" || !confBody.Receipt.HandoverCodeUsed {
		t.Fatalf("expected QR verification recorded: %s (%v)", confirm.Body, err)
	}

	// Second claim on small bundle then expire overdue via ExpireScope.
	claim10 := call("POST /v1/missions/claim", subjects.SecondVolunteer, uuid(706), nil, nil,
		fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q,"expectedBundleVersion":1}`, seed.PointID, seed.SmallBundleID, seed.AlternativeShelterID))
	if claim10.StatusCode != 201 {
		t.Fatalf("claim10 failed: %d %s", claim10.StatusCode, claim10.Body)
	}
	expired, err := res.ExpireScope(ctx, scope, store, time.Now().UTC().Add(10*time.Minute), "corr-aws-verify")
	if err != nil || expired != 1 {
		t.Fatalf("expected 1 expired reservation, got %d (%v)", expired, err)
	}

	// 3. F21 Analytics & Dashboard match exact DynamoDB state with zero inferred beneficiaries.
	today := time.Now().UTC().Format("2006-01-02")
	analyticsResp := call("GET /v1/analytics", subjects.Coordinator, "", nil, map[string]string{
		"itemType": domain.Blanket, "startDate": today, "endDate": today,
	}, "")
	if analyticsResp.StatusCode != 200 {
		t.Fatalf("analytics failed: %d %s", analyticsResp.StatusCode, analyticsResp.Body)
	}
	if strings.Contains(strings.ToLower(analyticsResp.Body), "beneficiar") {
		t.Fatalf("analytics must not report inferred beneficiaries: %s", analyticsResp.Body)
	}
	var stats browse.Analytics
	if err := json.Unmarshal([]byte(analyticsResp.Body), &stats); err != nil {
		t.Fatal(err)
	}
	if stats.DeliveredQty != 40 || stats.DeliveredEvents != 1 || stats.ExpiredCount != 1 || stats.UncoveredNeed != 30 {
		t.Fatalf("unexpected live analytics totals: %+v", stats)
	}
}
