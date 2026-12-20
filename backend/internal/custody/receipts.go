package custody

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/url"
	"reflect"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

const (
	DefaultHandoverCodeTTL = 15 * time.Minute
	proposeRoute           = "POST /v1/missions/{id}/receipts"
	qrRoute                = "POST /v1/missions/{id}/receipts/{receiptId}/qr"
	confirmRoute           = "POST /v1/missions/{id}/receipts/{receiptId}/confirm"
	exceptionRoute         = "POST /v1/missions/{id}/exceptions"
	resolveRoute           = "POST /v1/missions/{id}/resolve-receipt"
	returnRoute            = "POST /v1/missions/{id}/return"
)

type proposal struct {
	StopID      string `json:"stopId"`
	ProposedQty int64  `json:"proposedQty"`
	PlanVersion int64  `json:"planVersion"`
}

type qrTokenRequest struct{}

type confirmation struct {
	ActualQty    int64  `json:"actualQty"`
	PlanVersion  int64  `json:"planVersion"`
	HandoverCode string `json:"handoverCode,omitempty"`
}

type exception struct {
	Type      string `json:"type"`
	Notes     string `json:"notes"`
	ReceiptID string `json:"receiptId,omitempty"`
	ActualQty *int64 `json:"actualQty,omitempty"`
}

type resolution struct {
	ReceiptID         string `json:"receiptId"`
	ActualQty         *int64 `json:"actualQty"`
	Reason            string `json:"reason"`
	HandoverConfirmed *bool  `json:"handoverConfirmed"`
	ExpectedVersion   int64  `json:"expectedVersion"`
}

type physicalReturn struct {
	Quantity      int64  `json:"quantity"`
	UnassignedQty *int64 `json:"unassignedQty"`
	Stops         []struct {
		StopID   string `json:"stopId"`
		Quantity int64  `json:"quantity"`
	} `json:"stops"`
	ReturnConfirmed bool  `json:"returnConfirmed"`
	ExpectedVersion int64 `json:"expectedVersion"`
}

type receiptRequest struct {
	MissionID string
	ReceiptID string
	Input     any
}

func parseReceipt(role, route string, request *receiptRequest, body []byte) (string, error) {
	if !domain.ValidID(request.MissionID) || len(body) > 64*1024 || !utf8.Valid(body) ||
		(route != confirmRoute && route != qrRoute && request.ReceiptID != "") {
		return "", mutation.Invalid()
	}
	switch route {
	case proposeRoute:
		if role != domain.Volunteer {
			return "", mutation.Forbidden()
		}
		var r proposal
		if !decodeCustodyPayload(body, &r) || !domain.ValidID(r.StopID) || r.ProposedQty <= 0 || r.PlanVersion < 1 {
			return "", mutation.Invalid()
		}
		request.Input = r
		return "RECEIPT_PROPOSED", nil
	case qrRoute:
		if role != domain.Volunteer && role != domain.Coordinator {
			return "", mutation.Forbidden()
		}
		if !domain.ValidID(request.ReceiptID) {
			return "", mutation.Invalid()
		}
		request.Input = qrTokenRequest{}
		return "HANDOVER_QR_ISSUED", nil
	case confirmRoute:
		if role != domain.ShelterManager && role != domain.Coordinator {
			return "", mutation.Forbidden()
		}
		var r confirmation
		if !domain.ValidID(request.ReceiptID) || !decodeCustodyPayload(body, &r) || r.ActualQty <= 0 || r.PlanVersion < 1 || len(r.HandoverCode) > 512 {
			return "", mutation.Invalid()
		}
		request.Input = r
		return "RECEIPT_CONFIRMED", nil
	case exceptionRoute:
		var r exception
		if !decodeCustodyPayload(body, &r) || strings.TrimSpace(r.Notes) == "" ||
			(r.Type != "RETURN_REQUESTED" && r.Type != "RECEIPT_DISCREPANCY" && r.Type != "CUSTODY_DISCREPANCY") ||
			(r.ActualQty != nil && *r.ActualQty < 0) || (r.ReceiptID != "" && !domain.ValidID(r.ReceiptID)) {
			return "", mutation.Invalid()
		}
		request.Input, request.ReceiptID = r, r.ReceiptID
		return "EXCEPTION_RECORDED", nil
	case resolveRoute:
		if role != domain.Coordinator {
			return "", mutation.Forbidden()
		}
		var r resolution
		if !decodeCustodyPayload(body, &r) || !domain.ValidID(r.ReceiptID) || r.ExpectedVersion < 1 || strings.TrimSpace(r.Reason) == "" ||
			r.ActualQty == nil || *r.ActualQty < 0 || r.HandoverConfirmed == nil || *r.HandoverConfirmed != (*r.ActualQty > 0) {
			return "", mutation.Invalid()
		}
		request.Input, request.ReceiptID = r, r.ReceiptID
		return "RECEIPT_RESOLVED", nil
	case returnRoute:
		if role != domain.Coordinator {
			return "", mutation.Forbidden()
		}
		var r physicalReturn
		if !decodeCustodyPayload(body, &r) || !r.ReturnConfirmed || r.Quantity <= 0 || r.ExpectedVersion < 1 || r.Stops == nil ||
			len(r.Stops) > domain.MaxOutstandingStops || r.UnassignedQty == nil || *r.UnassignedQty < 0 || *r.UnassignedQty > r.Quantity {
			return "", mutation.Invalid()
		}
		left := r.Quantity - *r.UnassignedQty
		seen := map[string]bool{}
		for _, part := range r.Stops {
			if !domain.ValidID(part.StopID) || seen[part.StopID] || part.Quantity <= 0 || part.Quantity > left {
				return "", mutation.Invalid()
			}
			seen[part.StopID] = true
			left -= part.Quantity
		}
		if left != 0 {
			return "", mutation.Invalid()
		}
		request.Input = r
		return "CARGO_RETURNED", nil
	default:
		return "", repository.ErrNotFound
	}
}

func (s Service) HandleReceipt(ctx context.Context, actor domain.Actor, route, missionID, receiptID, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error) {
	req := receiptRequest{MissionID: missionID, ReceiptID: receiptID}
	operation, err := parseReceipt(actor.User.Role, route, &req, body)
	if err != nil {
		return domain.IdempotencyResult{}, err
	}
	return (mutation.Runner{Store: s.Store}).Run(ctx, actor, operation, requestID, correlationID, req,
		func(ctx context.Context, now string) (mutation.Change, error) {
			tx, err := s.loadReceipt(ctx, actor, req)
			if err != nil {
				return mutation.Change{}, err
			}
			tx.now = now
			return tx.prepare(ctx, req.Input)
		},
		func(saved domain.IdempotencyResult) error {
			if _, err := s.loadReceipt(ctx, actor, req); err != nil {
				return err
			}
			// An older confirmation may contain a wider view than today's assignments allow.
			if actor.User.Role == domain.ShelterManager && route == confirmRoute {
				var view receiptResult
				if err := json.Unmarshal([]byte(saved.Response), &view); err != nil {
					return err
				}
				if !reflect.DeepEqual(view.Mission, view.Mission.For(actor)) {
					return mutation.Forbidden()
				}
			}
			return nil
		})
}

type receiptTx struct {
	store           repository.Store
	actor           domain.Actor
	now             string
	before, after   domain.Mission
	receipt         domain.Receipt
	writes          []repository.Write
	previous, next  custodySnapshot
	handoverCode    string
	handoverPayload string
}

func (s Service) loadReceipt(ctx context.Context, actor domain.Actor, req receiptRequest) (*receiptTx, error) {
	m, err := s.getMission(ctx, actor.Scope, req.MissionID)
	if err != nil {
		return nil, err
	}
	u := actor.User
	switch u.Role {
	case domain.Volunteer:
		if u.UserID != m.VolunteerID || len(u.AssignedPointIDs) > 0 && !slices.Contains(u.AssignedPointIDs, m.PointID) {
			return nil, repository.ErrNotFound
		}
	case domain.Coordinator:
		if len(u.AssignedPointIDs) > 0 && !slices.Contains(u.AssignedPointIDs, m.PointID) {
			return nil, repository.ErrNotFound
		}
	case domain.ShelterManager:
		if req.ReceiptID == "" {
			view := m.For(actor)
			if len(view.Stops)+len(view.PendingReceipts) == 0 {
				return nil, repository.ErrNotFound
			}
		}
	default:
		return nil, mutation.Forbidden()
	}
	tx := &receiptTx{store: s.Store, actor: actor, before: m, after: m}
	if req.ReceiptID != "" {
		if err = s.Store.Get(ctx, tx.receiptKey(req.ReceiptID), &tx.receipt); err != nil {
			return nil, err
		}
		r := tx.receipt
		if r.ReceiptID != req.ReceiptID || !domain.ValidID(r.ShelterID) || r.Version < 1 ||
			u.Role == domain.ShelterManager && !slices.Contains(u.AssignedShelterIDs, r.ShelterID) {
			return nil, repository.ErrNotFound
		}
		pub := tx.receipt.Public()
		tx.previous.Receipt = &pub
	}
	tx.after.Stops = slices.Clone(m.Stops)
	tx.after.PendingReceipts = slices.Clone(m.PendingReceipts)
	return tx, nil
}

func (tx *receiptTx) receiptKey(id string) repository.Key {
	return repository.Key{Table: repository.Receipts, PK: tx.actor.Scope + "#" + tx.before.MissionID, SK: id}
}

type receiptResult struct {
	Mission         domain.Mission `json:"mission"`
	Receipt         domain.Receipt `json:"receipt"`
	HandoverCode    string         `json:"handoverCode,omitempty"`
	HandoverPayload string         `json:"handoverPayload,omitempty"`
}

type custodySnapshot struct {
	domain.Mission
	Batch             *domain.Batch   `json:"batch,omitempty"`
	Receipt           *domain.Receipt `json:"receipt,omitempty"`
	Bundle            *domain.Bundle  `json:"bundle,omitempty"`
	HandoverConfirmed *bool           `json:"handoverConfirmed,omitempty"`
	ReturnConfirmed   bool            `json:"returnConfirmed,omitempty"`
}

func (tx *receiptTx) prepare(ctx context.Context, input any) (mutation.Change, error) {
	m := tx.before
	if m.Status != domain.InTransit {
		return mutation.Change{}, conflict("INVALID_TRANSITION", "Custody requires an in-transit mission.")
	}
	if !cargoBalanced(m) || m.RemainingCargo <= 0 {
		return mutation.Change{}, repository.ErrConflict
	}
	tx.previous.Mission = m.Public()
	audit := mutation.Audit{MissionID: m.MissionID, BatchID: m.BatchID, ItemType: m.ItemType, ShelterID: tx.receipt.ShelterID, Before: tx.previous}
	status := 200
	var err error
	switch r := input.(type) {
	case exception:
		if tx.actor.User.Role == domain.ShelterManager && r.ReceiptID != "" && tx.receipt.Status != domain.Pending {
			return mutation.Change{}, conflict("RECEIPT_CLOSED", "This receipt is no longer pending.")
		}
		// Publish the newest report on the mission while retaining every
		// report in the audit. Neither record asserts physical custody.
		report := &domain.CustodyException{
			Type: r.Type, Notes: r.Notes, ReceiptID: r.ReceiptID, ShelterID: tx.receipt.ShelterID,
			ActualQty: r.ActualQty, ReportedBy: tx.actor.User.UserID, ReportedAt: tx.now,
		}
		audit.Reason, audit.After, audit.Exception = r.Type, r, report
		next := m
		next.Exception, next.Version, next.UpdatedAt = report, m.Version+1, tx.now
		next.SetIndexes(tx.actor.Scope)
		tx.writes = append(tx.writes, replace(missionKey(tx.actor.Scope, m.MissionID), m.Version, next))
		if r.ReceiptID != "" {
			tx.writes = append(tx.writes, check(tx.receiptKey(r.ReceiptID), tx.receipt.Version))
		}
		return mutation.Change{Status: 201, Response: r, Audit: audit, Writes: tx.writes}, nil
	case proposal:
		status = 201
		err = tx.propose(ctx, r)
	case qrTokenRequest:
		if tx.receipt.Status != domain.Pending || tx.receipt.PlanVersion != m.PlanVersion {
			return mutation.Change{}, conflict("RECEIPT_CLOSED", "This receipt is no longer pending.")
		}
		code, hash, expiresAt, payload, mintErr := mintHandoverToken(m.MissionID, tx.receipt.ReceiptID, m.PlanVersion, tx.now)
		if mintErr != nil {
			return mutation.Change{}, mintErr
		}
		nextReceipt := tx.receipt
		nextReceipt.HandoverCodeHash = hash
		nextReceipt.HandoverCodeExpiresAt = expiresAt
		nextReceipt.HandoverCodeUsed = false
		nextReceipt.Version++
		nextReceipt.UpdatedAt = tx.now
		tx.handoverCode, tx.handoverPayload = code, payload
		pub := nextReceipt.Public()
		tx.next.Receipt = &pub
		tx.next.Mission = m.Public()
		audit.ShelterID, audit.After = nextReceipt.ShelterID, tx.next
		tx.writes = append(tx.writes,
			check(missionKey(tx.actor.Scope, m.MissionID), m.Version),
			replace(tx.receiptKey(nextReceipt.ReceiptID), tx.receipt.Version, nextReceipt),
		)
		return mutation.Change{
			Status: 200,
			Response: receiptResult{
				Mission: m.For(tx.actor), Receipt: pub,
				HandoverCode: code, HandoverPayload: payload,
			},
			Audit:  audit,
			Writes: tx.writes,
		}, nil
	case confirmation:
		if r.PlanVersion != m.PlanVersion || tx.receipt.PlanVersion != m.PlanVersion || m.AcknowledgedVersion != m.PlanVersion {
			return mutation.Change{}, stalePlan(m.PlanVersion)
		}
		reason, verifyErr := tx.verifyHandoverCode(r.HandoverCode)
		if verifyErr != nil {
			return mutation.Change{}, verifyErr
		}
		audit.Reason = reason
		audit.Quantity = r.ActualQty
		err = tx.receive(ctx, r.ActualQty, false)
	case resolution:
		if r.ExpectedVersion != m.Version {
			return mutation.Change{}, stale(m.Version)
		}
		audit.Quantity, audit.Reason = *r.ActualQty, r.Reason
		tx.next.HandoverConfirmed = r.HandoverConfirmed
		err = tx.receive(ctx, *r.ActualQty, true)
	case physicalReturn:
		if r.ExpectedVersion != m.Version {
			return mutation.Change{}, stale(m.Version)
		}
		audit.Quantity, audit.Reason = r.Quantity, "PHYSICAL_RETURN"
		tx.next.ReturnConfirmed = r.ReturnConfirmed
		err = tx.returnCargo(ctx, r)
	}
	if err != nil {
		return mutation.Change{}, err
	}
	after := &tx.after
	if after.Exception != nil {
		_, resolved := input.(resolution)
		_, returned := input.(physicalReturn)
		if after.Status == domain.Completed ||
			resolved && after.Exception.ReceiptID == tx.receipt.ReceiptID ||
			returned && after.Exception.Type == "RETURN_REQUESTED" {
			after.Exception = nil
		}
	}
	if !cargoBalanced(*after) {
		return mutation.Change{}, repository.ErrConflict
	}
	if after.PlanVersion != m.PlanVersion {
		after.RecordPlanChange(m, audit.Reason)
	}
	after.Version++
	after.UpdatedAt = tx.now
	after.SetIndexes(tx.actor.Scope)
	tx.writes = append(tx.writes, replace(missionKey(tx.actor.Scope, m.MissionID), m.Version, *after))
	tx.next.Mission = after.Public()
	audit.Before, audit.After = tx.previous, tx.next
	change := mutation.Change{Status: status, Writes: tx.writes}
	if tx.next.Bundle != nil {
		change.Response = struct {
			Mission domain.Mission `json:"mission"`
			Bundle  domain.Bundle  `json:"bundle"`
		}{after.Public(), *tx.next.Bundle}
	} else {
		pubReceipt := tx.next.Receipt.Public()
		tx.next.Receipt = &pubReceipt
		audit.After = tx.next
		audit.ShelterID = pubReceipt.ShelterID
		change.Response = receiptResult{
			Mission: after.For(tx.actor), Receipt: pubReceipt,
			HandoverCode: tx.handoverCode, HandoverPayload: tx.handoverPayload,
		}
	}
	change.Audit = audit
	return change, nil
}

func (tx *receiptTx) propose(ctx context.Context, r proposal) error {
	m := tx.before
	if r.PlanVersion != m.PlanVersion || m.AcknowledgedVersion != m.PlanVersion {
		return stalePlan(m.PlanVersion)
	}
	i := slices.IndexFunc(m.Stops, func(s domain.Stop) bool { return s.StopID == r.StopID })
	if i < 0 {
		return mutation.Invalid()
	}
	stop := m.Stops[i]
	if ids := tx.actor.User.AssignedShelterIDs; len(ids) > 0 && !slices.Contains(ids, stop.ShelterID) {
		return mutation.Forbidden()
	}
	if r.ProposedQty > stop.RemainingQty {
		return mutation.Invalid()
	}
	if len(m.PendingReceipts) >= domain.MaxOutstandingStops ||
		slices.ContainsFunc(m.PendingReceipts, func(p domain.PendingReceipt) bool {
			return p.ShelterID == stop.ShelterID || p.PlanVersion != m.PlanVersion
		}) {
		return outstandingReceipt()
	}
	if err := tx.changeDemand(ctx, stop, 0, 0, true); err != nil {
		return err
	}
	receipt := domain.Receipt{
		Versioned: domain.Versioned{Version: 1, CreatedAt: tx.now, UpdatedAt: tx.now},
		ReceiptID: rand.Text(), StopID: r.StopID, ShelterID: stop.ShelterID, ProposedQty: r.ProposedQty,
		PlanVersion: r.PlanVersion, Status: domain.Pending, Actor: tx.actor.User.UserID,
	}
	code, hash, expiresAt, payload, err := mintHandoverToken(tx.before.MissionID, receipt.ReceiptID, r.PlanVersion, tx.now)
	if err != nil {
		return err
	}
	receipt.HandoverCodeHash = hash
	receipt.HandoverCodeExpiresAt = expiresAt
	tx.handoverCode, tx.handoverPayload = code, payload
	tx.after.PendingReceipts = append(tx.after.PendingReceipts, domain.PendingReceipt{
		ReceiptID: receipt.ReceiptID, StopID: r.StopID, ShelterID: stop.ShelterID, PlanVersion: r.PlanVersion,
	})
	pub := receipt.Public()
	tx.next.Receipt = &pub
	tx.writes = append(tx.writes, repository.Write{Key: tx.receiptKey(receipt.ReceiptID), Action: repository.Create, Value: receipt})
	return nil
}

func mintHandoverToken(missionID, receiptID string, planVersion int64, now string) (code, hash, expiresAt, payload string, err error) {
	var raw [5]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", "", "", "", err
	}
	code = "WR-" + strings.ToUpper(hex.EncodeToString(raw[:]))
	sum := sha256.Sum256([]byte(code))
	hash = hex.EncodeToString(sum[:])
	parsed, err := time.Parse(domain.SortTimeLayout, now)
	if err != nil {
		parsed = time.Now().UTC()
	}
	expiresAt = domain.SortTime(parsed.UTC().Add(DefaultHandoverCodeTTL))
	payload = fmt.Sprintf(
		"warmroute://handover?missionId=%s&receiptId=%s&planVersion=%d&code=%s",
		url.QueryEscape(missionID),
		url.QueryEscape(receiptID),
		planVersion,
		url.QueryEscape(code),
	)
	return code, hash, expiresAt, payload, nil
}

func (tx *receiptTx) verifyHandoverCode(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		tx.receipt.VerificationMethod = "MANUAL"
		return "MANUAL_FALLBACK", nil
	}
	code := strings.ToUpper(trimmed)
	if strings.HasPrefix(strings.ToLower(trimmed), "warmroute://") {
		parsed, err := url.Parse(trimmed)
		if err != nil {
			return "", conflict("HANDOVER_CODE_INVALID", "The scanned handover QR payload is invalid.")
		}
		q := parsed.Query()
		if qMission := q.Get("missionId"); qMission != "" && qMission != tx.before.MissionID {
			return "", conflict("HANDOVER_CODE_INVALID", "This handover QR belongs to a different mission.")
		}
		if qReceipt := q.Get("receiptId"); qReceipt != "" && qReceipt != tx.receipt.ReceiptID {
			return "", conflict("HANDOVER_CODE_INVALID", "This handover QR belongs to a different receipt.")
		}
		code = strings.ToUpper(strings.TrimSpace(q.Get("code")))
		if code == "" {
			return "", conflict("HANDOVER_CODE_INVALID", "The scanned handover QR payload is missing its code.")
		}
	}
	if tx.receipt.HandoverCodeHash == "" || tx.receipt.HandoverCodeUsed {
		return "", conflict("HANDOVER_CODE_USED", "This handover code has already been used or is unavailable.")
	}
	if tx.receipt.HandoverCodeExpiresAt != "" && tx.now > tx.receipt.HandoverCodeExpiresAt {
		return "", conflict("HANDOVER_CODE_EXPIRED", "This handover QR code has expired. Refresh it or use manual confirmation.")
	}
	sum := sha256.Sum256([]byte(code))
	candidate := hex.EncodeToString(sum[:])
	if subtle.ConstantTimeCompare([]byte(candidate), []byte(tx.receipt.HandoverCodeHash)) != 1 {
		return "", conflict("HANDOVER_CODE_INVALID", "The handover code does not match this receipt.")
	}
	tx.receipt.HandoverCodeUsed = true
	tx.receipt.VerificationMethod = "QR"
	return "QR_VERIFIED", nil
}

func outstandingReceipt() error {
	return conflict("RECEIPT_PENDING", "Review outstanding proposals before proceeding. Do not repeat a handover.")
}
