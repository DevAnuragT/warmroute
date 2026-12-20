package browse

import (
	"cmp"
	"container/heap"
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strconv"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/service"
)

type Offer struct {
	Point           domain.Point   `json:"point"`
	Shelter         domain.Shelter `json:"shelter"`
	BundleID        string         `json:"bundleId"`
	BundleVersion   int64          `json:"bundleVersion"`
	ItemType        string         `json:"itemType"`
	Quantity        int64          `json:"quantity"`
	Urgency         string         `json:"urgency"`
	UncoveredNeed   int64          `json:"uncoveredNeed"`
	DistanceKm      *float64       `json:"distanceKm,omitempty"`
	RouteDistanceKm *float64       `json:"routeDistanceKm,omitempty"`
}

type offerRank struct {
	Urgency         int     `json:"u"`
	DistanceUnknown bool    `json:"missing"`
	Distance        float64 `json:"d"`
	Key             string  `json:"id"`
}

func compareRank(a, b offerRank) int {
	if order := cmp.Compare(a.Urgency, b.Urgency); order != 0 {
		return order
	}
	if a.DistanceUnknown != b.DistanceUnknown {
		if a.DistanceUnknown {
			return 1
		}
		return -1
	}
	if order := cmp.Compare(a.Distance, b.Distance); order != 0 {
		return order
	}
	return cmp.Compare(a.Key, b.Key)
}

type rankedOffer struct {
	value Offer
	rank  offerRank
}

// The heap's root holds the worst retained result. We need only one page
// plus a sentinel to know whether there is a next page.
type offerHeap []rankedOffer

func (h offerHeap) Len() int           { return len(h) }
func (h offerHeap) Less(i, j int) bool { return compareRank(h[i].rank, h[j].rank) > 0 }
func (h offerHeap) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *offerHeap) Push(item any)     { *h = append(*h, item.(rankedOffer)) }
func (h *offerHeap) Pop() any {
	last := (*h)[len(*h)-1]
	*h = (*h)[:len(*h)-1]
	return last
}

type destination struct {
	shelter domain.Shelter
	demand  domain.Demand
}

func (r Reads) offers(ctx context.Context, actor domain.Actor, page pageRequest, query map[string]string) (Page[Offer], error) {
	if actor.User.Role != domain.Volunteer {
		return Page[Offer]{}, denied()
	}
	pointID, item, urgency := query["pointId"], query["itemType"], query["urgency"]
	if pointID != "" && !service.ValidID(pointID) || !validItem(item) || urgency != "" && urgencyRank(urgency) > 2 {
		return Page[Offer]{}, badQuery("Provide supported offer filters.")
	}
	origin, err := queryPosition(query)
	if err != nil {
		return Page[Offer]{}, err
	}
	var after offerRank
	if page.after != "" && (json.Unmarshal([]byte(page.after), &after) != nil || after.Key == "") {
		return Page[Offer]{}, badQuery("The offer cursor is invalid.")
	}
	points, err := r.offerPoints(ctx, actor, pointID)
	if err != nil {
		return Page[Offer]{}, err
	}
	if len(points) == 0 {
		return Page[Offer]{Items: []Offer{}}, nil
	}
	shelters, err := r.offerDestinations(ctx, actor, item, urgency)
	if err != nil {
		return Page[Offer]{}, err
	}
	selected := make(offerHeap, 0, page.limit+1)
	budget := 5000
	for _, point := range points {
		bundles, err := readBounded[domain.Bundle](ctx, r.Query, repository.Bundles, actor.Scope+"#"+point.PointID, budget)
		if err != nil {
			return Page[Offer]{}, err
		}
		budget -= len(bundles)
		distance := estimateDistance(origin, point)
		for _, bundle := range bundles {
			if bundle.Status != domain.Available || bundle.Quantity <= 0 || item != "" && item != bundle.ItemType {
				continue
			}
			for _, target := range shelters[bundle.ItemType] {
				need := uncovered(target.demand)
				if need < bundle.Quantity {
					continue
				}
				value := Offer{Point: point, Shelter: target.shelter, BundleID: bundle.BundleID, BundleVersion: bundle.Version,
					ItemType: bundle.ItemType, Quantity: bundle.Quantity, Urgency: target.demand.Urgency, UncoveredNeed: need,
					DistanceKm: distance, RouteDistanceKm: legDistance(point, target.shelter)}
				rank := offerRank{Urgency: urgencyRank(value.Urgency), DistanceUnknown: distance == nil,
					Key: point.PointID + "#" + bundle.BundleID + "#" + target.shelter.ShelterID}
				if distance != nil {
					rank.Distance = *distance
				}
				if after.Key != "" && compareRank(rank, after) <= 0 {
					continue
				}
				if len(selected) < page.limit+1 {
					heap.Push(&selected, rankedOffer{value, rank})
				} else if compareRank(rank, selected[0].rank) < 0 {
					selected[0] = rankedOffer{value, rank}
					heap.Fix(&selected, 0)
				}
			}
		}
	}
	slices.SortFunc(selected, func(a, b rankedOffer) int { return compareRank(a.rank, b.rank) })
	result := Page[Offer]{Items: make([]Offer, 0, min(page.limit, len(selected)))}
	for _, candidate := range selected[:min(page.limit, len(selected))] {
		result.Items = append(result.Items, candidate.value)
	}
	if len(selected) > page.limit {
		raw, _ := json.Marshal(selected[page.limit-1].rank)
		result.NextCursor = page.cursor(string(raw))
	}
	return result, nil
}

func (r Reads) offerPoints(ctx context.Context, actor domain.Actor, pointID string) ([]domain.Point, error) {
	if pointID != "" {
		var point domain.Point
		err := r.Store.Get(ctx, repository.Key{Table: repository.CollectionPoints, PK: actor.Scope, SK: pointID}, &point)
		if errors.Is(err, repository.ErrNotFound) || err == nil && !canSeePoint(actor, point) {
			return nil, nil
		}
		return []domain.Point{point}, err
	}
	points, err := readBounded[domain.Point](ctx, r.Query, repository.CollectionPoints, actor.Scope, 200)
	return slices.DeleteFunc(points, func(point domain.Point) bool { return !canSeePoint(actor, point) }), err
}

func (r Reads) offerDestinations(ctx context.Context, actor domain.Actor, item, urgency string) (map[string][]destination, error) {
	shelters, err := readBounded[domain.Shelter](ctx, r.Query, repository.Shelters, actor.Scope, 200)
	if err != nil {
		return nil, err
	}
	byID := make(map[string]domain.Shelter, len(shelters))
	for _, shelter := range shelters {
		if shelter.Open && assigned(actor.User.AssignedShelterIDs, shelter.ShelterID) {
			byID[shelter.ShelterID] = shelter
		}
	}
	demands, err := readBounded[domain.Demand](ctx, r.Query, repository.Demands, actor.Scope, 400)
	if err != nil {
		return nil, err
	}
	result := make(map[string][]destination)
	for _, demand := range demands {
		shelter, ok := byID[demand.ShelterID]
		if ok && demand.ReconcileStatus == domain.Ready && uncovered(demand) > 0 &&
			(item == "" || item == demand.ItemType) && (urgency == "" || urgency == demand.Urgency) {
			result[demand.ItemType] = append(result[demand.ItemType], destination{shelter, demand})
		}
	}
	return result, nil
}

func readBounded[T any](ctx context.Context, query repository.Queryer, table repository.Table, pk string, maxItems int) ([]T, error) {
	var items []T
	next := ""
	for {
		var records []T
		continuation, err := query.QueryPage(ctx, table, pk, next, int32(min(100, maxItems+1-len(items))), &records)
		if err != nil {
			return nil, err
		}
		items = append(items, records...)
		if len(items) > maxItems {
			message := "This view exceeds the " + string(table) + " limit. Open the paginated directory or contact the coordinator."
			if table == repository.Bundles {
				message = "This offer listing exceeds the bundle limit. Select a pickup point or contact the coordinator."
			}
			if table == repository.Batches {
				message = "This overview exceeds the batch limit. Check inventory by pickup point."
			}
			return nil, &domain.Problem{Status: 503, Code: "PILOT_LIMIT", Message: message}
		}
		if continuation == "" {
			return items, nil
		}
		next = continuation
	}
}

func urgencyRank(urgency string) int {
	switch urgency {
	case "HIGH":
		return 0
	case "MEDIUM":
		return 1
	case "LOW":
		return 2
	default:
		return 3
	}
}

func queryPosition(query map[string]string) (*domain.Coordinates, error) {
	lat, lng := query["lat"], query["lng"]
	if lat == "" && lng == "" {
		return nil, nil
	}
	y, latErr := strconv.ParseFloat(lat, 64)
	x, lngErr := strconv.ParseFloat(lng, 64)
	point := domain.Position(&y, &x)
	if latErr != nil || lngErr != nil || point == nil {
		return nil, badQuery("Provide both valid coordinates for the pickup distance estimate.")
	}
	return point, nil
}

func estimateDistance(origin *domain.Coordinates, point domain.Point) *float64 {
	pos := domain.Position(point.Lat, point.Lng)
	if origin == nil || pos == nil {
		return nil
	}
	km := domain.DistanceKm(*origin, *pos)
	return &km
}

func legDistance(point domain.Point, shelter domain.Shelter) *float64 {
	p := domain.Position(point.Lat, point.Lng)
	s := domain.Position(shelter.Lat, shelter.Lng)
	if p == nil || s == nil {
		return nil
	}
	km := domain.DistanceKm(*p, *s)
	return &km
}
