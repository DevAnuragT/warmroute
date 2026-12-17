package catalog

import (
	"encoding/json"
	"math"
	"testing"

	"warmroute/backend/internal/domain"
)

func TestShelterPatchFieldsAndCanonicalPayload(t *testing.T) {
	actor := domain.Actor{User: domain.User{Role: domain.Coordinator}}
	const route = "PATCH /v1/shelters/{id}"
	canonical := func(body string) string {
		t.Helper()
		req, _, err := parseWrite(actor, route, "shelter-1", []byte(body))
		if err != nil {
			t.Fatal(err)
		}
		b, err := json.Marshal(req)
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	if left, right := canonical(`{"expectedVersion":1,"occupancy":null,"lat":null,"lng":null}`),
		canonical(`{"lng":null,"lat":null,"occupancy":null,"expectedVersion":1}`); left != right {
		t.Fatalf("equal edits encoded differently: %s and %s", left, right)
	}
	if omitted, clearing := canonical(`{"expectedVersion":1}`),
		canonical(`{"expectedVersion":1,"occupancy":null}`); omitted == clearing {
		t.Fatal("omitting occupancy and clearing occupancy encoded identically")
	}
	for _, body := range []string{
		`{"expectedVersion":1,"expectedVersion":2}`,
		`{"ExpectedVersion":1}`,
		`{"expectedVersion":1,"lat":null}`,
		`{"expectedVersion":1,"lat":1,"lng":null}`,
		`{"expectedVersion":1,"lat":91,"lng":45}`,
		`{"expectedVersion":1,"name":null}`,
		`{"expectedVersion":1,"occupancy":-1}`,
		`{"expectedVersion":1}{}`,
	} {
		if _, _, err := parseWrite(actor, route, "shelter-1", []byte(body)); err == nil {
			t.Errorf("accepted invalid patch %s", body)
		}
	}
}

func TestDonationSplitDoesNotOverflow(t *testing.T) {
	r := donationRequest{PointID: "point-1", ItemType: domain.Blanket, Quantity: math.MaxInt64}
	r.BundleSizes = []int64{math.MaxInt64 - 1, 1}
	if !r.valid() {
		t.Fatal("rejected exact split")
	}
	r.BundleSizes = []int64{math.MaxInt64, math.MaxInt64, 1}
	if r.valid() {
		t.Fatal("accepted overflowing split")
	}
}
