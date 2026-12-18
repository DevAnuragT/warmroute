package access

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"
	"unicode"

	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/mutation"
	"warmroute/backend/internal/repository"
)

const (
	Pending  = "PENDING"
	Denied   = "DENIED"
	Approved = "APPROVED"
)

type Service struct {
	Store repository.Store
	Query repository.Queryer
	Scope string
}

type Status struct {
	Status string `json:"status"`
}

type Item struct {
	Sub       string `json:"sub"`
	Name      string `json:"name"`
	Email     string `json:"email"`
	Version   int64  `json:"version"`
	CreatedAt string `json:"createdAt"`
}

type record struct {
	Item
	Status    string `json:"status"`
	UpdatedAt string `json:"updatedAt"`
	Kind      string `json:"kind,omitempty"`
	DecidedBy string `json:"decidedBy,omitempty"`
}

type Queue struct {
	Items []Item `json:"items"`
}

type Decision struct {
	Decision  string `json:"decision"`
	Version   int64  `json:"version"`
	ShelterID string `json:"shelterId,omitempty"`
}

func (s Service) key(sub string) repository.Key {
	return repository.Key{Table: repository.Users, PK: s.Scope + "#requests", SK: sub}
}

func (s Service) memberKey(sub string) repository.Key {
	return repository.Key{Table: repository.Users, PK: s.Scope, SK: sub}
}

// Reject controls that can obscure the displayed identity in the review queue.
func unsafeText(value string) bool {
	return strings.ContainsFunc(value, func(r rune) bool {
		return unicode.IsControl(r) || r == '\u061c' || r == '\u200e' || r == '\u200f' ||
			(r >= '\u202a' && r <= '\u202e') || (r >= '\u2066' && r <= '\u2069')
	})
}

const promotionKind = "SHELTER_MANAGER"

func verified(claims map[string]string) (Item, error) {
	sub, name, email := claims["sub"], strings.TrimSpace(claims["name"]), strings.TrimSpace(claims["email"])
	if claims["token_use"] != "id" || claims["email_verified"] != "true" || !auth.ValidSubject(sub) ||
		name == "" || email == "" || len(name) > 512 || len(email) > 320 ||
		unsafeText(claims["name"]) || unsafeText(claims["email"]) {
		return Item{}, &domain.Problem{Status: 401, Code: "UNAUTHENTICATED", Message: "Sign in with your verified email to continue."}
	}
	return Item{Sub: sub, Name: name, Email: email}, nil
}

func activeMember(user domain.User, sub string) bool {
	return user.Active && user.Version > 0 && user.UserID == sub && user.CognitoSub == sub &&
		(user.Role == domain.Volunteer || user.Role == domain.Coordinator || user.Role == domain.ShelterManager)
}

func (s Service) Submit(ctx context.Context, claims map[string]string) (Status, error) {
	identity, err := verified(claims)
	if err != nil {
		return Status{}, err
	}
	sub := identity.Sub
	key := s.key(sub)
	for attempt := 0; attempt < 5; attempt++ {
		var user domain.User
		err := s.Store.Get(ctx, s.memberKey(sub), &user)
		switch {
		case err == nil:
			if activeMember(user, sub) {
				return Status{Approved}, nil
			}
			return Status{Denied}, nil
		case !errors.Is(err, repository.ErrNotFound):
			return Status{}, err
		}

		var request record
		err = s.Store.Get(ctx, key, &request)
		now := domain.SortTime(time.Now())
		action, previous := repository.Create, int64(0)
		switch {
		case err == nil:
			// An approved enrollment with a missing membership is revoked.
			// Only an undecided legacy enrollment can be converted.
			if request.Kind != "" || request.Status != Pending || request.Sub != sub || request.Version < 1 {
				return Status{Denied}, nil
			}
			action, previous = repository.Replace, request.Version
			request.Version++
		case errors.Is(err, repository.ErrNotFound):
			identity.Version, identity.CreatedAt = 1, now
			request = record{Item: identity}
		default:
			return Status{}, err
		}
		request.Status, request.UpdatedAt = Approved, now
		user = domain.User{Versioned: domain.Versioned{Version: 1, CreatedAt: now, UpdatedAt: now},
			UserID: sub, CognitoSub: sub, Name: identity.Name, Role: domain.Volunteer, Active: true,
			AssignedShelterIDs: []string{}, AssignedPointIDs: []string{}}
		err = s.Store.Transact(ctx, []repository.Write{
			{Key: key, Action: action, Version: previous, Value: request},
			{Key: s.memberKey(sub), Action: repository.Create, Value: user},
		})
		if err == nil {
			return Status{Approved}, nil
		}
		if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
			return Status{}, err
		}
	}
	return Status{}, repository.ErrContention
}

func (s Service) SubmitPromotion(ctx context.Context, claims map[string]string) (Status, error) {
	identity, err := verified(claims)
	if err != nil {
		return Status{}, err
	}
	sub := identity.Sub
	key := s.key(sub)
	for attempt := 0; attempt < 5; attempt++ {
		var user domain.User
		if err := s.Store.Get(ctx, s.memberKey(sub), &user); err != nil {
			if errors.Is(err, repository.ErrNotFound) {
				return Status{}, mutation.Forbidden()
			}
			return Status{}, err
		}
		if !activeMember(user, sub) || user.Role != domain.Volunteer {
			return Status{}, mutation.Forbidden()
		}
		var existing record
		err := s.Store.Get(ctx, key, &existing)
		action, previous := repository.Create, int64(0)
		switch {
		case err == nil:
			if existing.Kind == promotionKind {
				return Status{existing.Status}, nil
			}
			action, previous = repository.Replace, existing.Version
		case !errors.Is(err, repository.ErrNotFound):
			return Status{}, err
		}
		now := domain.SortTime(time.Now())
		identity.Version, identity.CreatedAt = previous+1, now
		request := record{Item: identity, Kind: promotionKind, Status: Pending, UpdatedAt: now}
		err = s.Store.Transact(ctx, []repository.Write{
			{Key: key, Action: action, Version: previous, Value: request},
			{Key: s.memberKey(sub), Action: repository.Check, Version: user.Version, GuardRole: domain.Volunteer},
		})
		if err == nil {
			return Status{Pending}, nil
		}
		if !errors.Is(err, repository.ErrConflict) && !errors.Is(err, repository.ErrContention) {
			return Status{}, err
		}
	}
	return Status{}, repository.ErrContention
}

func (s Service) coordinator(actor domain.Actor) bool {
	return actor.Scope == s.Scope && actor.User.Active && actor.User.Role == domain.Coordinator &&
		actor.User.Version > 0 && actor.User.UserID == actor.User.CognitoSub && auth.ValidSubject(actor.User.UserID)
}

func (s Service) List(ctx context.Context, actor domain.Actor) (Queue, error) {
	if !s.coordinator(actor) {
		return Queue{}, mutation.Forbidden()
	}
	result := Queue{Items: []Item{}}
	var cursor string
	for {
		var page []record
		next, err := s.Query.QueryPage(ctx, repository.Users, s.key("").PK, cursor, 100, &page)
		if err != nil {
			return Queue{}, err
		}
		for _, request := range page {
			if request.Kind == promotionKind && request.Status == Pending {
				result.Items = append(result.Items, request.Item)
			}
		}
		if next == "" {
			return result, nil
		}
		cursor = next
	}
}

func (s Service) Decide(ctx context.Context, actor domain.Actor, sub string, input Decision, requestID, correlationID string) (domain.IdempotencyResult, error) {
	if !s.coordinator(actor) {
		return domain.IdempotencyResult{}, mutation.Forbidden()
	}
	if !auth.ValidSubject(sub) || sub == actor.User.UserID || input.Version < 1 ||
		(input.Decision != "APPROVE" && input.Decision != "DENY") ||
		(input.Decision == "APPROVE" && !domain.ValidID(input.ShelterID)) ||
		(input.Decision == "DENY" && input.ShelterID != "") {
		return domain.IdempotencyResult{}, mutation.Invalid()
	}
	payload := struct {
		Sub string
		Decision
	}{sub, input}
	return (mutation.Runner{Store: s.Store, GuardRole: domain.Coordinator}).Run(ctx, actor, "SHELTER_MANAGER_REQUEST_DECISION", requestID, correlationID, payload,
		func(ctx context.Context, now string) (mutation.Change, error) {
			var request record
			key := s.key(sub)
			if err := s.Store.Get(ctx, key, &request); err != nil {
				return mutation.Change{}, err
			}
			if request.Sub != sub || request.Version != input.Version || request.Status != Pending || request.Kind != promotionKind {
				return mutation.Change{}, &domain.Problem{Status: 409, Code: "STALE_VERSION", Message: "This request has changed.", CurrentVersion: request.Version}
			}
			memberKey := s.memberKey(sub)
			var user domain.User
			if err := s.Store.Get(ctx, memberKey, &user); err != nil {
				return mutation.Change{}, err
			}
			if !activeMember(user, sub) || user.Role != domain.Volunteer {
				return mutation.Change{}, &domain.Problem{Status: 409, Code: "MEMBER_CHANGED", Message: "The applicant is no longer an active volunteer."}
			}
			writes := []repository.Write{}
			if input.Decision == "APPROVE" {
				if len(actor.User.AssignedShelterIDs) > 0 && !slices.Contains(actor.User.AssignedShelterIDs, input.ShelterID) {
					return mutation.Change{}, mutation.Forbidden()
				}
				shelterKey := repository.Key{Table: repository.Shelters, PK: s.Scope, SK: input.ShelterID}
				var shelter domain.Shelter
				if err := s.Store.Get(ctx, shelterKey, &shelter); err != nil {
					return mutation.Change{}, err
				}
				if shelter.ShelterID != input.ShelterID || shelter.Version < 1 {
					return mutation.Change{}, mutation.Invalid()
				}
				guard, err := repository.AdvanceMissionGuard(ctx, s.Store, s.Scope, sub)
				if err != nil {
					return mutation.Change{}, err
				}
				// A claim advances the same guard atomically with mission creation.
				// Read it before the consistent partition scan.
				var cursor string
				for {
					var missions []domain.Mission
					next, err := s.Query.QueryPage(ctx, repository.Missions, s.Scope, cursor, 100, &missions)
					if err != nil {
						return mutation.Change{}, err
					}
					for _, mission := range missions {
						if mission.VolunteerID == sub && (mission.Status == domain.Reserved || mission.Status == domain.InTransit) {
							return mutation.Change{}, &domain.Problem{Status: 409, Code: "ACTIVE_MISSIONS", Message: "The volunteer must finish or cancel all active missions before promotion."}
						}
					}
					if next == "" {
						break
					}
					cursor = next
				}
				previous := user.Version
				user.Version++
				user.UpdatedAt, user.Role = now, domain.ShelterManager
				user.AssignedShelterIDs = []string{input.ShelterID}
				user.AssignedPointIDs = []string{}
				writes = append(writes, guard,
					repository.Write{Key: shelterKey, Action: repository.Check, Version: shelter.Version},
					repository.Write{Key: memberKey, Action: repository.Replace, Version: previous, Value: user})
				request.Status = Approved
			} else {
				writes = append(writes, repository.Write{Key: memberKey, Action: repository.Check, Version: user.Version, GuardRole: domain.Volunteer})
				request.Status = Denied
			}
			request.Version++
			request.UpdatedAt, request.DecidedBy = now, actor.User.UserID
			writes = append(writes, repository.Write{Key: key, Action: repository.Replace, Version: input.Version, Value: request})
			return mutation.Change{Writes: writes, Status: 200, Response: Status{request.Status}}, nil
		}, func(domain.IdempotencyResult) error {
			var current domain.User
			if err := s.Store.Get(ctx, s.memberKey(actor.User.UserID), &current); err != nil {
				if errors.Is(err, repository.ErrNotFound) {
					return mutation.Forbidden()
				}
				return err
			}
			if !s.coordinator(domain.Actor{Scope: s.Scope, User: current}) || current.Version != actor.User.Version {
				return mutation.Forbidden()
			}
			return nil
		})
}
