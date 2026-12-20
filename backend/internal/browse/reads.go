package browse

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strconv"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/service"
)

type Reads struct {
	Store repository.Store
	Query repository.Queryer
}

type Page[T any] struct {
	Items      []T    `json:"items"`
	NextCursor string `json:"nextCursor,omitempty"`
}

type DemandView struct {
	domain.Demand
	UncoveredNeed int64 `json:"uncoveredNeed"`
}

type ShelterView struct {
	domain.Shelter
	Demands []DemandView `json:"demands,omitempty"`
}

type pageRequest struct {
	limit   int
	after   string
	binding string
}

type cursor struct {
	After   string `json:"after"`
	Binding string `json:"binding"`
}

func (r Reads) Handle(ctx context.Context, actor domain.Actor, route string, query map[string]string) (any, error) {
	page, err := parsePage(actor, route, query)
	if err != nil {
		return nil, err
	}
	key := func(table repository.Table) repository.Key {
		return repository.Key{Table: table, PK: actor.Scope}
	}
	switch route {
	case "GET /v1/collection-points":
		return filtered(ctx, r.Query, key(repository.CollectionPoints), page, func(point domain.Point) bool {
			return canSeePoint(actor, point)
		})
	case "GET /v1/shelters":
		shelters, err := filtered(ctx, r.Query, key(repository.Shelters), page, func(shelter domain.Shelter) bool {
			return shelter.Open || actor.User.Role == domain.Coordinator ||
				actor.User.Role == domain.ShelterManager && slices.Contains(actor.User.AssignedShelterIDs, shelter.ShelterID)
		})
		if err != nil {
			return nil, err
		}
		views := Page[ShelterView]{Items: make([]ShelterView, 0, len(shelters.Items)), NextCursor: shelters.NextCursor}
		var byShelter map[string][]DemandView
		if actor.User.Role == domain.Coordinator && len(shelters.Items) > 1 {
			byShelter, err = r.demandPage(ctx, actor.Scope, shelters.Items)
			if err != nil {
				return nil, err
			}
		}
		for _, shelter := range shelters.Items {
			view := ShelterView{Shelter: shelter}
			if byShelter != nil {
				view.Demands = byShelter[shelter.ShelterID]
			} else if actor.User.Role == domain.Coordinator ||
				actor.User.Role == domain.ShelterManager && slices.Contains(actor.User.AssignedShelterIDs, shelter.ShelterID) {
				view.Demands, err = r.shelterDemands(ctx, actor.Scope, shelter.ShelterID)
				if err != nil {
					return nil, err
				}
			}
			views.Items = append(views.Items, view)
		}
		return views, nil
	case "GET /v1/inventory":
		return r.inventory(ctx, actor, page, query)
	case "GET /v1/missions":
		return r.missions(ctx, actor, page, query)
	case "GET /v1/events":
		return r.events(ctx, actor, page, query)
	case "GET /v1/dashboard":
		return r.dashboard(ctx, actor, query)
	case "GET /v1/analytics":
		return r.analytics(ctx, actor, query)
	case "GET /v1/offers":
		return r.offers(ctx, actor, page, query)
	default:
		return nil, &domain.Problem{Status: 404, Code: "NOT_FOUND", Message: "The requested route was not found."}
	}
}

// The directory and demand keys are ordered by shelter ID. Start just before
// the first requested demand and stop after the page's last shelter. Only
// coordinators can see demand for every shelter on a directory page.
func (r Reads) demandPage(ctx context.Context, scope string, shelters []domain.Shelter) (map[string][]DemandView, error) {
	byShelter := make(map[string][]DemandView, len(shelters))
	for _, s := range shelters {
		byShelter[s.ShelterID] = nil
	}
	cursor := shelters[0].ShelterID + "#"
	last := shelters[len(shelters)-1].ShelterID + "#" + domain.Jacket
	for {
		var rows []domain.Demand
		next, err := r.Query.QueryPage(ctx, repository.Demands, scope, cursor, int32(2*len(shelters)), &rows)
		if err != nil {
			return nil, err
		}
		for _, d := range rows {
			if _, ok := byShelter[d.ShelterID]; ok && (d.ItemType == domain.Blanket || d.ItemType == domain.Jacket) {
				byShelter[d.ShelterID] = append(byShelter[d.ShelterID], DemandView{Demand: d, UncoveredNeed: uncovered(d)})
			}
		}
		if next == "" || next >= last {
			return byShelter, nil
		}
		if next <= cursor {
			return nil, repository.ErrConflict
		}
		cursor = next
	}
}

func (r Reads) shelterDemands(ctx context.Context, scope, shelterID string) ([]DemandView, error) {
	var views []DemandView
	for _, item := range []string{domain.Blanket, domain.Jacket} {
		var demand domain.Demand
		err := r.Store.Get(ctx, repository.Key{Table: repository.Demands, PK: scope, SK: shelterID + "#" + item}, &demand)
		if errors.Is(err, repository.ErrNotFound) {
			continue
		}
		if err != nil {
			return nil, err
		}
		views = append(views, DemandView{Demand: demand, UncoveredNeed: uncovered(demand)})
	}
	return views, nil
}

func uncovered(demand domain.Demand) int64 { return max(0, demand.OutstandingNeed-demand.Committed) }

func (r Reads) inventory(ctx context.Context, actor domain.Actor, page pageRequest, query map[string]string) (any, error) {
	if actor.User.Role == domain.ShelterManager {
		return nil, denied()
	}
	pointID, view, item, status := query["pointId"], query["view"], query["itemType"], query["status"]
	if !service.ValidID(pointID) || !validItem(item) {
		return nil, badQuery("Provide a valid pointId and itemType.")
	}
	var point domain.Point
	err := r.Store.Get(ctx, repository.Key{Table: repository.CollectionPoints, PK: actor.Scope, SK: pointID}, &point)
	if errors.Is(err, repository.ErrNotFound) || err == nil && !canSeePoint(actor, point) {
		return nil, &domain.Problem{Status: 404, Code: "NOT_FOUND", Message: "Collection point was not found."}
	}
	if err != nil {
		return nil, err
	}
	pk := actor.Scope + "#" + pointID
	switch view {
	case "", "batches":
		if status != "" {
			return nil, badQuery("The status filter applies to bundles.")
		}
		return filtered(ctx, r.Query, repository.Key{Table: repository.Batches, PK: pk}, page, func(batch domain.Batch) bool {
			return item == "" || item == batch.ItemType
		})
	case "bundles":
		if status != "" && !slices.Contains([]string{domain.Available, domain.Reserved, domain.InTransit, domain.Completed, "DELIVERED", "RETURNED"}, status) {
			return nil, badQuery("Provide a supported bundle status.")
		}
		result, err := filtered(ctx, r.Query, repository.Key{Table: repository.Bundles, PK: pk}, page, func(bundle domain.Bundle) bool {
			return (item == "" || item == bundle.ItemType) && (status == "" || status == bundle.Status) &&
				(actor.User.Role != domain.Volunteer || bundle.Status == domain.Available)
		})
		for i := range result.Items {
			result.Items[i].ByStatusPK, result.Items[i].ByStatusSK = "", ""
		}
		return result, err
	default:
		return nil, badQuery("Use batches or bundles for the inventory view.")
	}
}

func canSeePoint(actor domain.Actor, point domain.Point) bool {
	return (point.Open || actor.User.Role == domain.Coordinator) &&
		assigned(actor.User.AssignedPointIDs, point.PointID)
}

func assigned(ids []string, id string) bool { return len(ids) == 0 || slices.Contains(ids, id) }

func validItem(item string) bool {
	return item == "" || item == domain.Blanket || item == domain.Jacket
}

func badQuery(message string) *domain.Problem {
	return &domain.Problem{Status: 400, Code: "INVALID_REQUEST", Message: message}
}

func denied() *domain.Problem {
	return &domain.Problem{Status: 403, Code: "FORBIDDEN", Message: "You do not have access to this view."}
}

func parsePage(actor domain.Actor, route string, query map[string]string) (pageRequest, error) {
	page := pageRequest{limit: 25}
	filters := make(map[string]string)
	for key, val := range query {
		if key != "limit" && key != "cursor" {
			filters[key] = val
		}
	}
	raw, _ := json.Marshal(filters)
	page.binding = fmt.Sprintf("%x", sha256.Sum256([]byte(actor.Scope+"#"+actor.User.UserID+"#"+route+"#"+string(raw))))
	if n := query["limit"]; n != "" {
		limit, err := strconv.Atoi(n)
		if err != nil || limit < 1 || limit > 100 {
			return pageRequest{}, badQuery("Use a page limit between 1 and 100.")
		}
		page.limit = limit
	}
	if token := query["cursor"]; token != "" {
		if len(token) > 2048 {
			return pageRequest{}, badQuery("The cursor is invalid.")
		}
		raw, err := base64.RawURLEncoding.DecodeString(token)
		var decoded cursor
		if err != nil || json.Unmarshal(raw, &decoded) != nil || decoded.Binding != page.binding || decoded.After == "" {
			return pageRequest{}, badQuery("The cursor is invalid for this query.")
		}
		page.after = decoded.After
	}
	return page, nil
}

func (p pageRequest) cursor(after string) string {
	if after == "" {
		return ""
	}
	raw, _ := json.Marshal(cursor{After: after, Binding: p.binding})
	return base64.RawURLEncoding.EncodeToString(raw)
}

func filtered[T any](ctx context.Context, query repository.Queryer, key repository.Key, page pageRequest, accept func(T) bool) (Page[T], error) {
	items := make([]T, 0, page.limit)
	next := page.after
	for range 20 {
		var records []T
		continuation, err := query.QueryPage(ctx, key.Table, key.PK, next, int32(page.limit-len(items)), &records)
		if err != nil {
			return Page[T]{}, err
		}
		for _, record := range records {
			if accept(record) {
				items = append(items, record)
			}
		}
		next = continuation
		if next == "" || len(items) == page.limit {
			break
		}
	}
	return Page[T]{Items: items, NextCursor: page.cursor(next)}, nil
}
