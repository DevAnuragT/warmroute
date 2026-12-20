package transport

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"time"

	"github.com/aws/aws-lambda-go/events"

	"warmroute/backend/internal/access"
	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/domain"
	"warmroute/backend/internal/lab"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/service"
)

type CatalogWriter interface {
	Apply(ctx context.Context, actor domain.Actor, routeKey, id, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error)
}

type Reassigner interface {
	Reassign(ctx context.Context, actor domain.Actor, missionID, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error)
}

type CustodyTransitions interface {
	Pickup(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error)
	Acknowledge(ctx context.Context, actor domain.Actor, missionID, key, correlationID string, body []byte) (domain.IdempotencyResult, error)
	HandleReceipt(ctx context.Context, actor domain.Actor, route, missionID, receiptID, requestID, correlationID string, body []byte) (domain.IdempotencyResult, error)
}

type API struct {
	Membership   auth.Membership
	Access       access.Service
	Reservations service.Reservations
	Browse       browse.Reads
	Catalog      CatalogWriter
	Reassigner   Reassigner
	Repair       Repair
	Custody      CustodyTransitions
	Lab          lab.Service
}

func (a API) Handle(ctx context.Context, req events.APIGatewayV2HTTPRequest) (out events.APIGatewayV2HTTPResponse, handlerErr error) {
	id := req.RequestContext.RequestID
	started := time.Now()
	scope, role := "", ""
	defer func() {
		logArgs := []any{"route", req.RouteKey, "status", out.StatusCode, "correlationId", id,
			"scope", scope, "role", role, "latencyMs", time.Since(started).Milliseconds()}
		if out.StatusCode >= 400 {
			var problem domain.Problem
			if json.Unmarshal([]byte(out.Body), &problem) == nil {
				logArgs = append(logArgs, "code", problem.Code, "retryable", problem.Retryable)
			}
		}
		slog.InfoContext(ctx, "http request", logArgs...)
	}()
	var claims map[string]string
	if authorizer := req.RequestContext.Authorizer; authorizer != nil && authorizer.JWT != nil {
		claims = authorizer.JWT.Claims
	}
	if req.RouteKey == "POST /v1/access-requests" || req.RouteKey == "POST /v1/access-requests/shelter-manager" {
		var input struct{}
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		var value access.Status
		var err error
		if req.RouteKey == "POST /v1/access-requests/shelter-manager" {
			value, err = a.Access.SubmitPromotion(ctx, claims)
		} else {
			value, err = a.Access.Submit(ctx, claims)
		}
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	}
	actor, err := a.Membership.Resolve(ctx, claims)
	if err != nil {
		return failure(id, err), nil
	}
	scope, role = actor.Scope, actor.User.Role
	var result domain.IdempotencyResult
	switch req.RouteKey {
	case "GET /v1/access-requests":
		value, err := a.Access.List(ctx, actor)
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "POST /v1/access-requests/{sub}/decision":
		var input access.Decision
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Access.Decide(ctx, actor, req.PathParameters["sub"], input, requestKey(req.Headers), id)
	case "GET /v1/me":
		return jsonResponse(200, auth.ProfileFor(actor)), nil
	case "POST /v1/missions/claim":
		var input service.ClaimRequest
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Reservations.Claim(ctx, actor, input, requestKey(req.Headers), id)
	case "POST /v1/missions/{id}/cancel":
		var input service.CancelRequest
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Reservations.Cancel(ctx, actor, req.PathParameters["id"], input, requestKey(req.Headers), id)
	case "GET /v1/collection-points", "GET /v1/shelters", "GET /v1/inventory", "GET /v1/offers", "GET /v1/missions", "GET /v1/events", "GET /v1/dashboard", "GET /v1/analytics":
		value, err := a.Browse.Handle(ctx, actor, req.RouteKey, req.QueryStringParameters)
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "GET /v1/missions/{id}":
		value, err := a.Browse.Mission(ctx, actor, req.PathParameters["id"])
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "GET /v1/missions/{id}/receipts":
		value, err := a.Browse.Receipts(ctx, actor, req.PathParameters["id"], req.QueryStringParameters)
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "POST /v1/collection-points", "PATCH /v1/collection-points/{id}",
		"POST /v1/shelters", "PATCH /v1/shelters/{id}", "PATCH /v1/shelters/{id}/demand",
		"POST /v1/inventory/donations":
		body := requestBody(req)
		if body == nil {
			return invalidBody(id), nil
		}
		result, err = a.Catalog.Apply(ctx, actor, req.RouteKey, req.PathParameters["id"], requestKey(req.Headers), id, body)
	case "POST /v1/missions/{id}/pickup", "POST /v1/missions/{id}/acknowledge":
		body := requestBody(req)
		if body == nil {
			return invalidBody(id), nil
		}
		apply := a.Custody.Pickup
		if req.RouteKey == "POST /v1/missions/{id}/acknowledge" {
			apply = a.Custody.Acknowledge
		}
		result, err = apply(ctx, actor, req.PathParameters["id"], requestKey(req.Headers), id, body)
	case "POST /v1/missions/{id}/reassign":
		body := requestBody(req)
		if body == nil {
			return invalidBody(id), nil
		}
		result, err = a.Reassigner.Reassign(ctx, actor, req.PathParameters["id"], requestKey(req.Headers), id, body)
	case "POST /v1/shelters/{id}/reconcile":
		var input RepairRequest
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Repair.Run(ctx, actor, req.PathParameters["id"], requestKey(req.Headers), id, input)
	case "POST /v1/missions/{id}/receipts", "POST /v1/missions/{id}/receipts/{receiptId}/qr",
		"POST /v1/missions/{id}/receipts/{receiptId}/confirm",
		"POST /v1/missions/{id}/return", "POST /v1/missions/{id}/resolve-receipt", "POST /v1/missions/{id}/exceptions":
		body := requestBody(req)
		if body == nil {
			return invalidBody(id), nil
		}
		result, err = a.Custody.HandleReceipt(ctx, actor, req.RouteKey, req.PathParameters["id"],
			req.PathParameters["receiptId"], requestKey(req.Headers), id, body)
	case "GET /v1/lab/budget":
		value, err := a.Lab.Budget(ctx, actor)
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "POST /v1/lab/runs":
		var input struct{}
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Lab.Create(ctx, actor, requestKey(req.Headers))
	case "GET /v1/lab/runs/{id}":
		value, err := a.Lab.Get(ctx, actor, req.PathParameters["id"])
		if err != nil {
			return failure(id, err), nil
		}
		return jsonResponse(200, value), nil
	case "POST /v1/lab/runs/{id}/actions":
		var input lab.ActionRequest
		if !decodeBody(req, &input) {
			return invalidBody(id), nil
		}
		result, err = a.Lab.Action(ctx, actor, req.PathParameters["id"], requestKey(req.Headers), id, input)
	default:
		return failure(id, &domain.Problem{Status: 404, Code: "NOT_FOUND", Message: "The requested route was not found."}), nil
	}
	if err != nil {
		return failure(id, err), nil
	}
	return response(result.StatusCode, result.Response), nil
}

func requestKey(headers map[string]string) string {
	for key, value := range headers {
		if strings.EqualFold(key, "Idempotency-Key") {
			return value
		}
	}
	return ""
}

func decodeBody(req events.APIGatewayV2HTTPRequest, dest any) bool {
	body := requestBody(req)
	if body == nil {
		return false
	}
	decoder := json.NewDecoder(bytes.NewReader(body))
	decoder.DisallowUnknownFields()
	return decoder.Decode(dest) == nil && decoder.Decode(new(any)) == io.EOF
}

func requestBody(req events.APIGatewayV2HTTPRequest) []byte {
	const maxBody = 8 * 1024
	if len(req.Body) > 2*maxBody {
		return nil
	}
	body := []byte(req.Body)
	if req.IsBase64Encoded {
		var err error
		body, err = base64.StdEncoding.DecodeString(req.Body)
		if err != nil {
			return nil
		}
	}
	body = bytes.TrimSpace(body)
	if len(body) == 0 || len(body) > maxBody || body[0] != '{' {
		return nil
	}
	return body
}

func invalidBody(id string) events.APIGatewayV2HTTPResponse {
	return failure(id, &domain.Problem{Status: 400, Code: "INVALID_REQUEST", Message: "Provide a valid JSON request body."})
}

func failure(id string, err error) events.APIGatewayV2HTTPResponse {
	var problem *domain.Problem
	if errors.Is(err, repository.ErrNotFound) {
		problem = &domain.Problem{Status: 404, Code: "NOT_FOUND", Message: "The requested record was not found."}
	} else if !errors.As(err, &problem) {
		slog.Error("API operation failed", "correlationId", id, "errorType", fmt.Sprintf("%T", err))
		problem = &domain.Problem{Status: 503, Code: "UNAVAILABLE", Message: "Service temporarily unavailable. Try again.", Retryable: true}
	}
	body := *problem
	body.CorrelationID = id
	return jsonResponse(body.Status, body)
}

func jsonResponse(status int, body any) events.APIGatewayV2HTTPResponse {
	raw, err := json.Marshal(body)
	if err != nil {
		return response(500, `{"code":"INTERNAL_ERROR","message":"Could not encode the response.","correlationId":"","retryable":false}`)
	}
	return response(status, string(raw))
}

func response(status int, body string) events.APIGatewayV2HTTPResponse {
	return events.APIGatewayV2HTTPResponse{
		StatusCode: status,
		Headers:    map[string]string{"Content-Type": "application/json", "Cache-Control": "no-store"},
		Body:       body,
	}
}
