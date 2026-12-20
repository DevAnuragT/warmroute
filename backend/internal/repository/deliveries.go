package repository

import (
	"context"

	"warmroute/backend/internal/domain"
)

// RestoreDeliveries supports missions that predate the embedded projection.
// Read only the mission's receipt ledger, never the workspace event stream.
func RestoreDeliveries(ctx context.Context, query Queryer, scope string, m *domain.Mission) error {
	if m.DeliveredQty == 0 || len(m.ConfirmedDeliveries) > 0 {
		return nil
	}
	for cursor := ""; ; {
		var receipts []domain.Receipt
		next, err := query.QueryPage(ctx, Receipts, scope+"#"+m.MissionID, cursor, 100, &receipts)
		if err != nil {
			return err
		}
		for _, r := range receipts {
			if (r.Status == "CONFIRMED" || r.Status == "RESOLVED") && r.ActualQty != nil && *r.ActualQty >= 0 && domain.ValidID(r.ShelterID) {
				m.AddDelivery(r.ShelterID, *r.ActualQty)
			}
		}
		if next == "" {
			return nil
		}
		if next <= cursor {
			return ErrConflict
		}
		cursor = next
	}
}
