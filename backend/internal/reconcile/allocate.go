package reconcile

import (
	"cmp"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"math"
	"slices"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type target struct {
	shelter  domain.Shelter
	demand   domain.Demand
	distance float64
}

func (t target) capacity(item string) int64 {
	d := t.demand
	if !t.shelter.Open || t.shelter.Version < 1 || d.Version < 1 || d.ShelterID != t.shelter.ShelterID ||
		!domain.ValidID(d.ShelterID) || d.ItemType != item || d.Committed < 0 ||
		d.ReconcileStatus != domain.Ready || d.OutstandingNeed <= d.Committed {
		return 0
	}
	return d.OutstandingNeed - d.Committed
}

func rank(urgency string) int {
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

// Eligibility is checked on new allocations only. A revoked membership
// must not block reducing excess or recording cargo as unassigned.
func (tx *change) volunteer(ctx context.Context, store repository.Store) (domain.User, error) {
	k := key(repository.Users, tx.scope, tx.m.VolunteerID)
	var u domain.User
	err := store.Get(ctx, k, &u)
	if errors.Is(err, repository.ErrNotFound) {
		return domain.User{}, nil
	}
	if err != nil {
		return domain.User{}, err
	}
	if u.Version < 1 || u.UserID != tx.m.VolunteerID || u.CognitoSub != u.UserID || !u.Active || u.Role != domain.Volunteer {
		return domain.User{}, nil
	}
	tx.writes = append(tx.writes, check(k, u.Version))
	return u, nil
}

func eligible(u domain.User, shelterID string) bool {
	return u.Active && (len(u.AssignedShelterIDs) == 0 || slices.Contains(u.AssignedShelterIDs, shelterID))
}

func (tx *change) distribute(ctx context.Context, e Engine, source domain.Shelter, excess int64) error {
	u, err := tx.volunteer(ctx, e.Store)
	if err != nil || !u.Active {
		return err
	}
	// Use the affected stop as the known route position, falling back to
	// the pickup point. Unknown distances sort after known distances.
	origin := domain.Position(source.Lat, source.Lng)
	if origin == nil {
		var point domain.Point
		err := e.Store.Get(ctx, key(repository.CollectionPoints, tx.scope, tx.m.PointID), &point)
		if err != nil && !errors.Is(err, repository.ErrNotFound) {
			return err
		}
		origin = domain.Position(point.Lat, point.Lng)
	}

	shelters, err := readAll[domain.Shelter](ctx, e.Query, repository.Shelters, tx.scope)
	if err != nil {
		return err
	}
	byID := make(map[string]domain.Shelter, len(shelters))
	for _, s := range shelters {
		if s.ShelterID != source.ShelterID && s.Open && eligible(u, s.ShelterID) {
			byID[s.ShelterID] = s
		}
	}
	demands, err := readAll[domain.Demand](ctx, e.Query, repository.Demands, tx.scope)
	if err != nil {
		return err
	}
	var targets []target
	for _, d := range demands {
		t := target{shelter: byID[d.ShelterID], demand: d, distance: math.Inf(1)}
		if t.capacity(tx.m.ItemType) == 0 {
			continue
		}
		if pos := domain.Position(t.shelter.Lat, t.shelter.Lng); origin != nil && pos != nil {
			t.distance = domain.DistanceKm(*origin, *pos)
		}
		targets = append(targets, t)
	}
	slices.SortFunc(targets, func(a, b target) int {
		return cmp.Or(cmp.Compare(rank(a.demand.Urgency), rank(b.demand.Urgency)),
			cmp.Compare(a.distance, b.distance), cmp.Compare(a.shelter.ShelterID, b.shelter.ShelterID))
	})
	targets = tx.chooseStops(targets, excess)
	for _, t := range targets {
		if len(tx.m.Stops) >= domain.MaxOutstandingStops && stopIndex(tx.m, t.shelter.ShelterID) < 0 {
			continue
		}
		qty := min(excess, t.capacity(tx.m.ItemType))
		if err := tx.allocate(ctx, e.Store, t, qty); err != nil {
			return err
		}
		excess -= qty
		if excess == 0 {
			break
		}
	}
	return nil
}

// Both manual and automatic allocations consume unassigned cargo. A
// conditional create guards a new stop against an orphaned commitment.
func (tx *change) allocate(ctx context.Context, store repository.Store, t target, qty int64) error {
	m, d := &tx.m, t.demand
	if qty <= 0 || qty > m.UnassignedQty || qty > t.capacity(m.ItemType) {
		return conflict("DEMAND_CHANGED", "The shelter cannot accept this allocation.")
	}
	dk := key(repository.Demands, tx.scope, d.ShelterID+"#"+m.ItemType)
	ck := key(repository.Commitments, tx.scope+"#"+dk.SK, m.MissionID)
	var c domain.Commitment
	i := stopIndex(*m, d.ShelterID)
	if i < 0 {
		if len(m.Stops) >= domain.MaxOutstandingStops {
			return conflict("STOP_LIMIT", "The mission already has five outstanding stops.")
		}
		stopID := sha256.Sum256(fmt.Appendf(nil, "%s#%d#%s", m.MissionID, m.PlanVersion, d.ShelterID))
		m.Stops = append(m.Stops, domain.Stop{StopID: fmt.Sprintf("%x", stopID[:16]), ShelterID: d.ShelterID, RemainingQty: qty})
	} else {
		err := store.Get(ctx, ck, &c)
		if errors.Is(err, repository.ErrNotFound) {
			return repository.ErrConflict
		}
		if err != nil {
			return err
		}
		if c.Version < 1 || c.MissionID != m.MissionID || c.RemainingQty != m.Stops[i].RemainingQty ||
			c.PlanVersion < 1 || c.PlanVersion > tx.before.PlanVersion || d.Committed < c.RemainingQty {
			return repository.ErrConflict
		}
		m.Stops[i].RemainingQty += qty
	}
	m.UnassignedQty -= qty
	d.Committed += qty
	advance(&d.Versioned, tx.now)
	tx.writes = append(tx.writes, check(key(repository.Shelters, tx.scope, d.ShelterID), t.shelter.Version),
		replace(dk, d, d.Version-1))
	tx.commitment(ck, c, c.RemainingQty+qty)
	return nil
}

// Maximize covered units within each urgency tier, keeping the nearest
// feasible destinations. Existing stops consume no additional slot.
// Suffix capacities are capped at the load to avoid integer overflow.
func (tx *change) chooseStops(ranked []target, load int64) []target {
	slots := domain.MaxOutstandingStops - len(tx.m.Stops)
	item := tx.m.ItemType
	var chosen []target
	for len(ranked) > 0 && load > 0 {
		end := 1
		for end < len(ranked) && rank(ranked[end].demand.Urgency) == rank(ranked[0].demand.Urgency) {
			end++
		}
		group := ranked[:end]
		ranked = ranked[end:]
		best := make([][domain.MaxOutstandingStops + 1]int64, len(group)+1)
		cost := func(t target) int {
			if stopIndex(tx.m, t.shelter.ShelterID) >= 0 {
				return 0
			}
			return 1
		}
		for i := len(group) - 1; i >= 0; i-- {
			best[i] = best[i+1]
			n := cost(group[i])
			for k := n; k <= slots; k++ {
				rest := best[i+1][k-n]
				best[i][k] = max(best[i][k], rest+min(load-rest, group[i].capacity(item)))
			}
		}
		for i, t := range group {
			if load == 0 {
				break
			}
			n := cost(t)
			qty := min(load, t.capacity(item))
			if n > slots || min(load, best[i][slots])-qty > best[i+1][slots-n] {
				continue
			}
			chosen = append(chosen, t)
			slots -= n
			load -= qty
		}
	}
	return chosen
}
