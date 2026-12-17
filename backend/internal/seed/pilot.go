// Package seed creates a simulated South Delhi workspace from approved identities.
package seed

import (
	"context"
	"fmt"
	"time"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

const (
	PointID              = "green-park"
	BatchID              = "pilot-blankets"
	PrimaryBundleID      = "blankets-40"
	SmallBundleID        = "blankets-10"
	PrimaryShelterID     = "aiims-demo"
	AlternativeShelterID = "safdarjung-demo"
)

type Subjects struct {
	Coordinator     string
	Volunteer       string
	SecondVolunteer string
	ShelterManager  string
}

func Pilot(ctx context.Context, store repository.Store, scope string, subjects Subjects) error {
	return PilotWithWrites(ctx, store, scope, subjects, nil)
}

// PilotWithWrites builds the pilot seed and atomically records caller-owned run metadata.
func PilotWithWrites(ctx context.Context, store repository.Store, scope string, subjects Subjects, extra []repository.Write) error {
	if !auth.ValidScope(scope) {
		return fmt.Errorf("scope must use orgId#workspaceId")
	}
	version := domain.SortTime(time.Now())
	initial := domain.Versioned{Version: 1, CreatedAt: version, UpdatedAt: version}
	var writes []repository.Write
	create := func(table repository.Table, pk, sk string, value any) {
		writes = append(writes, repository.Write{
			Key: repository.Key{Table: table, PK: pk, SK: sk}, Action: repository.Create, Value: value,
		})
	}
	users := []domain.User{
		{CognitoSub: subjects.Coordinator, Name: "Demo Coordinator", Role: domain.Coordinator, LabEnabled: true},
		{CognitoSub: subjects.Volunteer, Name: "Demo Volunteer A", Role: domain.Volunteer},
		{CognitoSub: subjects.SecondVolunteer, Name: "Demo Volunteer B", Role: domain.Volunteer},
		{CognitoSub: subjects.ShelterManager, Name: "Demo Shelter Manager", Role: domain.ShelterManager,
			AssignedShelterIDs: []string{PrimaryShelterID}},
	}
	seen := make(map[string]bool, len(users))
	for _, user := range users {
		if !auth.ValidSubject(user.CognitoSub) || seen[user.CognitoSub] {
			return fmt.Errorf("provide four distinct Cognito subjects")
		}
		seen[user.CognitoSub] = true
		user.UserID, user.Active, user.Versioned = user.CognitoSub, true, initial
		create(repository.Users, scope, user.UserID, user)
	}
	coord := func(lat, lng float64) (*float64, *float64) { return &lat, &lng }
	gpLat, gpLng := coord(28.5597, 77.2069)
	aiLat, aiLng := coord(28.5672, 77.2100)
	sjLat, sjLng := coord(28.5680, 77.2066)
	create(repository.CollectionPoints, scope, PointID, domain.Point{
		Versioned: initial, PointID: PointID, Name: "Green Park Collection Point · Demo",
		Address: "Green Park, New Delhi", Lat: gpLat, Lng: gpLng, Open: true,
	})
	shelters := []struct {
		directory domain.Shelter
		need      int64
		urgency   string
	}{
		{domain.Shelter{Versioned: initial, ShelterID: PrimaryShelterID, Name: "AIIMS Night Shelter · Demo", Address: "Near AIIMS, New Delhi", Lat: aiLat, Lng: aiLng, Open: true}, 40, "HIGH"},
		{domain.Shelter{Versioned: initial, ShelterID: AlternativeShelterID, Name: "Safdarjung Night Shelter · Demo", Address: "Near Safdarjung Hospital, New Delhi", Lat: sjLat, Lng: sjLng, Open: true}, 30, "MEDIUM"},
	}
	for _, shelter := range shelters {
		id := shelter.directory.ShelterID
		create(repository.Shelters, scope, id, shelter.directory)
		create(repository.Demands, scope, id+"#"+domain.Blanket, domain.Demand{
			Versioned: initial, ShelterID: id, ItemType: domain.Blanket,
			OutstandingNeed: shelter.need, Urgency: shelter.urgency,
			NeedRevision: 1, ReconcileStatus: domain.Ready,
		})
		create(repository.Demands, scope, id+"#"+domain.Jacket, domain.Demand{
			Versioned: initial, ShelterID: id, ItemType: domain.Jacket, Urgency: "LOW",
			NeedRevision: 1, ReconcileStatus: domain.Ready,
		})
	}
	pointKey := scope + "#" + PointID
	batch := domain.Batch{
		Versioned: initial, BatchID: BatchID, PointID: PointID, ItemType: domain.Blanket, DonatedQty: 50, Available: 50,
	}
	create(repository.Batches, pointKey, BatchID, batch)
	bundles := []domain.Bundle{
		{BundleID: PrimaryBundleID, Quantity: 40},
		{BundleID: SmallBundleID, Quantity: 10},
	}
	for _, bundle := range bundles {
		bundle.Versioned, bundle.PointID, bundle.BatchID = initial, PointID, BatchID
		bundle.ItemType, bundle.Status = domain.Blanket, domain.Available
		bundle.ByStatusPK = pointKey + "#" + domain.Available
		bundle.ByStatusSK = domain.Blanket + "#" + bundle.BundleID
		create(repository.Bundles, pointKey, bundle.BundleID, bundle)
	}
	const eventID = "seed-donation"
	create(repository.InventoryEvents, scope, version+"#"+eventID, domain.InventoryEvent{
		EventID: eventID, Actor: subjects.Coordinator, Action: "DONATION_CREATED", ItemType: domain.Blanket,
		Quantity: batch.DonatedQty, After: batch, BatchID: BatchID, CorrelationID: eventID, CreatedAt: version,
	})
	return store.Transact(ctx, append(writes, extra...))
}
