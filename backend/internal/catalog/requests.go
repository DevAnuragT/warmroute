package catalog

import (
	"bytes"
	"encoding/json"
	"io"
	"slices"
	"strings"
	"unicode/utf8"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/service"
)

// A nullable field tracks whether a patch leaves the stored value alone or clears it.
type nullable[T any] struct {
	present bool
	value   *T
}

func (f *nullable[T]) UnmarshalJSON(body []byte) error {
	f.present = true
	return json.Unmarshal(body, &f.value)
}

func (f nullable[T]) MarshalJSON() ([]byte, error) { return json.Marshal(f.value) }
func (f nullable[T]) IsZero() bool                 { return !f.present }

type locationFields struct {
	ID              string            `json:"-"`
	Name            *string           `json:"name,omitempty"`
	Address         *string           `json:"address,omitempty"`
	Lat             nullable[float64] `json:"lat,omitzero"`
	Lng             nullable[float64] `json:"lng,omitzero"`
	Open            *bool             `json:"open,omitempty"`
	ExpectedVersion *int64            `json:"expectedVersion,omitempty"`
}

type pointRequest struct {
	locationFields
	Hours *string `json:"hours,omitempty"`
}

type shelterRequest struct {
	locationFields
	Contact   *string         `json:"contact,omitempty"`
	Occupancy nullable[int64] `json:"occupancy,omitzero"`
}

type demandRequest struct {
	ID                     string          `json:"-"`
	ItemType               string          `json:"itemType"`
	OutstandingNeed        *int64          `json:"outstandingNeed"`
	Urgency                string          `json:"urgency"`
	Notes                  *string         `json:"notes,omitempty"`
	ExpectedVersion        int64           `json:"expectedVersion"`
	Occupancy              nullable[int64] `json:"occupancy,omitzero"`
	ExpectedShelterVersion *int64          `json:"expectedShelterVersion,omitempty"`
}

type donationRequest struct {
	PointID     string  `json:"pointId"`
	ItemType    string  `json:"itemType"`
	Quantity    int64   `json:"quantity"`
	BundleSizes []int64 `json:"bundleSizes"`
	Notes       string  `json:"notes,omitempty"`
}

// Read object keys exactly once to reject duplicates and Go's case-insensitive
// field aliases. Validate null independently of omitted properties.
func readBody(body []byte, dst any, keys ...string) bool {
	if len(body) > 64*1024 || !utf8.Valid(body) {
		return false
	}
	decoder := json.NewDecoder(bytes.NewReader(body))
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return false
	}
	seen := make(map[string]bool, len(keys))
	for decoder.More() {
		token, err := decoder.Token()
		name, ok := token.(string)
		if err != nil || !ok || !slices.Contains(keys, name) || seen[name] {
			return false
		}
		seen[name] = true
		var value json.RawMessage
		if decoder.Decode(&value) != nil {
			return false
		}
		if bytes.Equal(value, []byte("null")) && name != "lat" && name != "lng" && name != "occupancy" {
			return false
		}
	}
	if _, err := decoder.Token(); err != nil {
		return false
	}
	if _, err := decoder.Token(); err != io.EOF {
		return false
	}
	return json.Unmarshal(body, dst) == nil
}

func (f locationFields) valid() bool {
	if f.ID == "" {
		if f.Name == nil || f.Address == nil || f.Open == nil || f.ExpectedVersion != nil {
			return false
		}
	} else if f.ExpectedVersion == nil || *f.ExpectedVersion < 1 {
		return false
	}
	if (f.Name != nil && strings.TrimSpace(*f.Name) == "") ||
		(f.Address != nil && strings.TrimSpace(*f.Address) == "") {
		return false
	}
	if f.Lat.present != f.Lng.present || (f.Lat.value == nil) != (f.Lng.value == nil) {
		return false
	}
	return f.Lat.value == nil ||
		(*f.Lat.value >= -90 && *f.Lat.value <= 90 && *f.Lng.value >= -180 && *f.Lng.value <= 180)
}

func (r demandRequest) valid() bool {
	return validItem(r.ItemType) && r.OutstandingNeed != nil && *r.OutstandingNeed >= 0 &&
		r.ExpectedVersion > 0 && (r.Urgency == "HIGH" || r.Urgency == "MEDIUM" || r.Urgency == "LOW") &&
		r.Occupancy.present == (r.ExpectedShelterVersion != nil) &&
		(r.ExpectedShelterVersion == nil || *r.ExpectedShelterVersion > 0) &&
		(r.Occupancy.value == nil || *r.Occupancy.value >= 0)
}

func (r donationRequest) valid() bool {
	if !service.ValidID(r.PointID) || !validItem(r.ItemType) || r.Quantity < 1 ||
		len(r.BundleSizes) == 0 || len(r.BundleSizes) > 50 {
		return false
	}
	remaining := r.Quantity
	for _, size := range r.BundleSizes {
		if size < 1 || size > remaining {
			return false
		}
		remaining -= size
	}
	return remaining == 0
}

func validItem(item string) bool {
	return item == domain.Blanket || item == domain.Jacket
}
