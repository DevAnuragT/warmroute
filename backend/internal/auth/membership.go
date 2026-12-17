package auth

import (
	"context"
	"errors"
	"regexp"
	"strings"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

var scopePattern = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}#[A-Za-z0-9_-]{1,64}$`)
var subjectPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{1,128}$`)

func ValidScope(scope string) bool     { return scopePattern.MatchString(scope) }
func ValidSubject(subject string) bool { return subjectPattern.MatchString(subject) }

type Membership struct {
	Store repository.Store
	Scope string
}

func (m Membership) Resolve(ctx context.Context, claims map[string]string) (domain.Actor, error) {
	sub := claims["sub"]
	if claims["token_use"] != "access" || !ValidSubject(sub) {
		return domain.Actor{}, &domain.Problem{Status: 401, Code: "UNAUTHENTICATED", Message: "Sign in to continue."}
	}
	var user domain.User
	err := m.Store.Get(ctx, repository.Key{Table: repository.Users, PK: m.Scope, SK: sub}, &user)
	if err != nil && !errors.Is(err, repository.ErrNotFound) {
		return domain.Actor{}, err
	}
	validRole := user.Role == domain.Volunteer || user.Role == domain.Coordinator || user.Role == domain.ShelterManager
	if err != nil || !user.Active || !validRole || user.Version < 1 || user.CognitoSub != sub || user.UserID != sub {
		return domain.Actor{}, &domain.Problem{Status: 403, Code: "ACCESS_NOT_APPROVED", Message: "Your access has not been approved."}
	}
	return domain.Actor{Scope: m.Scope, User: user}, nil
}

type Profile struct {
	UserID             string   `json:"userId"`
	Name               string   `json:"name"`
	Role               string   `json:"role"`
	OrgID              string   `json:"orgId"`
	WorkspaceID        string   `json:"workspaceId"`
	LabEnabled         bool     `json:"labEnabled,omitempty"`
	AssignedShelterIDs []string `json:"assignedShelterIds"`
	AssignedPointIDs   []string `json:"assignedPointIds"`
}

func ProfileFor(actor domain.Actor) Profile {
	org, workspace, _ := strings.Cut(actor.Scope, "#")
	return Profile{
		UserID: actor.User.UserID, Name: actor.User.Name, Role: actor.User.Role,
		OrgID: org, WorkspaceID: workspace, LabEnabled: actor.User.LabEnabled,
		AssignedShelterIDs: append([]string{}, actor.User.AssignedShelterIDs...),
		AssignedPointIDs:   append([]string{}, actor.User.AssignedPointIDs...),
	}
}
