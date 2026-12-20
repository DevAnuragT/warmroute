// Package reconcile repairs overcommitted demand one mission at a time.
package reconcile

import (
	"cmp"
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	jitter "math/rand/v2"
	"slices"
	"time"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type Engine struct {
	Store repository.Store
	Query repository.Queryer
}

// Run always starts from current base records. A previous worker may have
// committed any prefix of repairs, including the final READY transition.
func (e Engine) Run(ctx context.Context, scope, shelterID, itemType, correlationID string) (d domain.Demand, err error) {
	if !auth.ValidScope(scope) || !domain.ValidID(shelterID) || itemType != domain.Blanket && itemType != domain.Jacket {
		return d, mutation.Invalid()
	}
	// A busy partition must not occupy a worker indefinitely. A retry can
	// continue directly from the last successful mission transaction.
	var plan selection
	for steps, failures := 0, 0; steps < 100; steps++ {
		if err = ctx.Err(); err != nil {
			return d, err
		}
		var done bool
		d, done, err = e.step(ctx, scope, shelterID, itemType, correlationID, &plan)
		if err != nil {
			if !retry(ctx, err, failures) {
				return d, err
			}
			failures++
			continue
		}
		if done {
			return d, nil
		}
		failures = 0
	}
	return d, repository.ErrContention
}

// This cache is local to one invocation. Every source commitment
// mutation advances the demand version. Only reuse a verified ordered
// suffix across this worker's own successful conditional commits.
type selection struct {
	version      int64
	remaining    []domain.Commitment
	transit      bool
	knownTransit int
}

func (e Engine) step(ctx context.Context, scope, shelterID, itemType, correlationID string, plan *selection) (domain.Demand, bool, error) {
	var d domain.Demand
	dk := key(repository.Demands, scope, shelterID+"#"+itemType)
	if err := e.Store.Get(ctx, dk, &d); err != nil {
		return d, false, err
	}
	var source domain.Shelter
	sk := key(repository.Shelters, scope, shelterID)
	if err := e.Store.Get(ctx, sk, &source); err != nil {
		return d, false, err
	}
	if source.ShelterID != shelterID || d.ShelterID != shelterID || d.ItemType != itemType ||
		d.OutstandingNeed < 0 || d.Committed < 0 || d.Version < 1 || source.Version < 1 {
		return d, false, repository.ErrConflict
	}
	// Closing a shelter zeroes its demand in the directory transaction.
	// A conflicting pair of reads during closure requires a new snapshot.
	if !source.Open && d.OutstandingNeed != 0 {
		return d, false, repository.ErrConflict
	}
	excess := d.Committed - d.OutstandingNeed
	if excess <= 0 && d.ReconcileStatus == domain.Ready {
		return d, true, nil
	}
	now := domain.SortTime(time.Now())
	guard := check(sk, source.Version)
	if excess > 0 && d.ReconcileStatus != domain.Pending {
		d.ReconcileStatus = domain.Pending
		advance(&d.Versioned, now)
		return d, false, e.Store.Transact(ctx, []repository.Write{guard, replace(dk, d, d.Version-1)})
	}

	partition := scope + "#" + dk.SK
	rows := plan.remaining
	if plan.version != d.Version || excess <= 0 {
		*plan = selection{}
		var err error
		rows, err = readAll[domain.Commitment](ctx, e.Query, repository.Commitments, partition)
		if err != nil {
			return d, false, err
		}
		// Every allocation mutation advances this demand's version. The CAS on
		// that version protects the partition sum even across multiple pages.
		left := d.Committed
		for _, c := range rows {
			if !domain.ValidID(c.MissionID) || c.Version < 1 || c.PlanVersion < 1 || c.RemainingQty <= 0 || c.RemainingQty > left {
				return d, false, repository.ErrConflict
			}
			left -= c.RemainingQty
		}
		if left != 0 {
			return d, false, repository.ErrConflict
		}
		slices.SortFunc(rows, func(a, b domain.Commitment) int { return cmp.Compare(a.MissionID, b.MissionID) })
	}
	if excess <= 0 {
		d.ReconcileStatus = domain.Ready
		advance(&d.Versioned, now)
		return d, true, e.Store.Transact(ctx, []repository.Write{guard, replace(dk, d, d.Version-1)})
	}

	m, c, err := e.selectMission(ctx, scope, d, rows, plan.transit, plan.knownTransit)
	if err != nil {
		return d, false, err
	}
	tx := newChange(scope, now, m)
	tx.writes = append(tx.writes, guard)
	qty := c.RemainingQty
	action := "RECONCILE_CANCEL"
	if m.Status == domain.Reserved {
		err = tx.cancel(ctx, e.Store)
	} else {
		action = "RECONCILE_REROUTE"
		qty = min(excess, qty)
		tx.reduce(shelterID, qty)
		err = tx.distribute(ctx, e, source, qty)
	}
	if err != nil {
		return d, false, err
	}
	d.Committed -= qty
	advance(&d.Versioned, now)
	tx.writes = append(tx.writes, replace(dk, d, d.Version-1))
	tx.commitment(key(repository.Commitments, partition, m.MissionID), c, c.RemainingQty-qty)
	name := cmp.Or(source.Name, source.ShelterID)
	reason := fmt.Sprintf("%s now needs %d units of this item.", name, d.OutstandingNeed)
	if !source.Open {
		reason = name + " has closed."
	}
	change := tx.finish(qty, reason)
	audit := change.Audit
	audit.EventID, audit.Action, audit.Actor = rand.Text(), action, "RECONCILER"
	audit.CorrelationID, audit.CreatedAt, audit.ShelterID = correlationID, now, shelterID
	writes := append(change.Writes, create(key(repository.InventoryEvents, scope, now+"#"+audit.EventID), audit))
	if err = e.Store.Transact(ctx, writes); err == nil && d.Committed > d.OutstandingNeed {
		// Still over capacity implies the entire selected commitment was removed.
		idx := slices.IndexFunc(rows, func(r domain.Commitment) bool { return r.MissionID == c.MissionID })
		if idx == 0 {
			rows = rows[1:]
		} else {
			rows = slices.Delete(rows, idx, idx+1)
		}
		*plan = selection{version: d.Version, remaining: rows, transit: m.Status == domain.InTransit, knownTransit: idx}
	}
	return d, false, err
}

// Once every remaining mission is in transit, it cannot become reserved
// again. Read the selected mission afresh, even when its identity is cached.
func (e Engine) selectMission(ctx context.Context, scope string, d domain.Demand, rows []domain.Commitment, transitOnly bool, knownTransit int) (domain.Mission, domain.Commitment, error) {
	var first domain.Mission
	var selected domain.Commitment
	if transitOnly && len(rows) > 0 {
		rows = rows[:1]
	}
	// Already verified transit IDs precede the last cancelled reservation.
	// A pending source cannot be picked up. Revisit only the first transit
	// candidate if no more reservations remain in the unchecked suffix.
	if knownTransit > 0 {
		rows = append([]domain.Commitment{rows[0]}, rows[knownTransit:]...)
	}
	for batch := range slices.Chunk(rows, 50) {
		ids := make([]string, len(batch))
		for i, c := range batch {
			ids[i] = c.MissionID
		}
		missions, err := repository.ReadMissions(ctx, e.Store, scope, ids)
		if err != nil {
			return first, selected, err
		}
		for _, c := range batch {
			m := missions[c.MissionID]
			i := stopIndex(m, d.ShelterID)
			if m.MissionID != c.MissionID || m.ItemType != d.ItemType || m.Version < 1 || c.PlanVersion > m.PlanVersion || i < 0 || m.Stops[i].RemainingQty != c.RemainingQty {
				return first, selected, repository.ErrConflict
			}
			if m.Status == domain.Reserved {
				return m, c, nil
			}
			if !validTransit(m) {
				return first, selected, repository.ErrConflict
			}
			if first.MissionID == "" {
				first, selected = m, c
			}
		}
	}
	if first.MissionID == "" {
		return first, selected, repository.ErrConflict
	}
	return first, selected, nil
}

func readAll[T any](ctx context.Context, q repository.Queryer, table repository.Table, pk string) ([]T, error) {
	var all []T
	for cursor := ""; ; {
		var page []T
		next, err := q.QueryPage(ctx, table, pk, cursor, 100, &page)
		if err != nil {
			return nil, err
		}
		all = append(all, page...)
		if next == "" {
			return all, nil
		}
		if next <= cursor {
			return nil, repository.ErrConflict
		}
		cursor = next
	}
}

func retry(ctx context.Context, err error, failures int) bool {
	if failures >= 4 || !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
		return false
	}
	select {
	case <-ctx.Done():
		return false
	case <-time.After(jitter.N(10 * time.Millisecond << failures)):
		return true
	}
}
