package lab

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"

	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

type Integrity struct {
	BatchConserved       bool `json:"batchConserved"`
	CargoConserved       bool `json:"cargoConserved"`
	CommitmentsConserved bool `json:"commitmentsConserved"`
}

type Snapshot struct {
	Reference
	Stage         string              `json:"stage"`
	Batch         domain.Batch        `json:"batch"`
	Demands       []browse.DemandView `json:"demands"`
	Mission       *domain.Mission     `json:"mission,omitempty"`
	Events        []browse.Event      `json:"events"`
	Integrity     Integrity           `json:"integrity"`
	RaceVerdict   string              `json:"raceVerdict,omitempty"`
	RaceAttempts  []Attempt           `json:"raceAttempts,omitempty"`
	ReplayMatched *bool               `json:"replayMatched,omitempty"`
}

func (s Service) Get(ctx context.Context, actor domain.Actor, runID string) (Snapshot, error) {
	record, err := s.lookup(ctx, actor, runID)
	if err != nil {
		return Snapshot{}, err
	}
	snapshot, err := s.snapshot(ctx, record)
	if err != nil || snapshot.Mission == nil {
		return snapshot, err
	}
	for _, action := range []string{"RACE", "RETRY_CLAIM"} {
		var saved actionRecord
		err := s.Store.Get(ctx, ownerKey(actor, "LAB_ACTION#"+record.RunID+"#"+action), &saved)
		if errors.Is(err, repository.ErrNotFound) || err == nil && saved.StatusCode == 0 {
			continue
		}
		if err != nil {
			return Snapshot{}, err
		}
		var evidence struct {
			Attempts      []Attempt `json:"attempts"`
			ReplayMatched *bool     `json:"replayMatched"`
		}
		if err := json.Unmarshal([]byte(saved.Response), &evidence); err != nil {
			return Snapshot{}, err
		}
		if action == "RACE" {
			snapshot.RaceAttempts = evidence.Attempts
			snapshot.RaceVerdict = raceVerdict(evidence.Attempts, snapshot)
		} else {
			snapshot.ReplayMatched = evidence.ReplayMatched
		}
	}
	return snapshot, nil
}

func (s Service) snapshot(ctx context.Context, record run) (Snapshot, error) {
	source, ok := s.Store.(repository.Snapshotter)
	if !ok {
		return Snapshot{}, fmt.Errorf("transactional lab reads unavailable")
	}
	for range 3 {
		var bundle domain.Bundle
		bundleKey := repository.Key{Table: repository.Bundles, PK: record.Scope + "#" + seed.PointID, SK: seed.PrimaryBundleID}
		if err := s.Store.Get(ctx, bundleKey, &bundle); err != nil {
			return Snapshot{}, err
		}
		current := Snapshot{Reference: record.Reference, Stage: "READY", Events: []browse.Event{}}
		var demands [2]domain.Demand
		reads := []repository.Read{
			{Key: bundleKey, Dest: &bundle},
			{Key: repository.Key{Table: repository.Batches, PK: record.Scope + "#" + seed.PointID, SK: seed.BatchID}, Dest: &current.Batch},
		}
		shelters := []string{seed.PrimaryShelterID, seed.AlternativeShelterID}
		for i, id := range shelters {
			reads = append(reads, repository.Read{Key: repository.Key{Table: repository.Demands, PK: record.Scope, SK: id + "#" + domain.Blanket}, Dest: &demands[i]})
		}
		var mission domain.Mission
		var commits [2]domain.Commitment
		knownMissionID := bundle.MissionID
		if knownMissionID != "" {
			reads = append(reads, repository.Read{Key: repository.Key{Table: repository.Missions, PK: record.Scope, SK: knownMissionID}, Dest: &mission})
			for i, id := range shelters {
				reads = append(reads, repository.Read{Key: repository.Key{Table: repository.Commitments, PK: record.Scope + "#" + id + "#" + domain.Blanket, SK: knownMissionID}, Dest: &commits[i], Optional: true})
			}
		}
		if err := source.Snapshot(ctx, reads); err != nil {
			if errors.Is(err, repository.ErrConflict) || errors.Is(err, repository.ErrContention) {
				continue
			}
			return Snapshot{}, err
		}
		if bundle.MissionID != knownMissionID {
			continue
		}
		current.Integrity = Integrity{BatchConserved: current.Batch.Conserved(), CargoConserved: true, CommitmentsConserved: true}
		for i, demand := range demands {
			current.Demands = append(current.Demands, browse.DemandView{Demand: demand, UncoveredNeed: max(0, demand.OutstandingNeed-demand.Committed)})
			current.Integrity.CommitmentsConserved = current.Integrity.CommitmentsConserved && demand.Committed == commits[i].RemainingQty
		}
		if knownMissionID != "" {
			project := mission.Public()
			current.Mission = &project
			current.Stage = labStage(mission, demands[0])
			var stopSum int64
			for _, stop := range mission.Stops {
				stopSum += stop.RemainingQty
			}
			if mission.Status == domain.Reserved {
				current.Integrity.CargoConserved = stopSum == mission.InitialQty && mission.RemainingCargo == 0 && mission.UnassignedQty == 0
			} else {
				current.Integrity.CargoConserved = stopSum+mission.UnassignedQty == mission.RemainingCargo &&
					mission.RemainingCargo+mission.DeliveredQty+mission.ReturnedQty == mission.InitialQty
			}
		}
		lister, ok := s.Query.(repository.LatestQueryer)
		if !ok {
			return Snapshot{}, fmt.Errorf("lab audit query unavailable")
		}
		if _, err := lister.QueryLatest(ctx, repository.InventoryEvents, record.Scope, "", 25, &current.Events); err != nil {
			return Snapshot{}, err
		}
		return current, nil
	}
	return Snapshot{}, repository.ErrContention
}

func labStage(m domain.Mission, demand domain.Demand) string {
	switch m.Status {
	case domain.Reserved:
		return "CLAIMED"
	case domain.Completed:
		return "COMPLETE"
	case domain.InTransit:
		if demand.NeedRevision < 2 {
			return "IN_TRANSIT"
		}
		if m.PlanVersion == 1 || demand.ReconcileStatus != domain.Ready {
			return "RECONCILING"
		}
		if m.AcknowledgedVersion != m.PlanVersion {
			return "PLAN_UPDATED"
		}
		return "ACKNOWLEDGED"
	default:
		return "READY"
	}
}

// An accepted action is not proof of exclusivity. Distinguish a broken
// invariant from a race that did not produce enough evidence.
func raceVerdict(attempts []Attempt, snapshot Snapshot) string {
	i := snapshot.Integrity
	if !i.BatchConserved || !i.CargoConserved || !i.CommitmentsConserved {
		return "FAILED"
	}
	wins := 0
	seen := map[string]bool{}
	incomplete := len(attempts) < 2
	for _, a := range attempts {
		if a.Actor == "" || seen[a.Actor] {
			incomplete = true
		}
		seen[a.Actor] = true
		switch {
		case a.StatusCode == 201:
			wins++
			if snapshot.Mission == nil || snapshot.Mission.VolunteerID != a.Actor {
				return "FAILED"
			}
		case a.StatusCode == 409 && a.Code == "BUNDLE_TAKEN":
		default:
			incomplete = true
		}
	}
	if wins > 1 {
		return "FAILED"
	}
	if incomplete || wins != 1 {
		return "INCOMPLETE"
	}
	return "PASSED"
}
