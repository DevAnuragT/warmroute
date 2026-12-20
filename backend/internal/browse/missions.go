package browse

import (
	"context"
	"errors"
	"slices"
	"sort"
	"strings"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type MissionView struct {
	domain.Mission
	Receipts    []domain.Receipt  `json:"receipts,omitempty"`
	PickupPoint *MissionLocation  `json:"pickupPoint,omitempty"`
	Locations   []MissionLocation `json:"locations,omitempty"`
}

type MissionLocation struct {
	PointID   string   `json:"pointId,omitempty"`
	ShelterID string   `json:"shelterId,omitempty"`
	Name      string   `json:"name"`
	Address   string   `json:"address"`
	Lat       *float64 `json:"lat,omitempty"`
	Lng       *float64 `json:"lng,omitempty"`
}

func (r Reads) Mission(ctx context.Context, actor domain.Actor, missionID string) (MissionView, error) {
	if !domain.ValidID(missionID) {
		return MissionView{}, badQuery("Provide a valid mission identifier.")
	}
	var mission domain.Mission
	if err := r.Store.Get(ctx, repository.Key{Table: repository.Missions, PK: actor.Scope, SK: missionID}, &mission); err != nil {
		return MissionView{}, err
	}
	if err := r.authorize(ctx, actor, &mission); err != nil {
		return MissionView{}, err
	}
	view := MissionView{Mission: mission.For(actor)}
	for _, pending := range view.PendingReceipts {
		var receipt domain.Receipt
		if err := r.Store.Get(ctx, receiptPartition(actor.Scope, missionID, pending.ReceiptID), &receipt); err != nil {
			return MissionView{}, err
		}
		if receipt.ShelterID != pending.ShelterID || receipt.ReceiptID != pending.ReceiptID {
			return MissionView{}, repository.ErrNotFound
		}
		view.Receipts = append(view.Receipts, receipt.Public())
	}
	sort.Slice(view.Receipts, func(i, j int) bool {
		a, b := view.Receipts[i], view.Receipts[j]
		return a.CreatedAt+"#"+a.ReceiptID > b.CreatedAt+"#"+b.ReceiptID
	})
	if err := r.missionLocations(ctx, actor.Scope, &view); err != nil {
		return MissionView{}, err
	}
	return view, nil
}

func (r Reads) missionLocations(ctx context.Context, scope string, view *MissionView) error {
	var point domain.Point
	err := r.Store.Get(ctx, repository.Key{Table: repository.CollectionPoints, PK: scope, SK: view.PointID}, &point)
	if err == nil {
		view.PickupPoint = &MissionLocation{PointID: point.PointID, Name: point.Name, Address: point.Address, Lat: point.Lat, Lng: point.Lng}
	} else if !errors.Is(err, repository.ErrNotFound) {
		return err
	}

	var ids []string
	for _, stop := range view.Stops {
		ids = append(ids, stop.ShelterID)
	}
	for _, receipt := range view.PendingReceipts {
		ids = append(ids, receipt.ShelterID)
	}
	for _, delivery := range view.ConfirmedDeliveries {
		ids = append(ids, delivery.ShelterID)
	}
	if view.PlanChange != nil {
		for _, stop := range view.PlanChange.PreviousStops {
			ids = append(ids, stop.ShelterID)
		}
	}
	slices.Sort(ids)
	for _, id := range slices.Compact(ids) {
		var shelter domain.Shelter
		err := r.Store.Get(ctx, repository.Key{Table: repository.Shelters, PK: scope, SK: id}, &shelter)
		if errors.Is(err, repository.ErrNotFound) {
			continue
		}
		if err != nil {
			return err
		}
		view.Locations = append(view.Locations, MissionLocation{ShelterID: shelter.ShelterID, Name: shelter.Name, Address: shelter.Address, Lat: shelter.Lat, Lng: shelter.Lng})
	}
	return nil
}

func receiptPartition(scope, missionID, receiptID string) repository.Key {
	return repository.Key{Table: repository.Receipts, PK: scope + "#" + missionID, SK: receiptID}
}

func (r Reads) Receipts(ctx context.Context, actor domain.Actor, missionID string, query map[string]string) (Page[domain.Receipt], error) {
	if !domain.ValidID(missionID) {
		return Page[domain.Receipt]{}, badQuery("Provide a valid mission identifier.")
	}
	var mission domain.Mission
	if err := r.Store.Get(ctx, missionKey(actor.Scope, missionID), &mission); err != nil {
		return Page[domain.Receipt]{}, err
	}
	if err := r.authorize(ctx, actor, &mission); err != nil {
		return Page[domain.Receipt]{}, err
	}
	page, err := parsePage(actor, "GET /v1/missions/"+missionID+"/receipts", query)
	if err != nil {
		return Page[domain.Receipt]{}, err
	}
	pageOut, err := filtered(ctx, r.Query, receiptPartition(actor.Scope, missionID, ""), page, func(receipt domain.Receipt) bool {
		return actor.User.Role != domain.ShelterManager || slices.Contains(actor.User.AssignedShelterIDs, receipt.ShelterID)
	})
	for i := range pageOut.Items {
		pageOut.Items[i] = pageOut.Items[i].Public()
	}
	return pageOut, err
}

func (r Reads) missions(ctx context.Context, actor domain.Actor, page pageRequest, query map[string]string) (Page[domain.Mission], error) {
	if !validItem(query["itemType"]) {
		return Page[domain.Mission]{}, badQuery("Provide a supported item type.")
	}
	if !slices.Contains([]string{"", "active", "history"}, query["bucket"]) ||
		!slices.Contains([]string{"", "true", "false"}, query["exceptions"]) ||
		!slices.Contains([]string{"", domain.Reserved, domain.InTransit, domain.Cancelled, domain.Completed}, query["status"]) {
		return Page[domain.Mission]{}, badQuery("Provide a supported mission status, bucket and exception filter.")
	}
	result, err := r.missionPage(ctx, actor, page, query)
	result.NextCursor = page.cursor(result.NextCursor)
	return result, err
}

func (r Reads) authorize(ctx context.Context, actor domain.Actor, m *domain.Mission) error {
	if actor.User.Role != domain.ShelterManager && !canReadMission(actor, *m) {
		return repository.ErrNotFound
	}
	if err := repository.RestoreDeliveries(ctx, r.Query, actor.Scope, m); err != nil {
		return err
	}
	if !canReadMission(actor, *m) {
		return repository.ErrNotFound
	}
	return nil
}

func canReadMission(actor domain.Actor, mission domain.Mission) bool {
	switch actor.User.Role {
	case domain.Coordinator:
		return assigned(actor.User.AssignedPointIDs, mission.PointID)
	case domain.Volunteer:
		return mission.VolunteerID == actor.User.UserID
	case domain.ShelterManager:
		for _, shelter := range actor.User.AssignedShelterIDs {
			if hasStop(mission, shelter) {
				return true
			}
		}
	}
	return false
}

func hasStop(mission domain.Mission, shelter string) bool {
	return slices.ContainsFunc(mission.ConfirmedDeliveries, func(d domain.ConfirmedDelivery) bool { return d.ShelterID == shelter }) ||
		slices.ContainsFunc(mission.Stops, func(stop domain.Stop) bool { return stop.ShelterID == shelter }) ||
		slices.ContainsFunc(mission.PendingReceipts, func(receipt domain.PendingReceipt) bool { return receipt.ShelterID == shelter })
}

func newest[T any](values []T, page pageRequest, key func(T) string, project func(T) T) Page[T] {
	slices.SortFunc(values, func(a, b T) int { return strings.Compare(key(b), key(a)) })
	result := Page[T]{Items: make([]T, 0, min(page.limit, len(values)))}
	for _, value := range values {
		if page.after != "" && key(value) >= page.after {
			continue
		}
		if len(result.Items) == page.limit {
			result.NextCursor = page.cursor(key(result.Items[len(result.Items)-1]))
			break
		}
		result.Items = append(result.Items, project(value))
	}
	return result
}
