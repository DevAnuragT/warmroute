package domain

import "slices"

func (m *Mission) RecordPlanChange(before Mission, reason string) {
	m.PlanChange = &PlanChange{
		PreviousVersion:       before.PlanVersion,
		PreviousStops:         slices.Clone(before.Stops),
		PreviousUnassignedQty: before.UnassignedQty,
		Reason:                reason,
	}
}

func (r Receipt) Public() Receipt {
	r.HandoverCodeHash = ""
	return r
}

func (m Mission) Public() Mission {
	m.OwnerIndexed = false
	m.ByVolunteerPK, m.ByVolunteerSK, m.ByStatusPK, m.ByStatusSK = "", "", "", ""
	return m
}

func (m *Mission) SetIndexes(scope string) {
	m.ByVolunteerPK, m.ByStatusPK = scope+"#"+m.VolunteerID, scope+"#"+m.Status
	m.ByVolunteerSK = m.UpdatedAt + "#" + m.MissionID
	m.ByStatusSK = m.ByVolunteerSK
}

func (m *Mission) AddDelivery(shelter string, quantity int64) {
	for i := range m.ConfirmedDeliveries {
		if m.ConfirmedDeliveries[i].ShelterID == shelter {
			m.ConfirmedDeliveries[i].Quantity += quantity
			return
		}
	}
	m.ConfirmedDeliveries = append(m.ConfirmedDeliveries, ConfirmedDelivery{ShelterID: shelter, Quantity: quantity})
}

func (mission Mission) For(actor Actor) Mission {
	mission = mission.Public()
	if actor.User.Role != ShelterManager {
		return mission
	}
	// This view exposes allocation and receipt information for assigned shelters.
	mission.Stops = slices.DeleteFunc(slices.Clone(mission.Stops), func(stop Stop) bool {
		return !slices.Contains(actor.User.AssignedShelterIDs, stop.ShelterID)
	})
	mission.PendingReceipts = slices.DeleteFunc(slices.Clone(mission.PendingReceipts), func(receipt PendingReceipt) bool {
		return !slices.Contains(actor.User.AssignedShelterIDs, receipt.ShelterID)
	})
	mission.ConfirmedDeliveries = slices.DeleteFunc(slices.Clone(mission.ConfirmedDeliveries), func(d ConfirmedDelivery) bool {
		return !slices.Contains(actor.User.AssignedShelterIDs, d.ShelterID)
	})
	if len(mission.ConfirmedDeliveries) > 0 && len(mission.Stops)+len(mission.PendingReceipts) == 0 {
		// The manager's participation has ended, even if unrelated stops remain.
		mission.Status = Completed
		mission.Exception = nil
	}
	mission.RemainingCargo, mission.InitialQty, mission.DeliveredQty, mission.ReturnedQty, mission.UnassignedQty = 0, 0, 0, 0, 0
	for _, stop := range mission.Stops {
		mission.RemainingCargo += stop.RemainingQty
		if len(mission.ConfirmedDeliveries) == 0 {
			mission.DeliveredQty += stop.DeliveredQty // Legacy partial handover
		}
	}
	for _, delivery := range mission.ConfirmedDeliveries {
		mission.DeliveredQty += delivery.Quantity
	}
	mission.InitialQty = mission.RemainingCargo + mission.DeliveredQty
	mission.PlanChange = nil
	if mission.Exception != nil && !slices.Contains(actor.User.AssignedShelterIDs, mission.Exception.ShelterID) {
		mission.Exception = nil
	}
	return mission
}
