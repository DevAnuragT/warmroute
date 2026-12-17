package catalog

import (
	"context"
	"crypto/rand"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

func (r pointRequest) prepare(ctx context.Context, tx *change) error {
	var before, next domain.Point
	if r.ID != "" {
		if err := tx.store.Get(ctx, row(repository.CollectionPoints, tx.scope, r.ID), &before); err != nil {
			return err
		}
		if before.Version != *r.ExpectedVersion {
			return staleVersion(before.Version)
		}
	}
	next = before
	if r.ID == "" {
		next.PointID = rand.Text()
	} else {
		tx.event.Before = before
	}
	r.apply(&next.Name, &next.Address, &next.Open, &next.Lat, &next.Lng)
	set(&next.Hours, r.Hours)
	tx.advance(&next.Versioned)
	tx.save(row(repository.CollectionPoints, tx.scope, next.PointID), next, before.Version)
	tx.result, tx.event.After, tx.event.PointID = next, next, next.PointID
	tx.status = statusFor(r.ID)
	return nil
}

type shelterAuditState struct {
	Shelter domain.Shelter  `json:"shelter"`
	Demands []domain.Demand `json:"demands,omitempty"`
}

func (r shelterRequest) prepare(ctx context.Context, tx *change) error {
	var before, next shelterAuditState
	if r.ID != "" {
		if err := tx.store.Get(ctx, row(repository.Shelters, tx.scope, r.ID), &before.Shelter); err != nil {
			return err
		}
		if before.Shelter.Version != *r.ExpectedVersion {
			return staleVersion(before.Shelter.Version)
		}
	}
	next.Shelter = before.Shelter
	s := &next.Shelter
	if r.ID == "" {
		s.ShelterID = rand.Text()
	}
	r.apply(&s.Name, &s.Address, &s.Open, &s.Lat, &s.Lng)
	set(&s.Contact, r.Contact)
	if r.Occupancy.present {
		s.Occupancy = r.Occupancy.value
	}
	tx.advance(&s.Versioned)
	tx.save(row(repository.Shelters, tx.scope, s.ShelterID), *s, before.Shelter.Version)
	created, closing := r.ID == "", before.Shelter.Open && !s.Open
	if created || closing {
		for _, item := range []string{domain.Blanket, domain.Jacket} {
			k := row(repository.Demands, tx.scope, s.ShelterID+"#"+item)
			d := domain.Demand{ShelterID: s.ShelterID, ItemType: item, Urgency: "LOW", ReconcileStatus: domain.Ready}
			if closing {
				if err := tx.store.Get(ctx, k, &d); err != nil {
					return err
				}
				before.Demands = append(before.Demands, d)
				d.ReconcileStatus = domain.Pending
			}
			previous := d.Version
			d.OutstandingNeed = 0
			d.NeedRevision++
			tx.advance(&d.Versioned)
			tx.save(k, d, previous)
			next.Demands = append(next.Demands, d)
		}
	}
	if !created {
		tx.event.Before = before
	}
	tx.result, tx.event.After, tx.event.ShelterID = *s, next, s.ShelterID
	tx.status = statusFor(r.ID)
	return nil
}

func (r demandRequest) prepare(ctx context.Context, tx *change) error {
	var shelter domain.Shelter
	shelterKey := row(repository.Shelters, tx.scope, r.ID)
	if err := tx.store.Get(ctx, shelterKey, &shelter); err != nil {
		return err
	}
	if !shelter.Open {
		return problem(409, "CLOSED_SHELTER", "This shelter is closed.")
	}
	var before domain.Demand
	demandKey := row(repository.Demands, tx.scope, r.ID+"#"+r.ItemType)
	if err := tx.store.Get(ctx, demandKey, &before); err != nil {
		return err
	}
	if before.Version != r.ExpectedVersion {
		return staleVersion(before.Version)
	}
	next := before
	next.OutstandingNeed, next.Urgency = *r.OutstandingNeed, r.Urgency
	set(&next.Notes, r.Notes)
	if next.OutstandingNeed < next.Committed {
		next.ReconcileStatus = domain.Pending
	}
	next.NeedRevision++
	tx.advance(&next.Versioned)
	tx.save(demandKey, next, before.Version)
	tx.result, tx.status = next, 200
	tx.event.Before, tx.event.After = before, next
	if r.Occupancy.present {
		if shelter.Version != *r.ExpectedShelterVersion {
			return staleVersion(shelter.Version)
		}
		beforeShelter := shelter
		shelter.Occupancy = r.Occupancy.value
		tx.advance(&shelter.Versioned)
		tx.save(shelterKey, shelter, beforeShelter.Version)
		type auditState struct {
			Demand    domain.Demand `json:"demand"`
			Occupancy *int64        `json:"occupancy"`
		}
		tx.event.Before = auditState{before, beforeShelter.Occupancy}
		tx.event.After = auditState{next, shelter.Occupancy}
	} else {
		tx.writes = append(tx.writes, repository.Write{Key: shelterKey, Action: repository.Check, Version: shelter.Version})
	}
	tx.event.ShelterID, tx.event.ItemType = r.ID, r.ItemType
	tx.event.Quantity = next.OutstandingNeed - before.OutstandingNeed
	return nil
}

type donatedBundle struct {
	domain.Versioned
	BundleID string `json:"bundleId"`
	PointID  string `json:"pointId"`
	BatchID  string `json:"batchId"`
	ItemType string `json:"itemType"`
	Quantity int64  `json:"quantity"`
	Status   string `json:"status"`
}

type donationResult struct {
	Batch   domain.Batch    `json:"batch"`
	Bundles []donatedBundle `json:"bundles"`
}

func (r donationRequest) prepare(ctx context.Context, tx *change) error {
	var point domain.Point
	pointKey := row(repository.CollectionPoints, tx.scope, r.PointID)
	if err := tx.store.Get(ctx, pointKey, &point); err != nil {
		return err
	}
	if !point.Open {
		return problem(409, "CLOSED_POINT", "This collection point is closed.")
	}
	tx.writes = append(tx.writes, repository.Write{Key: pointKey, Action: repository.Check, Version: point.Version})

	pointPK := tx.scope + "#" + r.PointID
	batch := domain.Batch{
		BatchID: rand.Text(), PointID: r.PointID, ItemType: r.ItemType,
		DonatedQty: r.Quantity, Available: r.Quantity, Notes: r.Notes,
	}
	tx.advance(&batch.Versioned)
	tx.save(row(repository.Batches, pointPK, batch.BatchID), batch, 0)
	result := donationResult{Batch: batch, Bundles: make([]donatedBundle, 0, len(r.BundleSizes))}
	for _, size := range r.BundleSizes {
		b := domain.Bundle{
			Versioned: batch.Versioned, BundleID: rand.Text(), PointID: r.PointID,
			BatchID: batch.BatchID, ItemType: r.ItemType, Quantity: size, Status: domain.Available,
			ByStatusPK: pointPK + "#" + domain.Available,
		}
		b.ByStatusSK = r.ItemType + "#" + b.BundleID
		tx.save(row(repository.Bundles, pointPK, b.BundleID), b, 0)
		result.Bundles = append(result.Bundles, donatedBundle{
			Versioned: b.Versioned, BundleID: b.BundleID, PointID: b.PointID,
			BatchID: b.BatchID, ItemType: b.ItemType, Quantity: b.Quantity, Status: b.Status,
		})
	}
	tx.result, tx.status = result, 201
	tx.event.After, tx.event.BatchID = batch, batch.BatchID
	tx.event.PointID, tx.event.ItemType, tx.event.Quantity = r.PointID, r.ItemType, r.Quantity
	return nil
}

func (f locationFields) apply(name, address *string, open *bool, lat, lng **float64) {
	set(name, f.Name)
	set(address, f.Address)
	set(open, f.Open)
	if f.Lat.present {
		*lat, *lng = f.Lat.value, f.Lng.value
	}
}

func set[T any](dst, src *T) {
	if src != nil {
		*dst = *src
	}
}

func statusFor(id string) int {
	if id == "" {
		return 201
	}
	return 200
}

func (tx *change) advance(record *domain.Versioned) {
	if record.Version == 0 {
		record.CreatedAt = tx.now
	}
	record.Version++
	record.UpdatedAt = tx.now
}

func (tx *change) save(key repository.Key, value any, previous int64) {
	action := repository.Replace
	if previous == 0 {
		action = repository.Create
	}
	tx.writes = append(tx.writes, repository.Write{Key: key, Action: action, Value: value, Version: previous})
}
