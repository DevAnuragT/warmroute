package browse

import (
	"context"
	"fmt"
	"math"
	"slices"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type Event struct {
	EventID       string                   `json:"eventId"`
	Actor         string                   `json:"actor"`
	Action        string                   `json:"action"`
	ItemType      string                   `json:"itemType,omitempty"`
	Quantity      int64                    `json:"quantity"`
	CreatedAt     string                   `json:"createdAt"`
	MissionID     string                   `json:"missionId,omitempty"`
	BatchID       string                   `json:"batchId,omitempty"`
	PointID       string                   `json:"pointId,omitempty"`
	ShelterID     string                   `json:"shelterId,omitempty"`
	Reason        string                   `json:"reason,omitempty"`
	Exception     *domain.CustodyException `json:"exception,omitempty"`
	CorrelationID string                   `json:"correlationId"`
}

type Stock struct {
	ItemType  string `json:"itemType"`
	Available int64  `json:"available"`
	Reserved  int64  `json:"reserved"`
	InTransit int64  `json:"inTransit"`
	Delivered int64  `json:"delivered"`
}

type StockAtPoint struct {
	Stock
	PointID string `json:"pointId"`
	Name    string `json:"name"`
}

type DemandAtShelter struct {
	DemandView
	Name string `json:"name"`
	Open bool   `json:"open"`
}

type Dashboard struct {
	UpdatedAt          string            `json:"updatedAt"`
	Stock              []Stock           `json:"stock"`
	StockByPoint       []StockAtPoint    `json:"stockByPoint"`
	Demand             []DemandAtShelter `json:"demand"`
	ActiveMissionCount int               `json:"activeMissionCount"`
	OperatingShelters  int               `json:"operatingShelters"`
	ExceptionCount     int               `json:"exceptionCount"`
	ActiveMissions     []domain.Mission  `json:"activeMissions"`
	RecentEvents       []Event           `json:"recentEvents"`
}

func (r Reads) events(ctx context.Context, actor domain.Actor, page pageRequest, query map[string]string) (Page[Event], error) {
	item, missionID, action := query["itemType"], query["missionId"], query["action"]
	if !validItem(item) || missionID != "" && !domain.ValidID(missionID) || action != "" && !domain.ValidID(action) {
		return Page[Event]{}, badQuery("Provide supported event filters.")
	}
	lister, ok := r.Query.(repository.LatestQueryer)
	if !ok {
		return Page[Event]{}, fmt.Errorf("event lister unavailable")
	}
	view := Page[Event]{Items: make([]Event, 0, page.limit)}
	next := page.after
	missionCache := make(map[string]bool)
	for range 20 {
		var records []Event
		continuation, err := lister.QueryLatest(ctx, repository.InventoryEvents, actor.Scope, next, int32(page.limit-len(view.Items)), &records)
		if err != nil {
			return Page[Event]{}, err
		}
		for _, event := range records {
			if item != "" && event.ItemType != item || missionID != "" && event.MissionID != missionID || action != "" && event.Action != action {
				continue
			}
			visible, err := r.eventVisible(ctx, actor, event, missionCache)
			if err != nil {
				return Page[Event]{}, err
			}
			if visible {
				if actor.User.Role != domain.Coordinator {
					event.Exception = nil
				}
				view.Items = append(view.Items, event)
			}
		}
		next = continuation
		if next == "" || len(view.Items) >= page.limit {
			break
		}
	}
	view.NextCursor = page.cursor(next)
	return view, nil
}

func (r Reads) eventVisible(ctx context.Context, actor domain.Actor, event Event, cache map[string]bool) (bool, error) {
	switch actor.User.Role {
	case domain.Coordinator:
		if len(actor.User.AssignedPointIDs) == 0 {
			return true, nil
		}
		if event.PointID != "" {
			return assigned(actor.User.AssignedPointIDs, event.PointID), nil
		}
	case domain.ShelterManager:
		return event.ShelterID != "" && slices.Contains(actor.User.AssignedShelterIDs, event.ShelterID), nil
	}
	if event.MissionID == "" {
		return false, nil
	}
	if value, ok := cache[event.MissionID]; ok {
		return value, nil
	}
	var mission domain.Mission
	err := r.Store.Get(ctx, missionKey(actor.Scope, event.MissionID), &mission)
	if err == repository.ErrNotFound {
		cache[event.MissionID] = false
		return false, nil
	}
	canRead := err == nil && canReadMission(actor, mission)
	cache[event.MissionID] = canRead
	return canRead, err
}

func missionKey(scope, id string) repository.Key {
	return repository.Key{Table: repository.Missions, PK: scope, SK: id}
}

func (r Reads) dashboard(ctx context.Context, actor domain.Actor, item string) (Dashboard, error) {
	if !validItem(item) {
		return Dashboard{}, badQuery("Provide a supported item type.")
	}
	result := Dashboard{
		Stock: []Stock{}, StockByPoint: []StockAtPoint{}, Demand: []DemandAtShelter{},
		ActiveMissions: []domain.Mission{}, RecentEvents: []Event{},
	}
	if actor.User.Role == domain.Coordinator {
		var err error
		result.Stock, result.StockByPoint, err = r.dashboardStock(ctx, actor, item)
		if err != nil {
			return Dashboard{}, err
		}
	}
	shelters, err := readBounded[domain.Shelter](ctx, r.Query, repository.Shelters, actor.Scope, 200)
	if err != nil {
		return Dashboard{}, err
	}
	demands, err := readBounded[domain.Demand](ctx, r.Query, repository.Demands, actor.Scope, 400)
	if err != nil {
		return Dashboard{}, err
	}
	byShelter := make(map[string]domain.Shelter, len(shelters))
	for _, shelter := range shelters {
		if actor.User.Role == domain.ShelterManager && !slices.Contains(actor.User.AssignedShelterIDs, shelter.ShelterID) ||
			actor.User.Role == domain.Volunteer && (!shelter.Open || !assigned(actor.User.AssignedShelterIDs, shelter.ShelterID)) {
			continue
		}
		byShelter[shelter.ShelterID] = shelter
		if shelter.Open {
			result.OperatingShelters++
		}
	}
	for _, demand := range demands {
		if shelter, ok := byShelter[demand.ShelterID]; ok && (item == "" || demand.ItemType == item) {
			result.Demand = append(result.Demand, DemandAtShelter{
				DemandView: DemandView{Demand: demand, UncoveredNeed: uncovered(demand)}, Name: shelter.Name, Open: shelter.Open,
			})
			if demand.ReconcileStatus != domain.Ready || demand.Committed > demand.OutstandingNeed {
				result.ExceptionCount++
			}
		}
	}
	missions, err := readBounded[domain.Mission](ctx, r.Query, repository.Missions, actor.Scope, 2500)
	if err != nil {
		return Dashboard{}, err
	}
	for _, mission := range missions {
		if (mission.Status == domain.Reserved || mission.Status == domain.InTransit) && canReadMission(actor, mission) &&
			(item == "" || mission.ItemType == item) {
			result.ActiveMissions = append(result.ActiveMissions, mission.For(actor))
			if actor.User.Role != domain.ShelterManager && mission.UnassignedQty > 0 {
				result.ExceptionCount++
			}
			if visible := mission.For(actor).Exception; visible != nil {
				result.ExceptionCount++
			}
			for _, pending := range mission.PendingReceipts {
				if pending.PlanVersion != mission.PlanVersion &&
					(actor.User.Role != domain.ShelterManager || slices.Contains(actor.User.AssignedShelterIDs, pending.ShelterID)) {
					result.ExceptionCount++
				}
			}
		}
	}
	result.ActiveMissionCount = len(result.ActiveMissions)
	result.ActiveMissions = newest(result.ActiveMissions, pageRequest{limit: 10}, func(m domain.Mission) string {
		return m.UpdatedAt + "#" + m.MissionID
	}, func(m domain.Mission) domain.Mission { return m }).Items
	if actor.User.Role == domain.Coordinator {
		recent, err := r.events(ctx, actor, pageRequest{limit: 8}, map[string]string{"itemType": item})
		if err != nil {
			return Dashboard{}, err
		}
		result.RecentEvents = recent.Items
	}
	result.UpdatedAt = domain.SortTime(time.Now())
	return result, nil
}

func (r Reads) dashboardStock(ctx context.Context, actor domain.Actor, item string) ([]Stock, []StockAtPoint, error) {
	points, err := readBounded[domain.Point](ctx, r.Query, repository.CollectionPoints, actor.Scope, 200)
	if err != nil {
		return nil, nil, err
	}
	totals := make(map[string]Stock)
	byPoint := []StockAtPoint{}
	budget := 5000
	for _, point := range points {
		if !canSeePoint(actor, point) {
			continue
		}
		batches, err := readBounded[domain.Batch](ctx, r.Query, repository.Batches, actor.Scope+"#"+point.PointID, budget)
		if err != nil {
			return nil, nil, err
		}
		budget -= len(batches)
		pointTotals := make(map[string]Stock)
		for _, batch := range batches {
			if item != "" && batch.ItemType != item {
				continue
			}
			if err := addStock(pointTotals, batch); err != nil {
				return nil, nil, err
			}
			if err := addStock(totals, batch); err != nil {
				return nil, nil, err
			}
		}
		for _, kind := range []string{domain.Blanket, domain.Jacket} {
			if value, ok := pointTotals[kind]; ok {
				byPoint = append(byPoint, StockAtPoint{Stock: value, PointID: point.PointID, Name: point.Name})
			}
		}
	}
	all := []Stock{}
	for _, kind := range []string{domain.Blanket, domain.Jacket} {
		if item == "" || item == kind {
			value := totals[kind]
			value.ItemType = kind
			all = append(all, value)
		}
	}
	return all, byPoint, nil
}

func addStock(totals map[string]Stock, batch domain.Batch) error {
	total := totals[batch.ItemType]
	total.ItemType = batch.ItemType
	for _, entry := range []struct {
		quantity int64
		sum      *int64
	}{
		{batch.Available, &total.Available}, {batch.Reserved, &total.Reserved},
		{batch.InTransit, &total.InTransit}, {batch.Delivered, &total.Delivered},
	} {
		if entry.quantity < 0 || *entry.sum > math.MaxInt64-entry.quantity {
			return fmt.Errorf("invalid stock totals for item %s", batch.ItemType)
		}
		*entry.sum += entry.quantity
	}
	totals[batch.ItemType] = total
	return nil
}
