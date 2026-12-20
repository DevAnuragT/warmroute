package reconcile

import (
	"context"
	"slices"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type snapshot struct {
	PlanVersion   int64         `json:"planVersion"`
	Stops         []domain.Stop `json:"stops"`
	UnassignedQty int64         `json:"unassignedQty"`
	Status        string        `json:"status"`
	Batch         *domain.Batch `json:"batch,omitempty"`
}

func plan(m domain.Mission, batch *domain.Batch) snapshot {
	return snapshot{m.PlanVersion, m.Stops, m.UnassignedQty, m.Status, batch}
}

type change struct {
	scope              string
	now                string
	m                  domain.Mission
	before             domain.Mission
	oldStock, newStock *domain.Batch
	writes             []repository.Write
}

func newChange(scope, now string, m domain.Mission) *change {
	tx := &change{scope: scope, now: now, before: m, m: m}
	tx.m.Stops = slices.Clone(m.Stops)
	advance(&tx.m.Versioned, now)
	tx.m.PlanVersion++
	return tx
}

func (tx *change) finish(qty int64, reason string) mutation.Change {
	m := tx.m
	m.RecordPlanChange(tx.before, reason)
	m.SetIndexes(tx.scope)
	audit := mutation.Audit{
		ItemType: m.ItemType, Quantity: qty, MissionID: m.MissionID, BatchID: m.BatchID, Reason: reason,
		Before: plan(tx.before, tx.oldStock), After: plan(m, tx.newStock),
	}
	tx.writes = append(tx.writes, replace(key(repository.Missions, tx.scope, m.MissionID), m, m.Version-1))
	return mutation.Change{Writes: tx.writes, Response: m.Public(), Status: 200, Audit: audit}
}

func (tx *change) cancel(ctx context.Context, store repository.Store) error {
	m := &tx.m
	if len(m.Stops) != 1 || m.Stops[0].RemainingQty != m.InitialQty || m.Stops[0].DeliveredQty != 0 ||
		m.RemainingCargo != 0 || m.DeliveredQty != 0 || m.UnassignedQty != 0 || m.ReturnedQty != 0 ||
		!domain.ValidID(m.PointID) || !domain.ValidID(m.BatchID) || !domain.ValidID(m.BundleID) {
		return repository.ErrConflict
	}
	pk := tx.scope + "#" + m.PointID
	bk := key(repository.Bundles, pk, m.BundleID)
	ak := key(repository.Batches, pk, m.BatchID)
	var b domain.Bundle
	var stock domain.Batch
	if err := store.Get(ctx, bk, &b); err != nil {
		return err
	}
	if err := store.Get(ctx, ak, &stock); err != nil {
		return err
	}
	if b.Status != domain.Reserved || b.MissionID != m.MissionID || b.BundleID != m.BundleID ||
		b.PointID != m.PointID || b.ItemType != m.ItemType || b.Quantity != m.InitialQty || b.BatchID != m.BatchID ||
		stock.PointID != m.PointID || stock.ItemType != m.ItemType || stock.BatchID != m.BatchID ||
		stock.Reserved < m.InitialQty || b.Version < 1 || stock.Version < 1 {
		return repository.ErrConflict
	}
	left := stock.DonatedQty
	for _, qty := range []int64{stock.Available, stock.Reserved, stock.InTransit, stock.Delivered} {
		if qty < 0 || qty > left {
			return repository.ErrConflict
		}
		left -= qty
	}
	if left != 0 {
		return repository.ErrConflict
	}

	before := stock
	tx.oldStock = &before
	stock.Available += m.InitialQty
	stock.Reserved -= m.InitialQty
	tx.newStock = &stock
	b.MissionID, b.Status = "", domain.Available
	b.ByStatusPK, b.ByStatusSK = pk+"#"+b.Status, b.ItemType+"#"+b.BundleID
	advance(&b.Versioned, tx.now)
	advance(&stock.Versioned, tx.now)
	tx.writes = append(tx.writes, replace(bk, b, b.Version-1), replace(ak, stock, stock.Version-1))
	if m.OwnerIndexed {
		tx.writes = append(tx.writes, repository.ReleaseOwner(tx.scope, *m))
	}
	m.Status, m.ExpiresAt, m.Stops = domain.Cancelled, "", []domain.Stop{}
	return nil
}

func validTransit(m domain.Mission) bool {
	if m.Status != domain.InTransit || m.PlanVersion < 1 || m.RemainingCargo <= 0 ||
		m.InitialQty < m.RemainingCargo || m.DeliveredQty < 0 || m.ReturnedQty < 0 ||
		m.InitialQty-m.RemainingCargo-m.DeliveredQty != m.ReturnedQty ||
		m.UnassignedQty < 0 || m.UnassignedQty > m.RemainingCargo || len(m.Stops) > domain.MaxOutstandingStops {
		return false
	}
	left := m.RemainingCargo - m.UnassignedQty
	for i, s := range m.Stops {
		if !domain.ValidID(s.ShelterID) || !domain.ValidID(s.StopID) || stopIndex(m, s.ShelterID) != i ||
			s.RemainingQty <= 0 || s.RemainingQty > left || s.DeliveredQty < 0 {
			return false
		}
		left -= s.RemainingQty
	}
	return left == 0
}

func stopIndex(m domain.Mission, id string) int {
	return slices.IndexFunc(m.Stops, func(s domain.Stop) bool { return s.ShelterID == id })
}

func (tx *change) reduce(id string, qty int64) {
	i := stopIndex(tx.m, id)
	tx.m.Stops[i].RemainingQty -= qty
	if tx.m.Stops[i].RemainingQty == 0 {
		tx.m.Stops = slices.Delete(tx.m.Stops, i, i+1)
	}
	tx.m.UnassignedQty += qty
}

func (tx *change) commitment(k repository.Key, c domain.Commitment, qty int64) {
	c.RemainingQty, c.PlanVersion = qty, tx.m.PlanVersion
	var write repository.Write
	switch {
	case qty == 0:
		write = repository.Write{Key: k, Action: repository.Delete, Version: c.Version}
	case c.Version == 0:
		c.MissionID = tx.m.MissionID
		c.CreatedAt = tx.now
		advance(&c.Versioned, tx.now)
		write = create(k, c)
	default:
		advance(&c.Versioned, tx.now)
		write = replace(k, c, c.Version-1)
	}
	tx.writes = append(tx.writes, write)
}

func key(table repository.Table, pk, sk string) repository.Key {
	return repository.Key{Table: table, PK: pk, SK: sk}
}

func check(k repository.Key, version int64) repository.Write {
	return repository.Write{Key: k, Action: repository.Check, Version: version}
}

func replace(k repository.Key, value any, version int64) repository.Write {
	return repository.Write{Key: k, Action: repository.Replace, Value: value, Version: version}
}

func create(k repository.Key, value any) repository.Write {
	return repository.Write{Key: k, Action: repository.Create, Value: value}
}

func advance(v *domain.Versioned, now string) {
	v.Version++
	v.UpdatedAt = now
}
