package lab

import (
	"testing"
	"time"
	"warmroute/backend/internal/domain"
)

func TestRaceVerdict(t *testing.T) {
	s := Snapshot{Integrity: Integrity{true, true, true}, Mission: &domain.Mission{VolunteerID: "a"}}
	win := Attempt{Actor: "a", StatusCode: 201}
	conflict := Attempt{Actor: "b", StatusCode: 409, Code: "BUNDLE_TAKEN"}
	for _, tc := range []struct {
		a    []Attempt
		want string
	}{
		{[]Attempt{win, conflict}, "PASSED"},
		{[]Attempt{win, win}, "FAILED"},
		{[]Attempt{win, {Actor: "b", StatusCode: 503}}, "INCOMPLETE"},
		{[]Attempt{win}, "INCOMPLETE"},
		{[]Attempt{conflict, conflict}, "INCOMPLETE"},
	} {
		if got := raceVerdict(tc.a, s); got != tc.want {
			t.Fatal(tc, got)
		}
	}
	s.Integrity.CargoConserved = false
	if raceVerdict([]Attempt{win, conflict}, s) != "FAILED" {
		t.Fatal("cargo violation passed")
	}
}
func TestRollingBudget(t *testing.T) {
	c := runCounter{Starts: []int64{1, 2, 3}}
	c.prune(time.Unix(3602, 0))
	if len(c.Starts) != 1 || c.Starts[0] != 3 {
		t.Fatal(c)
	}
}
