package service

import (
	"errors"

	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/repository"
)

func failure(correlationID string, err error) (domain.IdempotencyResult, error) {
	var p *domain.Problem
	switch {
	case errors.As(err, &p):
		copy := *p
		p = &copy
	case errors.Is(err, repository.ErrNotFound):
		p = &domain.Problem{Status: 404, Code: "NOT_FOUND", Message: "The requested record was not found."}
	default:
		p = &domain.Problem{Status: 503, Code: "UNAVAILABLE", Retryable: true, Message: "Please retry with the same idempotency key."}
	}
	p.CorrelationID = correlationID
	return domain.IdempotencyResult{}, p
}

func invalid() *domain.Problem {
	return &domain.Problem{Status: 400, Code: "INVALID_REQUEST", Message: "Check identifiers, versions and the idempotency key."}
}

func forbidden() *domain.Problem {
	return &domain.Problem{Status: 403, Code: "FORBIDDEN", Message: "You do not have access to this action."}
}

func conflict(code, message string) *domain.Problem {
	return &domain.Problem{Status: 409, Code: code, Message: message}
}

func stale(version int64) *domain.Problem {
	p := conflict("STALE_VERSION", "Refresh before trying again.")
	p.CurrentVersion = version
	return p
}

func inconsistent() *domain.Problem {
	return conflict("INVENTORY_CONFLICT", "The reservation and inventory no longer agree.")
}
