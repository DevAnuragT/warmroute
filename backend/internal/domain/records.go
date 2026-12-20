package domain

import "time"

const (
	Volunteer      = "VOLUNTEER"
	Coordinator    = "COORDINATOR"
	ShelterManager = "SHELTER_MANAGER"
	Blanket        = "BLANKET"
	Jacket         = "JACKET"
	Available      = "AVAILABLE"
	Reserved       = "RESERVED"
	InTransit      = "IN_TRANSIT"
	Completed      = "COMPLETED"
	Cancelled      = "CANCELLED"
	Ready          = "READY"
	Pending        = "PENDING"
	SortTimeLayout = "2006-01-02T15:04:05.000000000Z"
)

func SortTime(t time.Time) string {
	return t.UTC().Format(SortTimeLayout)
}

type Versioned struct {
	Version   int64  `json:"version"`
	CreatedAt string `json:"createdAt"`
	UpdatedAt string `json:"updatedAt"`
}

type User struct {
	Versioned
	UserID             string   `json:"userId"`
	CognitoSub         string   `json:"cognitoSub"`
	Name               string   `json:"name"`
	Role               string   `json:"role"`
	Active             bool     `json:"active"`
	LabEnabled         bool     `json:"labEnabled,omitempty"`
	AssignedShelterIDs []string `json:"assignedShelterIds"`
	AssignedPointIDs   []string `json:"assignedPointIds"`
}

type Actor struct {
	Scope string
	User  User
}

type Point struct {
	Versioned
	PointID string   `json:"pointId"`
	Name    string   `json:"name"`
	Address string   `json:"address"`
	Lat     *float64 `json:"lat,omitempty"`
	Lng     *float64 `json:"lng,omitempty"`
	Hours   string   `json:"hours"`
	Open    bool     `json:"open"`
}

type Shelter struct {
	Versioned
	ShelterID string   `json:"shelterId"`
	Name      string   `json:"name"`
	Address   string   `json:"address"`
	Lat       *float64 `json:"lat,omitempty"`
	Lng       *float64 `json:"lng,omitempty"`
	Contact   string   `json:"contact"`
	Open      bool     `json:"open"`
	Occupancy *int64   `json:"occupancy,omitempty"`
}

type Batch struct {
	Versioned
	BatchID    string `json:"batchId"`
	PointID    string `json:"pointId"`
	ItemType   string `json:"itemType"`
	DonatedQty int64  `json:"donatedQty"`
	Available  int64  `json:"available"`
	Reserved   int64  `json:"reserved"`
	InTransit  int64  `json:"inTransit"`
	Delivered  int64  `json:"delivered"`
	Notes      string `json:"notes,omitempty"`
}

type Bundle struct {
	Versioned
	BundleID   string `json:"bundleId"`
	PointID    string `json:"pointId"`
	BatchID    string `json:"batchId"`
	ItemType   string `json:"itemType"`
	Quantity   int64  `json:"quantity"`
	Status     string `json:"status"`
	MissionID  string `json:"missionId,omitempty"`
	ByStatusPK string `json:"byStatusPk,omitempty"`
	ByStatusSK string `json:"byStatusSk,omitempty"`
}

type Demand struct {
	Versioned
	ShelterID       string `json:"shelterId"`
	ItemType        string `json:"itemType"`
	OutstandingNeed int64  `json:"outstandingNeed"`
	Committed       int64  `json:"committed"`
	Urgency         string `json:"urgency"`
	Notes           string `json:"notes"`
	NeedRevision    int64  `json:"needRevision"`
	ReconcileStatus string `json:"reconcileStatus"`
}

type Stop struct {
	StopID       string `json:"stopId"`
	ShelterID    string `json:"shelterId"`
	RemainingQty int64  `json:"remainingQty"`
	DeliveredQty int64  `json:"deliveredQty"`
}

const MaxOutstandingStops = 5

type PendingReceipt struct {
	ReceiptID   string `json:"receiptId"`
	StopID      string `json:"stopId"`
	ShelterID   string `json:"shelterId"`
	PlanVersion int64  `json:"planVersion"`
}

type PlanChange struct {
	PreviousVersion       int64  `json:"previousVersion"`
	PreviousStops         []Stop `json:"previousStops"`
	PreviousUnassignedQty int64  `json:"previousUnassignedQty"`
	Reason                string `json:"reason"`
}

type CustodyException struct {
	Type       string `json:"type"`
	Notes      string `json:"notes"`
	ReceiptID  string `json:"receiptId,omitempty"`
	ShelterID  string `json:"shelterId,omitempty"`
	ActualQty  *int64 `json:"actualQty,omitempty"`
	ReportedBy string `json:"reportedBy"`
	ReportedAt string `json:"reportedAt"`
}

// ConfirmedDelivery survives removal of an exhausted or rerouted stop.
// Receipt IDs and per-handover details remain on the paginated receipt ledger.
type ConfirmedDelivery struct {
	ShelterID string `json:"shelterId"`
	Quantity  int64  `json:"quantity"`
}

type Mission struct {
	ConfirmedDeliveries []ConfirmedDelivery `json:"confirmedDeliveries,omitempty"`
	OwnerIndexed        bool                `json:"ownerIndexed,omitempty"`
	Versioned
	MissionID           string            `json:"missionId"`
	VolunteerID         string            `json:"volunteerId"`
	PointID             string            `json:"pointId"`
	BatchID             string            `json:"batchId"`
	BundleID            string            `json:"bundleId"`
	ItemType            string            `json:"itemType"`
	InitialQty          int64             `json:"initialQty"`
	RemainingCargo      int64             `json:"remainingCargo"`
	DeliveredQty        int64             `json:"deliveredQty"`
	ReturnedQty         int64             `json:"returnedQty"`
	Status              string            `json:"status"`
	ExpiresAt           string            `json:"expiresAt,omitempty"`
	PlanVersion         int64             `json:"planVersion"`
	AcknowledgedVersion int64             `json:"acknowledgedVersion"`
	Stops               []Stop            `json:"stops"`
	UnassignedQty       int64             `json:"unassignedQty"`
	PendingReceipts     []PendingReceipt  `json:"pendingReceipts,omitempty"`
	PlanChange          *PlanChange       `json:"planChange,omitempty"`
	Exception           *CustodyException `json:"exception,omitempty"`
	ByVolunteerPK       string            `json:"byVolunteerPk,omitempty"`
	ByVolunteerSK       string            `json:"byVolunteerSk,omitempty"`
	ByStatusPK          string            `json:"byStatusPk,omitempty"`
	ByStatusSK          string            `json:"byStatusSk,omitempty"`
}

type Commitment struct {
	Versioned
	MissionID    string `json:"missionId"`
	RemainingQty int64  `json:"remainingQty"`
	PlanVersion  int64  `json:"planVersion"`
}

type Receipt struct {
	Versioned
	ReceiptID             string `json:"receiptId"`
	StopID                string `json:"stopId"`
	ShelterID             string `json:"shelterId"`
	ProposedQty           int64  `json:"proposedQty"`
	ActualQty             *int64 `json:"actualQty,omitempty"`
	PlanVersion           int64  `json:"planVersion"`
	Status                string `json:"status"`
	Actor                 string `json:"actor"`
	HandoverCodeHash      string `json:"handoverCodeHash,omitempty"`
	HandoverCodeExpiresAt string `json:"handoverCodeExpiresAt,omitempty"`
	HandoverCodeUsed      bool   `json:"handoverCodeUsed,omitempty"`
	VerificationMethod    string `json:"verificationMethod,omitempty"`
}

type InventoryEvent struct {
	EventID       string `json:"eventId"`
	Actor         string `json:"actor"`
	Action        string `json:"action"`
	ItemType      string `json:"itemType"`
	Quantity      int64  `json:"quantity"`
	Before        Batch  `json:"before"`
	After         Batch  `json:"after"`
	BatchID       string `json:"batchId"`
	MissionID     string `json:"missionId"`
	CorrelationID string `json:"correlationId"`
	CreatedAt     string `json:"createdAt"`
}

type IdempotencyResult struct {
	CanonicalPayloadHash string `json:"canonicalPayloadHash"`
	StatusCode           int    `json:"statusCode"`
	Response             string `json:"response"`
	CreatedAt            string `json:"createdAt"`
}

type Problem struct {
	Status         int    `json:"-"`
	Code           string `json:"code"`
	Message        string `json:"message"`
	CorrelationID  string `json:"correlationId"`
	Retryable      bool   `json:"retryable"`
	CurrentVersion int64  `json:"currentVersion,omitempty"`
}

func (p *Problem) Error() string { return p.Code + ": " + p.Message }
