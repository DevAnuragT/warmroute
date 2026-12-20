package custody

import (
	"context"
	"crypto/rand"
	"errors"
	"slices"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

func cargoBalanced(m domain.Mission) bool {
	if m.InitialQty <= 0 || m.RemainingCargo < 0 || m.RemainingCargo > m.InitialQty || m.DeliveredQty < 0 || m.ReturnedQty < 0 ||
		m.InitialQty-m.RemainingCargo-m.DeliveredQty != m.ReturnedQty || m.UnassignedQty < 0 || m.UnassignedQty > m.RemainingCargo ||
		len(m.Stops) > domain.MaxOutstandingStops || len(m.PendingReceipts) > domain.MaxOutstandingStops ||
		!domain.ValidID(m.PointID) || !domain.ValidID(m.BundleID) || !domain.ValidID(m.BatchID) ||
		!domain.ValidID(m.ItemType) || m.PlanVersion < 1 || m.Version < 1 {
		return false
	}
	left := m.RemainingCargo - m.UnassignedQty
	stops, shelters := map[string]bool{}, map[string]bool{}
	for _, stop := range m.Stops {
		if !domain.ValidID(stop.StopID) || !domain.ValidID(stop.ShelterID) || stops[stop.StopID] || shelters[stop.ShelterID] ||
			stop.RemainingQty <= 0 || stop.RemainingQty > left || stop.DeliveredQty < 0 || stop.DeliveredQty > m.DeliveredQty {
			return false
		}
		stops[stop.StopID], shelters[stop.ShelterID] = true, true
		left -= stop.RemainingQty
	}
	return left == 0
}

func (tx *receiptTx) receive(ctx context.Context, qty int64, resolve bool) error {
	m := &tx.after
	r := tx.receipt
	ref := domain.PendingReceipt{ReceiptID: r.ReceiptID, StopID: r.StopID, ShelterID: r.ShelterID, PlanVersion: r.PlanVersion}
	idx := slices.Index(m.PendingReceipts, ref)
	if idx < 0 || r.Status != domain.Pending || r.ActualQty != nil || r.ProposedQty < 1 {
		return conflict("RECEIPT_CLOSED", "This receipt is no longer pending.")
	}
	if qty > m.RemainingCargo || !resolve && qty > r.ProposedQty {
		return mutation.Invalid()
	}
	m.PendingReceipts = slices.Delete(m.PendingReceipts, idx, idx+1)
	if qty == m.RemainingCargo && len(m.PendingReceipts) > 0 {
		return outstandingReceipt()
	}

	r.Status = "CONFIRMED"
	if resolve {
		r.Status = "RESOLVED"
		if qty > 0 {
			m.PlanVersion++
		}
	}
	r.ActualQty, r.UpdatedAt = &qty, tx.now
	r.Version++
	tx.next.Receipt = &r
	if query, ok := tx.store.(repository.Queryer); ok {
		if err := repository.RestoreDeliveries(ctx, query, tx.actor.Scope, m); err != nil {
			return err
		}
	}
	m.ConfirmedDeliveries = slices.Clone(m.ConfirmedDeliveries)
	m.AddDelivery(r.ShelterID, qty)
	tx.writes = append(tx.writes, replace(tx.receiptKey(r.ReceiptID), r.Version-1, r))
	if qty == 0 {
		return nil
	}

	// A reroute may have replaced the original stop, or removed it entirely.
	// Debit the current allocation for the receiving shelter first.
	stop := domain.Stop{ShelterID: r.ShelterID}
	i := slices.IndexFunc(m.Stops, func(s domain.Stop) bool { return s.ShelterID == r.ShelterID })
	if i >= 0 {
		stop = m.Stops[i]
	}
	if !resolve && (stop.StopID != r.StopID || stop.RemainingQty < qty) {
		return stalePlan(m.PlanVersion)
	}
	released := min(stop.RemainingQty, qty)
	if err := tx.changeDemand(ctx, stop, released, qty, !resolve); err != nil {
		return err
	}
	if i >= 0 {
		m.Stops[i].RemainingQty -= released
		m.Stops[i].DeliveredQty += qty
	}

	// Only a coordinator's verified physical discrepancy can consume more than
	// the receiving shelter's own allocation. Release other stops in plan order.
	left := qty - released
	fromUnassigned := min(left, m.UnassignedQty)
	left -= fromUnassigned
	m.UnassignedQty -= fromUnassigned
	for j, other := range m.Stops {
		if left == 0 {
			break
		}
		if i == j {
			continue
		}
		take := min(left, other.RemainingQty)
		if err := tx.changeDemand(ctx, other, take, 0, false); err != nil {
			return err
		}
		m.Stops[j].RemainingQty -= take
		left -= take
	}
	if left != 0 {
		return repository.ErrConflict
	}
	return tx.moveStock(ctx, qty, false)
}

func (tx *receiptTx) returnCargo(ctx context.Context, r physicalReturn) error {
	m := &tx.after
	if len(m.PendingReceipts) > 0 {
		return outstandingReceipt()
	}
	if r.Quantity > m.RemainingCargo || *r.UnassignedQty > m.UnassignedQty {
		return mutation.Invalid()
	}
	m.PlanVersion++
	m.UnassignedQty -= *r.UnassignedQty
	for _, part := range r.Stops {
		i := slices.IndexFunc(m.Stops, func(s domain.Stop) bool { return s.StopID == part.StopID })
		if i < 0 || m.Stops[i].RemainingQty < part.Quantity {
			return mutation.Invalid()
		}
		if err := tx.changeDemand(ctx, m.Stops[i], part.Quantity, 0, false); err != nil {
			return err
		}
		m.Stops[i].RemainingQty -= part.Quantity
	}
	return tx.moveStock(ctx, r.Quantity, true)
}

// changeDemand handles one shelter once per transaction. A proposal checks the
// same rows as confirmation but releases no commitments and moves no stock.
func (tx *receiptTx) changeDemand(ctx context.Context, stop domain.Stop, release, delivered int64, planned bool) error {
	scope, m := tx.actor.Scope, tx.before
	dk := repository.Key{Table: repository.Demands, PK: scope, SK: stop.ShelterID + "#" + m.ItemType}
	var d domain.Demand
	if err := tx.store.Get(ctx, dk, &d); err != nil {
		return err
	}
	if d.Version < 1 || d.ShelterID != stop.ShelterID || d.ItemType != m.ItemType || d.OutstandingNeed < 0 ||
		d.Committed < stop.RemainingQty || release > stop.RemainingQty {
		return repository.ErrConflict
	}
	if planned {
		sk := repository.Key{Table: repository.Shelters, PK: scope, SK: stop.ShelterID}
		var shelter domain.Shelter
		if err := tx.store.Get(ctx, sk, &shelter); err != nil {
			return err
		}
		if !shelter.Open || shelter.ShelterID != stop.ShelterID || shelter.Version < 1 ||
			d.ReconcileStatus != domain.Ready || d.Committed > d.OutstandingNeed || delivered > d.OutstandingNeed {
			return conflict("DEMAND_CHANGED", "Review the shelter's demand. Report any completed handover for reconciliation.")
		}
		tx.writes = append(tx.writes, check(sk, shelter.Version))
	}
	if stop.RemainingQty > 0 {
		ck := repository.Key{Table: repository.Commitments, PK: scope + "#" + dk.SK, SK: m.MissionID}
		var c domain.Commitment
		if err := tx.store.Get(ctx, ck, &c); err != nil {
			if errors.Is(err, repository.ErrNotFound) {
				return repository.ErrConflict
			}
			return err
		}
		if c.Version < 1 || c.MissionID != m.MissionID || c.PlanVersion < 1 || c.PlanVersion > m.PlanVersion || c.RemainingQty != stop.RemainingQty {
			return repository.ErrConflict
		}
		switch {
		case release == 0:
			tx.writes = append(tx.writes, check(ck, c.Version))
		case release == c.RemainingQty:
			tx.writes = append(tx.writes, repository.Write{Key: ck, Action: repository.Delete, Version: c.Version})
		default:
			c.RemainingQty -= release
			c.PlanVersion, c.UpdatedAt = tx.after.PlanVersion, tx.now
			c.Version++
			tx.writes = append(tx.writes, replace(ck, c.Version-1, c))
		}
	}
	if delivered == 0 && release == 0 {
		tx.writes = append(tx.writes, check(dk, d.Version))
		return nil
	}
	d.Committed -= release
	d.OutstandingNeed = max(0, d.OutstandingNeed-delivered)
	if !planned && delivered > 0 && d.Committed > 0 {
		d.NeedRevision++
		d.ReconcileStatus = domain.Pending
	}
	d.Version++
	d.UpdatedAt = tx.now
	tx.writes = append(tx.writes, replace(dk, d.Version-1, d))
	return nil
}

func (tx *receiptTx) moveStock(ctx context.Context, qty int64, returned bool) error {
	m := &tx.after
	pk := tx.actor.Scope + "#" + m.PointID
	bk := repository.Key{Table: repository.Batches, PK: pk, SK: m.BatchID}
	uk := repository.Key{Table: repository.Bundles, PK: pk, SK: m.BundleID}
	var batch domain.Batch
	var bundle domain.Bundle
	if err := tx.store.Get(ctx, bk, &batch); err != nil {
		return err
	}
	if err := tx.store.Get(ctx, uk, &bundle); err != nil {
		return err
	}
	if !batch.Conserved() || batch.Version < 1 || batch.BatchID != m.BatchID || batch.PointID != m.PointID ||
		batch.ItemType != m.ItemType || batch.InTransit < m.RemainingCargo || bundle.Version < 1 ||
		bundle.BundleID != m.BundleID || bundle.BatchID != m.BatchID || bundle.PointID != m.PointID ||
		bundle.ItemType != m.ItemType || bundle.MissionID != m.MissionID || bundle.Quantity != m.InitialQty || bundle.Status != domain.InTransit {
		return repository.ErrConflict
	}
	old := batch
	m.Stops = slices.DeleteFunc(m.Stops, func(s domain.Stop) bool { return s.RemainingQty == 0 })
	m.RemainingCargo -= qty
	batch.InTransit -= qty
	batch.Version++
	batch.UpdatedAt = tx.now
	if returned {
		m.ReturnedQty += qty
		batch.Available += qty
		newBundle := domain.Bundle{
			Versioned: domain.Versioned{Version: 1, CreatedAt: tx.now, UpdatedAt: tx.now},
			BundleID:  rand.Text(), BatchID: m.BatchID, PointID: m.PointID, ItemType: m.ItemType, Status: domain.Available, Quantity: qty,
		}
		newBundle.ByStatusPK, newBundle.ByStatusSK = pk+"#"+domain.Available, m.ItemType+"#"+newBundle.BundleID
		key := repository.Key{Table: repository.Bundles, PK: pk, SK: newBundle.BundleID}
		tx.writes = append(tx.writes, repository.Write{Key: key, Action: repository.Create, Value: newBundle})
		newBundle.ByStatusPK, newBundle.ByStatusSK = "", ""
		tx.next.Bundle = &newBundle
	} else {
		m.DeliveredQty += qty
		batch.Delivered += qty
	}
	tx.previous.Batch, tx.next.Batch = &old, &batch
	tx.writes = append(tx.writes, replace(bk, old.Version, batch))
	if m.RemainingCargo == 0 {
		m.Status = domain.Completed
		if m.OwnerIndexed {
			tx.writes = append(tx.writes, repository.ReleaseOwner(tx.actor.Scope, *m))
		}
		bundle.Status, bundle.UpdatedAt = domain.Completed, tx.now
		bundle.ByStatusPK = pk + "#" + domain.Completed
		bundle.Version++
		tx.writes = append(tx.writes, replace(uk, bundle.Version-1, bundle))
	} else {
		tx.writes = append(tx.writes, check(uk, bundle.Version))
	}
	return nil
}
