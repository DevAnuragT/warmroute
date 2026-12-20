package browse

import (
	"context"
	"slices"
	"strings"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

func missionOrder(m domain.Mission) string { return m.UpdatedAt + "#" + m.MissionID }

// Each index uses the same unique sort key. Merge only the overlap of the
// fetched ranges, then resume all partitions strictly below the last key
// examined. This remains valid if a boundary row moves to another status.
func (r Reads) indexedWindow(ctx context.Context, index repository.MissionIndex, actor domain.Actor, before string, query map[string]string, limit int) ([]domain.Mission, string, error) {
	status, bucket := query["status"], query["bucket"]
	buckets := []string{domain.Reserved, domain.InTransit}
	volunteer := ""
	switch {
	case bucket == "active":
	case actor.User.Role == domain.Volunteer:
		volunteer = actor.User.UserID
		buckets = []string{""}
	case status == domain.Completed && actor.User.Role == domain.ShelterManager:
		// A manager can have finished while other stops remain in transit.
		buckets = []string{domain.InTransit, domain.Completed}
	case status != "":
		buckets = []string{status}
	case bucket == "history":
		buckets = []string{domain.Completed, domain.Cancelled}
		if actor.User.Role == domain.ShelterManager {
			buckets = append(buckets, domain.InTransit)
		}
	default:
		buckets = append(buckets, domain.Completed, domain.Cancelled)
	}
	var candidates []domain.Mission
	cutoff := ""
	for _, bucket := range buckets {
		rows, next, err := index.MissionCandidates(ctx, actor.Scope, volunteer, bucket, before, int32(limit))
		if err != nil {
			return nil, "", err
		}
		cutoff = max(cutoff, next)
		candidates = append(candidates, rows...)
	}
	slices.SortFunc(candidates, func(a, b domain.Mission) int { return strings.Compare(missionOrder(b), missionOrder(a)) })
	if len(candidates) > limit {
		cutoff = max(cutoff, missionOrder(candidates[limit-1]))
		candidates = candidates[:limit]
	}
	ids := make([]string, 0, len(candidates))
	for _, m := range candidates {
		if missionOrder(m) < cutoff {
			break
		}
		// Avoid fetching unrelated base records. Old deliveries without a
		// projection may still belong to an assigned shelter.
		if canReadMission(actor, m) || actor.User.Role == domain.ShelterManager && bucket != "active" && m.DeliveredQty > 0 && len(m.ConfirmedDeliveries) == 0 {
			ids = append(ids, m.MissionID)
		}
	}
	current, err := repository.ReadMissions(ctx, r.Store, actor.Scope, ids)
	if err != nil {
		return nil, "", err
	}
	var result []domain.Mission
	for _, candidate := range candidates {
		m, ok := current[candidate.MissionID]
		if !ok || m.Version != candidate.Version || missionOrder(m) != missionOrder(candidate) {
			continue
		}
		result = append(result, m)
		delete(current, m.MissionID)
	}
	return result, cutoff, nil
}

// missionPage returns scoped projections and a raw continuation key. Active dashboard reads never query
// archive status partitions. The fallback supports stores without GSIs.
func (r Reads) missionPage(ctx context.Context, actor domain.Actor, page pageRequest, query map[string]string) (Page[domain.Mission], error) {
	result := Page[domain.Mission]{Items: make([]domain.Mission, 0, page.limit)}
	cursor := page.after
	status, bucket := query["status"], query["bucket"]
	index, indexed := r.Query.(repository.MissionIndex)
	for range 10 {
		var rows []domain.Mission
		var next string
		var err error
		if indexed {
			rows, next, err = r.indexedWindow(ctx, index, actor, cursor, query, min(100, max(25, page.limit+1)))
		} else {
			next, err = r.Query.QueryPage(ctx, repository.Missions, actor.Scope, cursor, int32(page.limit-len(result.Items)), &rows)
		}
		if err != nil {
			return Page[domain.Mission]{}, err
		}
		for _, m := range rows {
			if query["itemType"] != "" && query["itemType"] != m.ItemType || query["pointId"] != "" && query["pointId"] != m.PointID {
				continue
			}
			if bucket != "active" && (canReadMission(actor, m) || actor.User.Role == domain.ShelterManager) {
				if err := repository.RestoreDeliveries(ctx, r.Query, actor.Scope, &m); err != nil {
					return Page[domain.Mission]{}, err
				}
			}
			if !canReadMission(actor, m) {
				continue
			}
			view := m.For(actor)
			isActive := view.Status == domain.Reserved || view.Status == domain.InTransit
			if bucket == "active" && !isActive || bucket == "history" && isActive ||
				query["exceptions"] == "true" && !hasException(view) ||
				status != "" && view.Status != status ||
				query["shelterId"] != "" && !hasStop(view, query["shelterId"]) {
				continue
			}
			if len(result.Items) == page.limit {
				result.NextCursor = missionOrder(result.Items[len(result.Items)-1])
				return result, nil
			}
			result.Items = append(result.Items, view)
		}
		cursor = next
		if cursor == "" || len(result.Items) == page.limit {
			break
		}
	}
	result.NextCursor = cursor
	return result, nil
}

func hasException(m domain.Mission) bool {
	return m.Exception != nil || m.UnassignedQty > 0 || slices.ContainsFunc(m.PendingReceipts, func(receipt domain.PendingReceipt) bool { return receipt.PlanVersion != m.PlanVersion })
}
