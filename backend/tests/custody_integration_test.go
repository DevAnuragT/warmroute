package tests

import (
	"fmt"
	"sync"
	"testing"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func TestPickupVersusCancellation(t *testing.T) {
	ctx, client := localDynamo(t)
	store := repository.NewDynamo(client, createTables(t, ctx, client))
	const scope = "south-delhi#pickup-race"
	members := seed.Subjects{Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4)}
	if err := seed.Pilot(ctx, store, scope, members); err != nil {
		t.Fatal(err)
	}
	api := transport.API{
		Membership:   auth.Membership{Store: store, Scope: scope},
		Reservations: service.Reservations{Store: store}, Custody: custody.Service{Store: store},
	}
	claim := fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q}`, seed.PointID, seed.PrimaryBundleID, seed.PrimaryShelterID)
	mission := decodeResponse[domain.Mission](t, invoke(ctx, api, "POST /v1/missions/claim", members.Volunteer,
		"access", uuid(80), "", claim), 201)
	coordinatorKey := repository.Key{Table: repository.Users, PK: scope, SK: members.Coordinator}
	var coordinator domain.User
	if err := store.Get(ctx, coordinatorKey, &coordinator); err != nil {
		t.Fatal(err)
	}
	coordinator.Version++
	coordinator.AssignedPointIDs = []string{"another-demo-point"}
	if err := store.Transact(ctx, []repository.Write{{Key: coordinatorKey, Action: repository.Replace, Version: 1, Value: coordinator}}); err != nil {
		t.Fatal(err)
	}
	const version = `{"expectedVersion":1}`
	const cancel = "POST /v1/missions/{id}/cancel"
	const pickup = "POST /v1/missions/{id}/pickup"
	expectCode(t, invoke(ctx, api, cancel, members.Coordinator, "access", uuid(81), mission.MissionID, version), 403, "FORBIDDEN")

	var responses [2]events.APIGatewayV2HTTPResponse
	var workers sync.WaitGroup
	start := make(chan struct{})
	for i, route := range []string{pickup, cancel} {
		workers.Add(1)
		go func() {
			defer workers.Done()
			<-start
			responses[i] = invoke(ctx, api, route, members.Volunteer, "access", uuid(90+i), mission.MissionID, version)
		}()
	}
	close(start)
	workers.Wait()
	picked := responses[0].StatusCode == 200
	cancelled := responses[1].StatusCode == 200
	if picked == cancelled {
		t.Fatalf("require one transition: pickup=%+v cancellation=%+v", responses[0], responses[1])
	}
	var batch domain.Batch
	if err := store.Get(ctx, repository.Key{Table: repository.Batches, PK: scope + "#" + seed.PointID, SK: seed.BatchID}, &batch); err != nil {
		t.Fatal(err)
	}
	if !batch.Conserved() || batch.Reserved != 0 || picked && (batch.Available != 10 || batch.InTransit != 40) ||
		cancelled && (batch.Available != 50 || batch.InTransit != 0) {
		t.Fatalf("race corrupted physical stock: %+v", batch)
	}
}
