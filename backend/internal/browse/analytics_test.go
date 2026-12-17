package browse

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type fakeAnalyticsRepo struct {
	shelters []domain.Shelter
	demands  []domain.Demand
	missions map[string]domain.Mission
	events   []Event // stored chronologically oldest-first; QueryLatest returns newest-first
}

func (f fakeAnalyticsRepo) Get(_ context.Context, key repository.Key, dest any) error {
	if key.Table == repository.Missions {
		m, ok := f.missions[key.SK]
		if !ok {
			return repository.ErrNotFound
		}
		raw, _ := json.Marshal(m)
		return json.Unmarshal(raw, dest)
	}
	return repository.ErrNotFound
}

func (f fakeAnalyticsRepo) Transact(context.Context, []repository.Write) error { return nil }

func (f fakeAnalyticsRepo) QueryPage(_ context.Context, table repository.Table, _ string, continuation string, _ int32, dest any) (string, error) {
	if continuation != "" {
		return "", nil
	}
	switch table {
	case repository.Shelters:
		raw, _ := json.Marshal(f.shelters)
		return "", json.Unmarshal(raw, dest)
	case repository.Demands:
		raw, _ := json.Marshal(f.demands)
		return "", json.Unmarshal(raw, dest)
	}
	return "", nil
}

func (f fakeAnalyticsRepo) QueryLatest(_ context.Context, table repository.Table, _ string, continuation string, _ int32, dest any) (string, error) {
	if table != repository.InventoryEvents {
		return "", nil
	}
	ordered := slices.Clone(f.events)
	slices.Reverse(ordered) // newest first
	start := 0
	if continuation != "" {
		for i, ev := range ordered {
			if ev.CreatedAt+"#"+ev.EventID < continuation {
				start = i
				break
			}
		}
	}
	if start >= len(ordered) {
		raw, _ := json.Marshal([]Event{})
		return "", json.Unmarshal(raw, dest)
	}
	end := min(len(ordered), start+2)
	page := ordered[start:end]
	raw, _ := json.Marshal(page)
	if err := json.Unmarshal(raw, dest); err != nil {
		return "", err
	}
	if end >= len(ordered) {
		return "", nil
	}
	last := page[len(page)-1]
	return last.CreatedAt + "#" + last.EventID, nil
}

func TestAnalyticsValidation(t *testing.T) {
	repo := fakeAnalyticsRepo{}
	reads := Reads{Store: repo, Query: repo}
	actor := domain.Actor{Scope: "south-delhi#demo", User: domain.User{UserID: "coord", Role: domain.Coordinator}}

	for _, query := range []map[string]string{
		{"itemType": "BOOTS"},
		{"startDate": "2026/12/01"},
		{"endDate": "bad-date"},
		{"startDate": "2026-12-18", "endDate": "2026-12-17"},
	} {
		if _, err := reads.Handle(context.Background(), actor, "GET /v1/analytics", query); err == nil {
			t.Fatalf("expected validation error for query %v", query)
		}
	}
}

func TestAnalyticsAggregatesAndScoping(t *testing.T) {
	repo := fakeAnalyticsRepo{
		shelters: []domain.Shelter{
			{ShelterID: "sh_1", Name: "North Hall", Open: true},
			{ShelterID: "sh_2", Name: "South Hall", Open: true},
		},
		demands: []domain.Demand{
			{ShelterID: "sh_1", ItemType: domain.Blanket, OutstandingNeed: 50, Committed: 20},
			{ShelterID: "sh_2", ItemType: domain.Jacket, OutstandingNeed: 30, Committed: 10},
		},
		missions: map[string]domain.Mission{
			"m1": {MissionID: "m1", VolunteerID: "vol_1", PointID: "pt_1", Stops: []domain.Stop{{ShelterID: "sh_1"}}},
			"m2": {MissionID: "m2", VolunteerID: "vol_2", PointID: "pt_1", Stops: []domain.Stop{{ShelterID: "sh_2"}}},
		},
		events: []Event{
			{EventID: "e1", Action: "CLAIM", ItemType: domain.Blanket, Quantity: 20, MissionID: "m1", PointID: "pt_1", ShelterID: "sh_1", CreatedAt: "2026-12-15T10:00:00.000000000Z"},
			{EventID: "e2", Action: "EXPIRE_RESERVATION", ItemType: domain.Jacket, Quantity: 10, MissionID: "m2", PointID: "pt_1", ShelterID: "sh_2", CreatedAt: "2026-12-15T11:00:00.000000000Z"},
			{EventID: "e3", Action: "RECEIPT_CONFIRMED", ItemType: domain.Blanket, Quantity: 15, MissionID: "m1", PointID: "pt_1", ShelterID: "sh_1", CreatedAt: "2026-12-16T09:00:00.000000000Z"},
			{EventID: "e4", Action: "RECEIPT_RESOLVED", ItemType: domain.Blanket, Quantity: 0, MissionID: "m1", PointID: "pt_1", ShelterID: "sh_1", CreatedAt: "2026-12-16T10:00:00.000000000Z"},
			{EventID: "e5", Action: "RECEIPT_RESOLVED", ItemType: domain.Jacket, Quantity: 12, MissionID: "m2", PointID: "pt_1", ShelterID: "sh_2", CreatedAt: "2026-12-17T08:00:00.000000000Z"},
			{EventID: "e6", Action: "CARGO_RETURNED", ItemType: domain.Blanket, Quantity: 5, MissionID: "m1", PointID: "pt_1", ShelterID: "sh_1", CreatedAt: "2026-12-17T09:00:00.000000000Z"},
			{EventID: "e7", Action: "CANCEL", ItemType: domain.Jacket, Quantity: 10, MissionID: "m2", PointID: "pt_1", ShelterID: "sh_2", CreatedAt: "2026-12-17T10:00:00.000000000Z"},
			{EventID: "e8", Action: "EXCEPTION_RECORDED", ItemType: domain.Blanket, Quantity: 0, MissionID: "m1", PointID: "pt_1", ShelterID: "sh_1", CreatedAt: "2026-12-17T11:00:00.000000000Z"},
		},
	}
	reads := Reads{Store: repo, Query: repo}
	coord := domain.Actor{Scope: "south-delhi#demo", User: domain.User{UserID: "coord", Role: domain.Coordinator}}

	raw, err := reads.Handle(context.Background(), coord, "GET /v1/analytics", map[string]string{})
	if err != nil {
		t.Fatalf("coordinator analytics failed: %v", err)
	}
	all := raw.(Analytics)
	if all.DeliveredQty != 27 || all.DeliveredEvents != 2 || all.ReturnedQty != 5 || all.ClaimedQty != 20 ||
		all.CancelledCount != 1 || all.ExpiredCount != 1 || all.ExceptionCount != 1 ||
		all.OutstandingNeed != 80 || all.CommittedNeed != 30 || all.UncoveredNeed != 50 {
		t.Fatalf("unexpected totals: %+v", all)
	}
	if len(all.ByItem) != 2 || len(all.ByDate) != 3 || all.ByDate[0].Date != "2026-12-17" {
		t.Fatalf("unexpected breakdowns: items=%+v dates=%+v", all.ByItem, all.ByDate)
	}
	// Never emit inferred beneficiary metrics.
	payload, _ := json.Marshal(all)
	if strings.Contains(strings.ToLower(string(payload)), "beneficiar") {
		t.Fatalf("analytics payload must not include inferred beneficiaries: %s", payload)
	}

	// Filter by date window and itemType.
	rawFiltered, err := reads.Handle(context.Background(), coord, "GET /v1/analytics", map[string]string{
		"itemType": domain.Blanket, "startDate": "2026-12-16", "endDate": "2026-12-17",
	})
	if err != nil {
		t.Fatalf("filtered analytics failed: %v", err)
	}
	filtered := rawFiltered.(Analytics)
	if filtered.DeliveredQty != 15 || filtered.DeliveredEvents != 1 || filtered.ReturnedQty != 5 ||
		filtered.ClaimedQty != 0 || filtered.UncoveredNeed != 30 || len(filtered.ByItem) != 1 {
		t.Fatalf("unexpected filtered analytics: %+v", filtered)
	}

	// Shelter manager only sees assigned shelter (sh_1).
	manager := domain.Actor{Scope: "south-delhi#demo", User: domain.User{
		UserID: "mgr1", Role: domain.ShelterManager, AssignedShelterIDs: []string{"sh_1"},
	}}
	rawMgr, err := reads.Handle(context.Background(), manager, "GET /v1/analytics", map[string]string{})
	if err != nil {
		t.Fatalf("manager analytics failed: %v", err)
	}
	mgr := rawMgr.(Analytics)
	if mgr.DeliveredQty != 15 || mgr.UncoveredNeed != 30 || mgr.ExpiredCount != 0 || mgr.CancelledCount != 0 {
		t.Fatalf("unexpected manager scoped analytics: %+v", mgr)
	}

	// Volunteer only sees owned mission (m1).
	vol := domain.Actor{Scope: "south-delhi#demo", User: domain.User{UserID: "vol_1", Role: domain.Volunteer}}
	rawVol, err := reads.Handle(context.Background(), vol, "GET /v1/analytics", map[string]string{})
	if err != nil {
		t.Fatalf("volunteer analytics failed: %v", err)
	}
	v := rawVol.(Analytics)
	if v.DeliveredQty != 15 || v.ClaimedQty != 20 || v.ExpiredCount != 0 {
		t.Fatalf("unexpected volunteer scoped analytics: %+v", v)
	}
}
