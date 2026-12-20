package tests

import (
	"encoding/json"
	"fmt"
	"testing"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/catalog"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func TestCatalogOffersAndShelterClosure(t *testing.T) {
	ctx, client := localDynamo(t)
	store := repository.NewDynamo(client, createTables(t, ctx, client))
	const scope = "south-delhi#catalog"
	people := seed.Subjects{Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4)}
	if err := seed.Pilot(ctx, store, scope, people); err != nil {
		t.Fatal(err)
	}
	api := transport.API{
		Membership: auth.Membership{Store: store, Scope: scope}, Reservations: service.Reservations{Store: store},
		Catalog: catalog.Writes{Store: store}, Browse: browse.Reads{Store: store, Query: store},
	}
	request := func(route, sub, id, body string, key int) events.APIGatewayV2HTTPResponse {
		return invoke(ctx, api, route, sub, "access", uuid(key), id, body)
	}
	const createPoint = "POST /v1/collection-points"
	const addDonation = "POST /v1/inventory/donations"
	const editDemand = "PATCH /v1/shelters/{id}/demand"
	const editShelter = "PATCH /v1/shelters/{id}"
	const editPoint = "PATCH /v1/collection-points/{id}"
	const pointBody = `{"name":"Demo pickup B","address":"South Delhi","open":true,"lat":28.56,"lng":77.22}`
	expectCode(t, request(createPoint, people.Volunteer, "", pointBody, 11), 403, "FORBIDDEN")
	point := decodeResponse[domain.Point](t, request(createPoint, people.Coordinator, "", pointBody, 12), 201)
	donation := fmt.Sprintf(`{"pointId":%q,"itemType":"BLANKET","quantity":10,"bundleSizes":[10]}`, point.PointID)
	badSplit := fmt.Sprintf(`{"pointId":%q,"itemType":"BLANKET","quantity":10,"bundleSizes":[1]}`, point.PointID)
	expectCode(t, request(addDonation, people.Coordinator, "", badSplit, 13), 400, "INVALID_REQUEST")
	donated := request(addDonation, people.Coordinator, "", donation, 14)
	records := decodeResponse[struct {
		Batch   domain.Batch    `json:"batch"`
		Bundles []domain.Bundle `json:"bundles"`
	}](t, donated, 201)
	if records.Batch.Available != 10 || len(records.Bundles) != 1 || records.Bundles[0].Quantity != 10 {
		t.Fatalf("wrong donation quantities: %s", donated.Body)
	}
	if replay := request(addDonation, people.Coordinator, "", donation, 14); replay.StatusCode != 201 || replay.Body != donated.Body {
		t.Fatalf("donation replay changed result: %d %s", replay.StatusCode, replay.Body)
	}
	other := fmt.Sprintf(`{"pointId":%q,"itemType":"BLANKET","quantity":11,"bundleSizes":[11]}`, point.PointID)
	expectCode(t, request(addDonation, people.Coordinator, "", other, 14), 409, "KEY_REUSED")

	demandBody := `{"itemType":"BLANKET","outstandingNeed":40,"urgency":"HIGH","expectedVersion":1}`
	expectCode(t, request(editDemand, people.ShelterManager, seed.AlternativeShelterID, demandBody, 15), 403, "FORBIDDEN")
	decodeResponse[domain.Demand](t, request(editDemand, people.ShelterManager, seed.PrimaryShelterID, demandBody, 16), 200)
	expectCode(t, request(editDemand, people.ShelterManager, seed.PrimaryShelterID, demandBody, 17), 409, "STALE_VERSION")
	occupancy := `{"itemType":"BLANKET","outstandingNeed":40,"urgency":"HIGH","expectedVersion":2,"expectedShelterVersion":1,"occupancy":23}`
	decodeResponse[domain.Demand](t, request(editDemand, people.ShelterManager, seed.PrimaryShelterID, occupancy, 25), 200)
	directory := decodeResponse[browse.Page[browse.ShelterView]](t, request("GET /v1/shelters", people.Coordinator, "", "", 19), 200)
	if len(directory.Items) != 2 {
		t.Fatalf("directory: %+v", directory)
	}
	for _, shelter := range directory.Items {
		if len(shelter.Demands) != 2 || shelter.Demands[0].ShelterID != shelter.ShelterID || shelter.Demands[0].ItemType != domain.Blanket || shelter.Demands[1].ItemType != domain.Jacket {
			t.Fatalf("batched demands: %+v", shelter)
		}
	}
	shelters := decodeResponse[browse.Page[browse.ShelterView]](t, request("GET /v1/shelters", people.ShelterManager, "", "", 18), 200)
	for _, shelter := range shelters.Items {
		if expected := shelter.ShelterID == seed.PrimaryShelterID; (len(shelter.Demands) > 0) != expected ||
			expected && (shelter.Occupancy == nil || *shelter.Occupancy != 23) {
			t.Fatalf("unexpected shelter demand scope: %+v", shelter)
		}
	}
	batches := decodeResponse[browse.Page[domain.Batch]](t, invokeWithQuery(ctx, api, "GET /v1/inventory", people.Coordinator, "access", uuid(18), "", "",
		map[string]string{"pointId": point.PointID}), 200)
	if len(batches.Items) != 1 || batches.Items[0].BatchID != records.Batch.BatchID {
		t.Fatalf("replay created or omitted inventory: %+v", batches)
	}

	const getOffers = "GET /v1/offers"
	// Start at the created point so later seed coordinates cannot outrank it.
	offerQuery := map[string]string{"limit": "1", "lat": "28.56", "lng": "77.22"}
	readOffers := func(query map[string]string) browse.Page[browse.Offer] {
		t.Helper()
		return decodeResponse[browse.Page[browse.Offer]](t, invokeWithQuery(ctx, api, getOffers, people.Volunteer, "access", uuid(19), "", "", query), 200)
	}
	first := readOffers(offerQuery)
	if len(first.Items) != 1 || first.Items[0].Point.PointID != point.PointID || first.Items[0].DistanceKm == nil || first.NextCursor == "" {
		t.Fatalf("expected known nearest pickup first: %+v", first)
	}
	offerQuery["cursor"] = first.NextCursor
	second := readOffers(offerQuery)
	if len(second.Items) != 1 || first.Items[0].BundleID == second.Items[0].BundleID {
		t.Fatalf("duplicate or missing next offer: %+v %+v", first, second)
	}
	offerQuery["urgency"] = "LOW"
	expectCode(t, invokeWithQuery(ctx, api, getOffers, people.Volunteer, "access", uuid(20), "", "", offerQuery), 400, "INVALID_REQUEST")

	offer := first.Items[0]
	claim := fmt.Sprintf(`{"pointId":%q,"bundleId":%q,"shelterId":%q}`, point.PointID, offer.BundleID, seed.PrimaryShelterID)
	decodeResponse[domain.Mission](t, request("POST /v1/missions/claim", people.Volunteer, "", claim, 21), 201)
	decodeResponse[domain.Shelter](t, request(editShelter, people.Coordinator, seed.PrimaryShelterID, `{"open":false,"expectedVersion":2}`, 22), 200)
	for _, item := range []string{domain.Blanket, domain.Jacket} {
		var demand domain.Demand
		err := store.Get(ctx, repository.Key{Table: repository.Demands, PK: scope, SK: seed.PrimaryShelterID + "#" + item}, &demand)
		if err != nil || demand.OutstandingNeed != 0 || demand.ReconcileStatus != domain.Pending || item == domain.Blanket && demand.Committed != 10 {
			t.Fatalf("closure dropped commitments or missed demand: %+v %v", demand, err)
		}
	}
	for _, offer := range readOffers(nil).Items {
		if offer.Shelter.ShelterID == seed.PrimaryShelterID {
			t.Fatal("closed shelter still has offers")
		}
	}
	decodeResponse[domain.Point](t, request(editPoint, people.Coordinator, point.PointID, `{"open":false,"lat":null,"lng":null,"expectedVersion":1}`, 23), 200)
	expectCode(t, request(addDonation, people.Coordinator, "", donation, 24), 409, "CLOSED_POINT")
}

func decodeResponse[T any](t *testing.T, response events.APIGatewayV2HTTPResponse, status int) T {
	t.Helper()
	var result T
	if response.StatusCode != status {
		t.Fatalf("want HTTP %d, got %d %s", status, response.StatusCode, response.Body)
	}
	if err := json.Unmarshal([]byte(response.Body), &result); err != nil {
		t.Fatalf("bad JSON %s: %v", response.Body, err)
	}
	return result
}
