package browse

import (
	"context"
	"fmt"
	"slices"
	"sort"
	"time"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

type Analytics struct {
	StartDate       string           `json:"startDate,omitempty"`
	EndDate         string           `json:"endDate,omitempty"`
	ItemType        string           `json:"itemType,omitempty"`
	DeliveredQty    int64            `json:"deliveredQty"`
	DeliveredEvents int              `json:"deliveredEvents"`
	ReturnedQty     int64            `json:"returnedQty"`
	ClaimedQty      int64            `json:"claimedQty"`
	CancelledCount  int              `json:"cancelledCount"`
	ExpiredCount    int              `json:"expiredCount"`
	ExceptionCount  int              `json:"exceptionCount"`
	OutstandingNeed int64            `json:"outstandingNeed"`
	CommittedNeed   int64            `json:"committedNeed"`
	UncoveredNeed   int64            `json:"uncoveredNeed"`
	Truncated       bool             `json:"truncated,omitempty"`
	ByItem          []ItemAnalytics  `json:"byItem"`
	ByDate          []DailyAnalytics `json:"byDate"`
}

type ItemAnalytics struct {
	ItemType        string `json:"itemType"`
	DeliveredQty    int64  `json:"deliveredQty"`
	DeliveredEvents int    `json:"deliveredEvents"`
	ReturnedQty     int64  `json:"returnedQty"`
	OutstandingNeed int64  `json:"outstandingNeed"`
	CommittedNeed   int64  `json:"committedNeed"`
	UncoveredNeed   int64  `json:"uncoveredNeed"`
}

type DailyAnalytics struct {
	Date            string `json:"date"`
	DeliveredQty    int64  `json:"deliveredQty"`
	DeliveredEvents int    `json:"deliveredEvents"`
	ReturnedQty     int64  `json:"returnedQty"`
	ClaimedQty      int64  `json:"claimedQty"`
	ExpiredCount    int    `json:"expiredCount"`
	CancelledCount  int    `json:"cancelledCount"`
}

func parseAnalyticsFilters(query map[string]string) (item, startDate, endDate string, err error) {
	item = query["itemType"]
	if !validItem(item) {
		return "", "", "", badQuery("Provide a supported item type.")
	}
	startDate = query["startDate"]
	endDate = query["endDate"]
	for _, value := range []string{startDate, endDate} {
		if value == "" {
			continue
		}
		if len(value) != 10 {
			return "", "", "", badQuery("Use YYYY-MM-DD dates.")
		}
		if _, err := time.Parse("2006-01-02", value); err != nil {
			return "", "", "", badQuery("Use YYYY-MM-DD dates.")
		}
	}
	if startDate != "" && endDate != "" && startDate > endDate {
		return "", "", "", badQuery("Start date must not be after end date.")
	}
	return item, startDate, endDate, nil
}

func visibleShelters(actor domain.Actor, shelters []domain.Shelter) map[string]domain.Shelter {
	byShelter := make(map[string]domain.Shelter, len(shelters))
	for _, shelter := range shelters {
		if actor.User.Role == domain.ShelterManager && !slices.Contains(actor.User.AssignedShelterIDs, shelter.ShelterID) ||
			actor.User.Role == domain.Volunteer && (!shelter.Open || !assigned(actor.User.AssignedShelterIDs, shelter.ShelterID)) {
			continue
		}
		byShelter[shelter.ShelterID] = shelter
	}
	return byShelter
}

func (r Reads) analytics(ctx context.Context, actor domain.Actor, query map[string]string) (Analytics, error) {
	item, startDate, endDate, err := parseAnalyticsFilters(query)
	if err != nil {
		return Analytics{}, err
	}
	shelters, err := readBounded[domain.Shelter](ctx, r.Query, repository.Shelters, actor.Scope, 200)
	if err != nil {
		return Analytics{}, err
	}
	demands, err := readBounded[domain.Demand](ctx, r.Query, repository.Demands, actor.Scope, 400)
	if err != nil {
		return Analytics{}, err
	}
	return r.buildAnalytics(ctx, actor, item, startDate, endDate, visibleShelters(actor, shelters), demands)
}

func (r Reads) buildAnalytics(
	ctx context.Context,
	actor domain.Actor,
	item, startDate, endDate string,
	byShelter map[string]domain.Shelter,
	demands []domain.Demand,
) (Analytics, error) {
	lister, ok := r.Query.(repository.LatestQueryer)
	if !ok {
		return Analytics{}, fmt.Errorf("event lister unavailable")
	}
	out := Analytics{
		StartDate: startDate,
		EndDate:   endDate,
		ItemType:  item,
		ByItem:    []ItemAnalytics{},
		ByDate:    []DailyAnalytics{},
	}
	itemTotals := map[string]*ItemAnalytics{}
	for _, kind := range []string{domain.Blanket, domain.Jacket} {
		if item == "" || item == kind {
			itemTotals[kind] = &ItemAnalytics{ItemType: kind}
		}
	}
	for _, demand := range demands {
		if _, ok := byShelter[demand.ShelterID]; !ok || (item != "" && demand.ItemType != item) {
			continue
		}
		gap := uncovered(demand)
		out.OutstandingNeed += demand.OutstandingNeed
		out.CommittedNeed += demand.Committed
		out.UncoveredNeed += gap
		if bucket := itemTotals[demand.ItemType]; bucket != nil {
			bucket.OutstandingNeed += demand.OutstandingNeed
			bucket.CommittedNeed += demand.Committed
			bucket.UncoveredNeed += gap
		}
	}

	dailyMap := map[string]*DailyAnalytics{}
	dailyFor := func(date string) *DailyAnalytics {
		row := dailyMap[date]
		if row == nil {
			row = &DailyAnalytics{Date: date}
			dailyMap[date] = row
		}
		return row
	}

	missionCache := make(map[string]bool)
	const maxEvents = 2500
	scanned := 0
	next := ""
	// Seek directly to the selected end date in the chronological event key.
	// Later traffic must not consume an older reporting window's event budget.
	if endDate != "" {
		next = endDate + "T~"
	}
	for {
		var records []Event
		continuation, err := lister.QueryLatest(ctx, repository.InventoryEvents, actor.Scope, next, 100, &records)
		if err != nil {
			return Analytics{}, err
		}
		if err := r.eventAccess(ctx, actor, records, missionCache); err != nil {
			return Analytics{}, err
		}
		pastStart := false
		for _, event := range records {
			scanned++
			if scanned > maxEvents {
				out.Truncated = true
				break
			}
			day := eventDate(event.CreatedAt)
			if startDate != "" && day != "" && day < startDate {
				pastStart = true
				break
			}
			if endDate != "" && day != "" && day > endDate {
				continue
			}
			if item != "" && event.ItemType != item {
				continue
			}
			if !eventVisible(actor, event, missionCache) {
				continue
			}
			accumulateAnalyticsEvent(&out, itemTotals[event.ItemType], dailyFor, day, event)
		}
		if pastStart || out.Truncated || continuation == "" {
			break
		}
		if continuation == next {
			out.Truncated = true
			break
		}
		next = continuation
	}

	for _, kind := range []string{domain.Blanket, domain.Jacket} {
		if row := itemTotals[kind]; row != nil {
			out.ByItem = append(out.ByItem, *row)
		}
	}
	dates := make([]string, 0, len(dailyMap))
	for date := range dailyMap {
		dates = append(dates, date)
	}
	sort.Slice(dates, func(i, j int) bool { return dates[i] > dates[j] })
	for _, date := range dates {
		out.ByDate = append(out.ByDate, *dailyMap[date])
	}
	return out, nil
}

func eventDate(createdAt string) string {
	if len(createdAt) < 10 {
		return ""
	}
	day := createdAt[:10]
	if _, err := time.Parse("2006-01-02", day); err != nil {
		return ""
	}
	return day
}

func accumulateAnalyticsEvent(
	out *Analytics,
	itemRow *ItemAnalytics,
	dailyFor func(string) *DailyAnalytics,
	day string,
	event Event,
) {
	touchDay := func() *DailyAnalytics {
		if day == "" {
			return &DailyAnalytics{}
		}
		return dailyFor(day)
	}
	switch event.Action {
	case "RECEIPT_CONFIRMED", "RECEIPT_RESOLVED":
		if event.Quantity <= 0 {
			return
		}
		out.DeliveredQty += event.Quantity
		out.DeliveredEvents++
		if itemRow != nil {
			itemRow.DeliveredQty += event.Quantity
			itemRow.DeliveredEvents++
		}
		d := touchDay()
		d.DeliveredQty += event.Quantity
		d.DeliveredEvents++
	case "CARGO_RETURNED":
		if event.Quantity <= 0 {
			return
		}
		out.ReturnedQty += event.Quantity
		if itemRow != nil {
			itemRow.ReturnedQty += event.Quantity
		}
		d := touchDay()
		d.ReturnedQty += event.Quantity
	case "CLAIM":
		if event.Quantity <= 0 {
			return
		}
		out.ClaimedQty += event.Quantity
		d := touchDay()
		d.ClaimedQty += event.Quantity
	case "CANCEL", "RECONCILE_CANCEL":
		out.CancelledCount++
		touchDay().CancelledCount++
	case "EXPIRE_RESERVATION":
		out.ExpiredCount++
		touchDay().ExpiredCount++
	case "EXCEPTION_RECORDED":
		out.ExceptionCount++
	}
}
