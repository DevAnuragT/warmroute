package reconcile

import (
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"slices"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

type reassignRequest struct {
	MissionID       string `json:"missionId"`
	ShelterID       string `json:"shelterId"`
	Qty             int64  `json:"qty"`
	ExpectedVersion int64  `json:"expectedVersion"`
}

// Require exactly one occurrence of each field. The path supplies missionID.
func (r *reassignRequest) decode(body []byte) bool {
	if len(body) > 65536 {
		return false
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	if t, err := dec.Token(); err != nil || t != json.Delim('{') {
		return false
	}
	fields := map[string]any{"shelterId": &r.ShelterID, "qty": &r.Qty, "expectedVersion": &r.ExpectedVersion}
	for dec.More() {
		name, err := dec.Token()
		k, ok := name.(string)
		if err != nil || !ok || fields[k] == nil || dec.Decode(fields[k]) != nil {
			return false
		}
		delete(fields, k)
	}
	if _, err := dec.Token(); err != nil {
		return false
	}
	_, err := dec.Token()
	return err == io.EOF && len(fields) == 0 && r.Qty > 0 && r.ExpectedVersion > 0 && domain.ValidID(r.ShelterID)
}

func (e Engine) Reassign(ctx context.Context, actor domain.Actor, missionID, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error) {
	if actor.User.Role != domain.Coordinator {
		return domain.IdempotencyResult{}, mutation.Forbidden()
	}
	req := reassignRequest{MissionID: missionID}
	if !domain.ValidID(missionID) || !req.decode(body) {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	runner := mutation.Runner{Store: e.Store}
	return runner.Run(ctx, actor, "REASSIGN", requestID, correlationID, req, func(ctx context.Context, now string) (mutation.Change, error) {
		return e.reassign(ctx, actor, now, req)
	}, func(saved domain.IdempotencyResult) error {
		var m domain.Mission
		if err := json.Unmarshal([]byte(saved.Response), &m); err != nil {
			return err
		}
		if !pointAuthorized(actor, m.PointID) {
			return repository.ErrNotFound
		}
		return nil
	})
}

func pointAuthorized(actor domain.Actor, pointID string) bool {
	return len(actor.User.AssignedPointIDs) == 0 || slices.Contains(actor.User.AssignedPointIDs, pointID)
}

func (e Engine) reassign(ctx context.Context, actor domain.Actor, now string, req reassignRequest) (mutation.Change, error) {
	scope := actor.Scope
	var m domain.Mission
	if err := e.Store.Get(ctx, key(repository.Missions, scope, req.MissionID), &m); err != nil {
		return mutation.Change{}, err
	}
	if !pointAuthorized(actor, m.PointID) {
		return mutation.Change{}, repository.ErrNotFound
	}
	if m.Version != req.ExpectedVersion {
		p := conflict("STALE_VERSION", "Refresh before trying again.")
		p.CurrentVersion = m.Version
		return mutation.Change{}, p
	}
	if m.MissionID != req.MissionID || m.ItemType != domain.Blanket && m.ItemType != domain.Jacket ||
		!validTransit(m) || req.Qty > m.UnassignedQty {
		return mutation.Change{}, conflict("INVALID_TRANSITION", "Only unassigned cargo in transit can be reassigned.")
	}
	tx := newChange(scope, now, m)
	u, err := tx.volunteer(ctx, e.Store)
	if err != nil {
		return mutation.Change{}, err
	}
	if !eligible(u, req.ShelterID) {
		return mutation.Change{}, conflict("INELIGIBLE_VOLUNTEER", "The assigned volunteer cannot serve this shelter.")
	}
	var t target
	if err := e.Store.Get(ctx, key(repository.Shelters, scope, req.ShelterID), &t.shelter); err != nil {
		return mutation.Change{}, err
	}
	if err := e.Store.Get(ctx, key(repository.Demands, scope, req.ShelterID+"#"+m.ItemType), &t.demand); err != nil {
		return mutation.Change{}, err
	}
	if t.shelter.ShelterID != req.ShelterID {
		return mutation.Change{}, repository.ErrConflict
	}
	if err := tx.allocate(ctx, e.Store, t, req.Qty); err != nil {
		return mutation.Change{}, err
	}
	reason := fmt.Sprintf("The coordinator assigned %d units of unassigned cargo to %s.", req.Qty, cmp.Or(t.shelter.Name, req.ShelterID))
	result := tx.finish(req.Qty, reason)
	result.Audit.ShelterID = req.ShelterID
	return result, nil
}

func conflict(code, message string) *domain.Problem {
	return &domain.Problem{Status: 409, Code: code, Message: message}
}
