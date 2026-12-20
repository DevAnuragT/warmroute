package access_test

import (
	"context"
	"encoding/json"
	"reflect"
	"sync"
	"testing"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/access"
	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/transport"
)

type memoryStore struct {
	mu   sync.Mutex
	rows map[repository.Key][]byte
}

func (s *memoryStore) Get(_ context.Context, key repository.Key, dest any) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	raw, ok := s.rows[key]
	if !ok {
		return repository.ErrNotFound
	}
	return json.Unmarshal(raw, dest)
}

func (s *memoryStore) Transact(_ context.Context, writes []repository.Write) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, write := range writes {
		raw, exists := s.rows[write.Key]
		if write.Action == repository.Create {
			if exists {
				return repository.ErrConflict
			}
			continue
		}
		var current domain.User
		if !exists || json.Unmarshal(raw, &current) != nil || current.Version != write.Version ||
			(write.GuardRole != "" && (!current.Active || current.Role != write.GuardRole ||
				current.UserID != write.Key.SK || current.CognitoSub != write.Key.SK)) {
			return repository.ErrConflict
		}
	}
	for _, write := range writes {
		if write.Action == repository.Create || write.Action == repository.Replace {
			raw, err := json.Marshal(write.Value)
			if err != nil {
				return err
			}
			s.rows[write.Key] = raw
		}
	}
	return nil
}

func (s *memoryStore) QueryPage(_ context.Context, table repository.Table, partition, _ string, _ int32, dest any) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	items := []json.RawMessage{}
	for key, raw := range s.rows {
		if key.Table == table && key.PK == partition {
			items = append(items, raw)
		}
	}
	raw, err := json.Marshal(items)
	if err != nil {
		return "", err
	}
	return "", json.Unmarshal(raw, dest)
}

func TestAccessRequests(t *testing.T) {
	const scope = "org#pilot"
	const submitRoute = "POST /v1/access-requests"
	const promoteRoute = "POST /v1/access-requests/shelter-manager"
	const listRoute = "GET /v1/access-requests"
	const decisionRoute = "POST /v1/access-requests/{sub}/decision"
	const approveKey = "00000000-0000-0000-0000-000000000001"
	const denyKey = "00000000-0000-0000-0000-000000000002"
	const otherKey = "00000000-0000-0000-0000-000000000003"
	ctx := context.Background()
	store := &memoryStore{rows: map[repository.Key][]byte{}}
	api := transport.API{Membership: auth.Membership{Store: store, Scope: scope},
		Access: access.Service{Store: store, Query: store, Scope: scope}}
	member := func(sub, role string, active bool, version int64) domain.User {
		return domain.User{Versioned: domain.Versioned{Version: version}, UserID: sub, CognitoSub: sub, Name: sub, Role: role, Active: active}
	}
	for _, user := range []domain.User{member("coordinator", domain.Coordinator, true, 1), member("volunteer", domain.Volunteer, true, 1), member("disabled", domain.Volunteer, false, 1)} {
		if err := store.Transact(ctx, []repository.Write{{Key: repository.Key{Table: repository.Users, PK: scope, SK: user.UserID}, Action: repository.Create, Value: user}}); err != nil {
			t.Fatal(err)
		}
	}
	shelter := domain.Shelter{Versioned: domain.Versioned{Version: 1}, ShelterID: "shelter_1", Name: "East Shelter", Open: true}
	if err := store.Transact(ctx, []repository.Write{{Key: repository.Key{Table: repository.Shelters, PK: scope, SK: shelter.ShelterID}, Action: repository.Create, Value: shelter}}); err != nil {
		t.Fatal(err)
	}
	call := func(route, sub, token, verified, target, key, body string) events.APIGatewayV2HTTPResponse {
		resp, err := api.Handle(ctx, events.APIGatewayV2HTTPRequest{
			RouteKey: route, Body: body, PathParameters: map[string]string{"sub": target},
			Headers: map[string]string{"Idempotency-Key": key},
			RequestContext: events.APIGatewayV2HTTPRequestContext{
				Authorizer: &events.APIGatewayV2HTTPRequestContextAuthorizerDescription{
					JWT: &events.APIGatewayV2HTTPRequestContextAuthorizerJWTDescription{
						Claims: map[string]string{"sub": sub, "token_use": token, "email_verified": verified, "name": "Verified Applicant", "email": sub + "@example.com"},
					},
				},
			},
		})
		if err != nil {
			t.Error(err)
		}
		return resp
	}
	check := func(resp events.APIGatewayV2HTTPResponse, expected int, body string) {
		t.Helper()
		if resp.StatusCode != expected || body != "" && resp.Body != body {
			t.Fatalf("expected %d %q, got %d %s", expected, body, resp.StatusCode, resp.Body)
		}
	}
	check(call(submitRoute, "applicant", "access", "true", "", "", "{}"), 401, "")
	check(call(submitRoute, "applicant", "id", "false", "", "", "{}"), 401, "")
	check(call(submitRoute, "applicant", "id", "true", "", "", `{"role":"COORDINATOR"}`), 400, "")
	// Verified volunteers gain immediate access without entering the review queue.
	check(call(submitRoute, "applicant", "id", "true", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(submitRoute, "applicant", "id", "true", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(submitRoute, "disabled", "id", "true", "", "", "{}"), 200, `{"status":"DENIED"}`)
	applicantProfile := call("GET /v1/me", "applicant", "access", "", "", "", "")
	check(applicantProfile, 200, "")
	var enrolled auth.Profile
	if err := json.Unmarshal([]byte(applicantProfile.Body), &enrolled); err != nil || enrolled.Role != domain.Volunteer ||
		enrolled.LabEnabled || !reflect.DeepEqual(enrolled.AssignedPointIDs, []string{}) || !reflect.DeepEqual(enrolled.AssignedShelterIDs, []string{}) {
		t.Fatalf("unexpected enrolled volunteer profile: %s", applicantProfile.Body)
	}
	check(call(listRoute, "volunteer", "access", "", "", "", ""), 403, "")
	check(call(listRoute, "coordinator", "id", "", "", "", ""), 401, "")
	check(call(listRoute, "coordinator", "access", "", "", "", ""), 200, `{"items":[]}`)

	// Only active volunteers may request promotion to shelter manager.
	check(call(promoteRoute, "applicant", "access", "true", "", "", "{}"), 401, "")
	check(call(promoteRoute, "stranger", "id", "true", "", "", "{}"), 403, "")
	check(call(promoteRoute, "coordinator", "id", "true", "", "", "{}"), 403, "")
	check(call(promoteRoute, "disabled", "id", "true", "", "", "{}"), 403, "")
	check(call(promoteRoute, "applicant", "id", "true", "", "", "{}"), 200, `{"status":"PENDING"}`)
	check(call(promoteRoute, "applicant", "id", "true", "", "", "{}"), 200, `{"status":"PENDING"}`)
	list := call(listRoute, "coordinator", "access", "", "", "", "")
	check(list, 200, "")
	var queue access.Queue
	if err := json.Unmarshal([]byte(list.Body), &queue); err != nil || len(queue.Items) != 1 {
		t.Fatalf("unexpected queue: %s", list.Body)
	}
	item := queue.Items[0]
	if item.Sub != "applicant" || item.Name != "Verified Applicant" || item.Email != "applicant@example.com" || item.Version != 2 || item.CreatedAt == "" {
		t.Fatalf("unexpected request: %+v", item)
	}

	// Active volunteer missions block promotion until resolved.
	missionKey := repository.Key{Table: repository.Missions, PK: scope, SK: "mission_1"}
	activeMission := domain.Mission{Versioned: domain.Versioned{Version: 1}, MissionID: "mission_1", VolunteerID: "applicant", Status: domain.Reserved}
	if err := store.Transact(ctx, []repository.Write{{Key: missionKey, Action: repository.Create, Value: activeMission}, repository.ClaimOwner(scope, activeMission)}); err != nil {
		t.Fatal(err)
	}
	approveV2 := `{"decision":"APPROVE","version":2,"shelterId":"shelter_1"}`
	denyV2 := `{"decision":"DENY","version":2}`
	check(call(decisionRoute, "volunteer", "access", "", "applicant", approveKey, approveV2), 403, "")
	check(call(decisionRoute, "coordinator", "access", "", "applicant", "", approveV2), 400, "")
	check(call(decisionRoute, "coordinator", "access", "", "applicant", approveKey, `{"decision":"APPROVE","version":2}`), 400, "")
	check(call(decisionRoute, "coordinator", "access", "", "applicant", approveKey, `{"decision":"DENY","version":2,"shelterId":"shelter_1"}`), 400, "")
	check(call(decisionRoute, "coordinator", "access", "", "applicant", otherKey, approveV2), 409, "")

	activeMission.Status = domain.Completed
	activeMission.Version = 2
	if err := store.Transact(ctx, []repository.Write{{Key: missionKey, Action: repository.Replace, Version: 1, Value: activeMission}}); err != nil {
		t.Fatal(err)
	}
	check(call(decisionRoute, "coordinator", "access", "", "applicant", approveKey, approveV2), 200, `{"status":"APPROVED"}`)
	check(call(decisionRoute, "coordinator", "access", "", "applicant", approveKey, approveV2), 200, `{"status":"APPROVED"}`)
	check(call(decisionRoute, "coordinator", "access", "", "applicant", approveKey, denyV2), 409, "")
	check(call(decisionRoute, "coordinator", "access", "", "applicant", otherKey, denyV2), 409, "")
	check(call(submitRoute, "applicant", "id", "true", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(promoteRoute, "applicant", "id", "true", "", "", "{}"), 403, "")
	profile := call("GET /v1/me", "applicant", "access", "", "", "", "")
	check(profile, 200, "")
	var user auth.Profile
	if err := json.Unmarshal([]byte(profile.Body), &user); err != nil || user.Role != domain.ShelterManager ||
		user.LabEnabled || !reflect.DeepEqual(user.AssignedPointIDs, []string{}) || !reflect.DeepEqual(user.AssignedShelterIDs, []string{"shelter_1"}) {
		t.Fatalf("unexpected promoted profile: %s", profile.Body)
	}

	// Denying a promotion request preserves volunteer access.
	check(call(submitRoute, "rejected", "id", "true", "", "", "{}"), 200, `{"status":"APPROVED"}`)
	check(call(promoteRoute, "rejected", "id", "true", "", "", "{}"), 200, `{"status":"PENDING"}`)
	check(call(decisionRoute, "coordinator", "access", "", "rejected", denyKey, denyV2), 200, `{"status":"DENIED"}`)
	check(call(promoteRoute, "rejected", "id", "true", "", "", "{}"), 200, `{"status":"DENIED"}`)
	rejectedProfile := call("GET /v1/me", "rejected", "access", "", "", "", "")
	check(rejectedProfile, 200, "")
	if err := json.Unmarshal([]byte(rejectedProfile.Body), &user); err != nil || user.Role != domain.Volunteer {
		t.Fatalf("expected denied promotion to preserve volunteer role: %s", rejectedProfile.Body)
	}
	check(call(listRoute, "coordinator", "access", "", "", "", ""), 200, `{"items":[]}`)
}
