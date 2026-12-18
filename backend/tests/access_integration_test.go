package tests

import (
	"encoding/json"
	"sync"
	"testing"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/access"
	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/transport"
)

func TestAccessRequestsDynamo(t *testing.T) {
	ctx, client := localDynamo(t)
	store := repository.NewDynamo(client, createTables(t, ctx, client))
	const scope = "org#pilot"
	coordinator, applicant := uuid(1), uuid(2)
	coordinatorKey := repository.Key{Table: repository.Users, PK: scope, SK: coordinator}
	user := domain.User{Versioned: domain.Versioned{Version: 1}, UserID: coordinator, CognitoSub: coordinator,
		Name: "Coordinator", Active: true, Role: domain.Coordinator}
	if err := store.Transact(ctx, []repository.Write{{Key: coordinatorKey, Action: repository.Create, Value: user}}); err != nil {
		t.Fatal(err)
	}
	const shelterID = "shelter_east"
	if err := store.Transact(ctx, []repository.Write{{
		Key:    repository.Key{Table: repository.Shelters, PK: scope, SK: shelterID},
		Action: repository.Create,
		Value:  domain.Shelter{Versioned: domain.Versioned{Version: 1}, ShelterID: shelterID, Name: "East Shelter", Open: true},
	}}); err != nil {
		t.Fatal(err)
	}
	api := transport.API{Membership: auth.Membership{Store: store, Scope: scope}, Access: access.Service{Store: store, Query: store, Scope: scope}}
	submit, promote, list, decide := "POST /v1/access-requests", "POST /v1/access-requests/shelter-manager", "GET /v1/access-requests", "POST /v1/access-requests/{sub}/decision"
	call := func(route, sub, use, target, requestID, body string) events.APIGatewayV2HTTPResponse {
		resp, err := api.Handle(ctx, events.APIGatewayV2HTTPRequest{
			RouteKey: route, PathParameters: map[string]string{"sub": target}, Body: body,
			Headers: map[string]string{"Idempotency-Key": requestID},
			RequestContext: events.APIGatewayV2HTTPRequestContext{
				Authorizer: &events.APIGatewayV2HTTPRequestContextAuthorizerDescription{
					JWT: &events.APIGatewayV2HTTPRequestContextAuthorizerJWTDescription{
						Claims: map[string]string{"sub": sub, "token_use": use, "name": "Applicant", "email": "applicant@example.com", "email_verified": "true"},
					},
				},
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	check := func(resp events.APIGatewayV2HTTPResponse, code int, body string) {
		t.Helper()
		if resp.StatusCode != code || body != "" && resp.Body != body {
			t.Fatalf("expected %d %s, got %d %s", code, body, resp.StatusCode, resp.Body)
		}
	}
	// Verified volunteers self-enroll directly and only shelter-manager promotions queue for approval.
	check(call(submit, applicant, "id", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(list, coordinator, "access", "", "", ""), 200, `{"items":[]}`)
	check(call("GET /v1/me", applicant, "access", "", "", ""), 200, "")
	check(call(promote, applicant, "id", "", "", "{}"), 200, `{"status":"PENDING"}`)
	q := call(list, coordinator, "access", "", "", "")
	check(q, 200, "")
	var queue access.Queue
	if err := json.Unmarshal([]byte(q.Body), &queue); err != nil || len(queue.Items) != 1 || queue.Items[0].Version != 2 || queue.Items[0].Sub != applicant {
		t.Fatalf("unexpected pending queue: %s", q.Body)
	}
	// Replays preserve the result and stale attempts cannot change it.
	key := uuid(100)
	approveBody := `{"decision":"APPROVE","version":2,"shelterId":"shelter_east"}`
	check(call(decide, coordinator, "access", applicant, key, approveBody), 200, `{"status":"APPROVED"}`)
	check(call(decide, coordinator, "access", applicant, key, approveBody), 200, `{"status":"APPROVED"}`)
	expectCode(t, call(decide, coordinator, "access", applicant, uuid(101), `{"decision":"DENY","version":2}`), 409, "STALE_VERSION")
	check(call(list, coordinator, "access", "", "", ""), 200, `{"items":[]}`)
	var member domain.User
	memberKey := repository.Key{Table: repository.Users, PK: scope, SK: applicant}
	if err := store.Get(ctx, memberKey, &member); err != nil || !member.Active || member.Role != domain.ShelterManager || member.Version != 2 ||
		len(member.AssignedShelterIDs) != 1 || member.AssignedShelterIDs[0] != shelterID {
		t.Fatalf("unexpected promoted member: %+v %v", member, err)
	}
	member.Active = false
	member.Version++
	if err := store.Transact(ctx, []repository.Write{{Key: memberKey, Action: repository.Replace, Version: 2, Value: member}}); err != nil {
		t.Fatal(err)
	}
	check(call(submit, applicant, "id", "", "", "{}"), 200, `{"status":"DENIED"}`)
	check(call("GET /v1/me", applicant, "access", "", "", ""), 403, "")

	racing := uuid(3)
	check(call(submit, racing, "id", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(promote, racing, "id", "", "", "{}"), 200, `{"status":"PENDING"}`)
	start := make(chan struct{})
	var wg sync.WaitGroup
	var responses [2]events.APIGatewayV2HTTPResponse
	for i, body := range []string{approveBody, `{"decision":"DENY","version":2}`} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			responses[i] = call(decide, coordinator, "access", racing, uuid(200+i), body)
		}()
	}
	close(start)
	wg.Wait()
	if responses[0].StatusCode == 200 {
		check(responses[1], 409, "")
		if err := store.Get(ctx, repository.Key{Table: repository.Users, PK: scope, SK: racing}, &member); err != nil || member.Role != domain.ShelterManager {
			t.Fatalf("expected promoted racing member: %+v %v", member, err)
		}
	} else {
		check(responses[0], 409, "")
		check(responses[1], 200, "")
		if err := store.Get(ctx, repository.Key{Table: repository.Users, PK: scope, SK: racing}, &member); err != nil || member.Role != domain.Volunteer {
			t.Fatalf("expected denied promotion to preserve volunteer role: %+v %v", member, err)
		}
		check(call("GET /v1/me", racing, "access", "", "", ""), 200, "")
	}
}
