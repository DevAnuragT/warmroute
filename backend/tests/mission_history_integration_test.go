package tests

import (
	"encoding/json"
	"errors"
	"fmt"
	"testing"
	"time"

	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/catalog"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/reconcile"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
	"warmroute/backend/internal/service"
)

func TestTwoShelterHistory(t *testing.T) {
	ctx, client := localDynamo(t)
	store := repository.NewDynamo(client, createTables(t, ctx, client))
	const scope = "org#split"
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	subjects := seed.Subjects{Coordinator: uuid(1), Volunteer: uuid(2), SecondVolunteer: uuid(3), ShelterManager: uuid(4)}
	must(seed.Pilot(ctx, store, scope, subjects))
	member := func(sub string) domain.Actor {
		var u domain.User
		must(store.Get(ctx, repository.Key{Table: repository.Users, PK: scope, SK: sub}, &u))
		return domain.Actor{Scope: scope, User: u}
	}
	volunteer, first := member(subjects.Volunteer), member(subjects.ShelterManager)
	second := first
	second.User.CognitoSub, second.User.UserID = uuid(5), uuid(5)
	second.User.AssignedShelterIDs = []string{seed.AlternativeShelterID}
	must(store.Transact(ctx, []repository.Write{{Key: repository.Key{Table: repository.Users, PK: scope, SK: uuid(5)}, Action: repository.Create, Value: second.User}}))
	reads := browse.Reads{Store: store, Query: store}
	writes := custody.Service{Store: store}
	claim, err := (service.Reservations{Store: store}).Claim(ctx, volunteer, service.ClaimRequest{PointID: seed.PointID, BundleID: seed.PrimaryBundleID, ShelterID: seed.PrimaryShelterID}, uuid(10), "test")
	must(err)
	var mission domain.Mission
	must(json.Unmarshal([]byte(claim.Response), &mission))
	id := mission.MissionID
	checkOwner := func(want bool) {
		guard, err := repository.AdvanceMissionGuard(ctx, store, scope, volunteer.User.UserID)
		must(err)
		active, err := repository.HasActiveMission(ctx, store, store, scope, volunteer.User.UserID, guard)
		must(err)
		if active != want {
			t.Fatalf("active ownership = %v, want %v", active, want)
		}
	}
	checkOwner(true)
	_, err = writes.Pickup(ctx, volunteer, id, uuid(11), "test", []byte(`{"expectedVersion":1}`))
	must(err)
	_, err = (catalog.Writes{Store: store}).Apply(ctx, first, "PATCH /v1/shelters/{id}/demand", seed.PrimaryShelterID, uuid(12), "test", []byte(`{"itemType":"BLANKET","outstandingNeed":10,"urgency":"HIGH","notes":"split","expectedVersion":2}`))
	must(err)
	_, err = (reconcile.Engine{Store: store, Query: store}).Run(ctx, scope, seed.PrimaryShelterID, domain.Blanket, "test")
	must(err)
	ack, err := writes.Acknowledge(ctx, volunteer, id, uuid(13), "test", []byte(`{"planVersion":2}`))
	must(err)
	must(json.Unmarshal([]byte(ack.Response), &mission))
	managers := []domain.Actor{first, second}
	for i, stop := range mission.Stops {
		proposal, err := writes.HandleReceipt(ctx, volunteer, "POST /v1/missions/{id}/receipts", id, "", uuid(20+i), "test", fmt.Appendf(nil, `{"stopId":%q,"proposedQty":%d,"planVersion":2}`, stop.StopID, stop.RemainingQty))
		must(err)
		var response struct {
			Receipt domain.Receipt `json:"receipt"`
		}
		must(json.Unmarshal([]byte(proposal.Response), &response))
		for range 2 {
			_, err = writes.HandleReceipt(ctx, managers[i], "POST /v1/missions/{id}/receipts/{receiptId}/confirm", id, response.Receipt.ReceiptID, uuid(30+i), "test", fmt.Appendf(nil, `{"actualQty":%d,"planVersion":2}`, stop.RemainingQty))
			must(err)
		}
		checkOwner(i == 0)
		for j, manager := range managers {
			shelter := manager.User.AssignedShelterIDs[0]
			view, err := reads.Mission(ctx, manager, id)
			must(err)
			history, err := reads.Receipts(ctx, manager, id, nil)
			must(err)
			if len(view.Locations) != 1 || view.Locations[0].ShelterID != shelter || view.Locations[0].Name == "" || view.PlanChange != nil {
				t.Fatalf("wrong location scope %+v", view)
			}
			if j > i {
				if view.Status != domain.InTransit || len(history.Items) != 0 || len(view.ConfirmedDeliveries) != 0 {
					t.Fatalf("unexpected history %+v", view)
				}
				continue
			}
			qty := mission.Stops[j].RemainingQty
			if view.Status != domain.Completed || view.DeliveredQty != qty || len(view.Stops) != 0 || len(view.ConfirmedDeliveries) != 1 ||
				len(history.Items) != 1 || history.Items[0].ShelterID != shelter || *history.Items[0].ActualQty != qty || history.Items[0].HandoverCodeHash != "" {
				t.Fatalf("wrong receipt scope %+v %+v", view, history)
			}
			raw, err := reads.Handle(ctx, manager, "GET /v1/missions", map[string]string{"bucket": "history"})
			must(err)
			if items := raw.(browse.Page[domain.Mission]).Items; len(items) != 1 || items[0].DeliveredQty != qty {
				t.Fatalf("missing scoped history %+v", items)
			}
		}
	}
	detail, err := reads.Mission(ctx, volunteer, id)
	must(err)
	if len(detail.Locations) != 2 || detail.DeliveredQty != 40 {
		t.Fatalf("missing destinations %+v", detail)
	}
	revoked := first
	revoked.User.AssignedShelterIDs = nil
	if _, err := reads.Receipts(ctx, revoked, id, nil); !errors.Is(err, repository.ErrNotFound) {
		t.Fatalf("access after revocation: %v", err)
	}
	// A mission finalized before the projection rollout still has its receipts.
	var legacy domain.Mission
	key := repository.Key{Table: repository.Missions, PK: scope, SK: id}
	must(store.Get(ctx, key, &legacy))
	legacy.ConfirmedDeliveries = nil
	legacy.Version++
	must(store.Transact(ctx, []repository.Write{{Key: key, Action: repository.Replace, Version: legacy.Version - 1, Value: legacy}}))
	historical, err := reads.Mission(ctx, first, id)
	must(err)
	if historical.DeliveredQty != 10 || len(historical.Locations) != 1 {
		t.Fatal(historical)
	}
}

func TestIndexedMissionArchive(t *testing.T) {
	ctx, client := localDynamo(t)
	store := repository.NewDynamo(client, createTables(t, ctx, client))
	actor := domain.Actor{Scope: "org#archive", User: domain.User{Role: domain.Volunteer, UserID: "alice"}}
	reads := browse.Reads{Store: store, Query: store}
	const size = 2501
	var writes []repository.Write
	for i := range size {
		id := fmt.Sprintf("mission-%04d", i)
		m := domain.Mission{Versioned: domain.Versioned{Version: 1, UpdatedAt: domain.SortTime(time.Unix(0, 0))}, MissionID: id, VolunteerID: "bob", Status: domain.Completed}
		if i == 0 {
			m.Status = domain.Reserved
			m.VolunteerID = "alice"
		}
		if i == 1 {
			m.Status = domain.InTransit
			m.UnassignedQty = 1
		}
		if i > 1 && i%2 == 0 {
			m.Status = domain.Cancelled
		}
		m.SetIndexes(actor.Scope)
		writes = append(writes, repository.Write{Key: repository.Key{Table: repository.Missions, PK: actor.Scope, SK: id}, Action: repository.Create, Value: m})
		if len(writes) == 100 || i == size-1 {
			if err := store.Transact(ctx, writes); err != nil {
				t.Fatal(err)
			}
			writes = nil
		}
	}
	list := func(cursor string) browse.Page[domain.Mission] {
		v, err := reads.Handle(ctx, actor, "GET /v1/missions", map[string]string{"limit": "100", "cursor": cursor})
		if err != nil {
			t.Fatal(err)
		}
		return v.(browse.Page[domain.Mission])
	}
	if items := list("").Items; len(items) != 1 || items[0].VolunteerID != "alice" {
		t.Fatal(items)
	}
	actor.User.Role = domain.Coordinator
	dashboard, err := reads.Handle(ctx, actor, "GET /v1/dashboard", nil)
	if err != nil || dashboard.(browse.Dashboard).ActiveMissionCount != 2 {
		t.Fatalf("active overview: %+v %v", dashboard, err)
	}
	bucketPage := func(bucket, exceptions, cursor string) browse.Page[domain.Mission] {
		v, err := reads.Handle(ctx, actor, "GET /v1/missions", map[string]string{"bucket": bucket, "exceptions": exceptions, "cursor": cursor, "limit": "1"})
		if err != nil {
			t.Fatal(err)
		}
		return v.(browse.Page[domain.Mission])
	}
	active := bucketPage("active", "", "")
	if len(active.Items) != 1 || active.Items[0].Status != domain.InTransit || active.NextCursor == "" {
		t.Fatal(active)
	}
	if tail := bucketPage("active", "", active.NextCursor); len(tail.Items) != 1 || tail.Items[0].Status != domain.Reserved {
		t.Fatal(tail)
	}
	if exceptions := bucketPage("active", "true", ""); len(exceptions.Items) != 1 || exceptions.NextCursor != "" || exceptions.Items[0].Status != domain.InTransit {
		t.Fatal(exceptions)
	}
	history := bucketPage("history", "", "")
	if len(history.Items) != 1 || history.Items[0].Status != domain.Cancelled || history.NextCursor == "" {
		t.Fatal(history)
	}
	if older := bucketPage("history", "", history.NextCursor); len(older.Items) != 1 || older.Items[0].Status != domain.Completed {
		t.Fatal(older)
	}
	if _, err := reads.Handle(ctx, actor, "GET /v1/missions", map[string]string{"bucket": "active", "exceptions": "", "cursor": history.NextCursor}); err == nil {
		t.Fatal("cursor reused across buckets")
	}
	count := 0
	for cursor := ""; ; {
		page := list(cursor)
		for _, m := range page.Items {
			if m.MissionID != fmt.Sprintf("mission-%04d", size-count-1) {
				t.Fatalf("incorrect cursor order at %d: %s", count, m.MissionID)
			}
			count++
		}
		if page.NextCursor == "" {
			break
		}
		if page.NextCursor == cursor {
			t.Fatal("cursor did not advance")
		}
		cursor = page.NextCursor
	}
	if count != size {
		t.Fatalf("returned %d missions", count)
	}
}
