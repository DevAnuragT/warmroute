# WarmRoute | Technical Specification
**Version 2.0 · 16 Dec 2026 · Planning specification**

Companions: [PRD.md](PRD.md) and [UI_BLUEPRINT.md](UI_BLUEPRINT.md). Proposed engineering design, not implemented or load-tested. Build only when the event opens.

## 1. Stack and architecture
- Flutter Android + responsive web; Riverpod, GoRouter, Amplify Flutter Auth; feature-first Clean Architecture.
- Amplify Hosting serves Flutter web static build; Cognito user pool handles sign-in and JWTs. API Gateway HTTP API validates JWT; Go Lambda verifies role and scope for every action.
- Go AWS SDK v2; Lambda API handler and separate DynamoDB Streams reconciliation worker. AWS SAM for IaC; CloudWatch structured logs/metrics. One AWS account/region; provision via SAM, then connect Amplify Hosting.
- DynamoDB on-demand tables; server-side writes only. No direct client access to stock. Poll foreground views every 5–10 seconds; refresh immediately after writes; background notifications P1.
- MapLibre with validated tile provider P1; Haversine straight-line distance for MVP. No dependency on paid road-routing APIs.
- Prefer two Lambda functions (HTTP + worker) rather than many microservices; add scheduled expiry worker only if P1 feasible.

```mermaid
flowchart TD
  U[Flutter Android / web] --> C[Cognito auth via Amplify]
  U --> A[API Gateway JWT]
  H[Amplify Hosting] --> U
  A --> L[Go API Lambda]
  L --> D[(DynamoDB tables)]
  D --> S[Demand Streams]
  S --> R[Go reconciliation Lambda]
  R --> D
  L --> W[CloudWatch]
  R --> W
```

## 2. Proposed repository layout
```text
warmroute/
  docs/                    # PRD.md, UI_BLUEPRINT.md, TECHNICAL_SPEC.md
  app/lib/
    app/                   # router, theme, shell, bootstrap
    core/                  # API, auth, errors, sync, shared widgets
    features/
      auth/ inventory/ shelters/ missions/ dashboard/ lab/ profile/
      # each: data/, domain/, presentation/ (only as needed)
  backend/
    cmd/api/               # Lambda HTTP entry point
    cmd/reconcile/         # stream worker
    internal/
      auth/ domain/ service/ repository/ transport/ telemetry/
    tests/                 # unit, integration, concurrency
  infra/template.yaml      # SAM
  README.md
```
- Repository interface hides AWS calls from domain logic; don't over-engineer generic abstractions. Riverpod providers expose typed repositories and async state; one HTTP client with auth, timeouts and structured errors.
- Use server-generated IDs, UTC ISO timestamps (display IST), integer quantities; no floating point inventory. JSON uses consistent camelCase; enums uppercase.

## 3. Data model and access patterns
- Simple multi-table design for MVP; keys below are logical names. `scope = orgId#workspaceId` is derived from authorized membership. Every PK/GSI starts with scope; never trust caller-provided org/role. Use a separate approved demo namespace; no cross-scope references.
- `itemType` enum: BLANKET, JACKET; `version` monotonic integer per mutable record. `createdAt`, `updatedAt` server times. Coordinates optional; only non-sensitive operational points.

| Table | Primary key (PK / SK) | Essential fields |
|---|---|---|
| Users | scope / userId | cognitoSub, role, active, assignedShelterIds, assignedPointIds |
| CollectionPoints | scope / pointId | name, address, lat/lng, hours, open, version |
| Shelters | scope / shelterId | name, address, lat/lng, contact, open, occupancy?, version |
| Batches | scope#pointId / batchId | itemType, donatedQty, available, reserved, inTransit, delivered, version |
| Bundles | scope#pointId / bundleId | batchId, itemType, quantity, status, missionId?, version |
| Demands | scope / shelterId#itemType | outstandingNeed, committed, urgency, notes, version, needRevision, reconcileStatus |
| Missions | scope / missionId | volunteerId, pointId, batchId, bundleId, itemType, initialQty, remainingCargo, deliveredQty, returnedQty, status, planVersion, acknowledgedVersion, stops, unassignedQty, version |
| Commitments | scope#shelterId#itemType / missionId | remainingQty, missionId, planVersion |
| Receipts | scope#missionId / receiptId | stopId, shelterId, proposedQty, actualQty?, planVersion, status, actor, timestamps |
| InventoryEvents | scope / time#eventId | actor, action, itemType, quantity, before/after, batchId, missionId, correlationId |
| Idempotency | scope#actorId / operation#requestId | canonicalPayloadHash, statusCode, response, createdAt |

- Batches are authoritative counters. Collection point totals derive from batch sums; do not maintain an independent mutable aggregate in MVP. Bundle quantity is immutable except explicit return/split creates a new traceable bundle. Bundle status follows mission custody; partial receipt details live in mission/batch counters, not duplicated as available stock.
- Stops: `{stopId, shelterId, remainingQty, deliveredQty}`; max 5 outstanding stops per mission, unique shelter per plan for given item. Keep receipt IDs and event history external to mission to bound item size.
- GSI Bundles: scope#pointId#status / itemType#bundleId; GSI Missions: scope#volunteerId / updatedAt#missionId and optional scope#status / updatedAt#missionId. Shelter/point directory queried by scope. User profile resolved using JWT sub + approved membership (membership lookup can use separate sub-keyed record/index; validate active membership with authoritative read).
- Critical demand reconciliation uses strongly consistent `Query` on Commitments base partition; not an eventually consistent GSI for correctness. GSI candidate lists are hints; every mutation checks base records and versions in transaction.
- For small pilot, dashboard queries bounded scope collections with pagination; do not scan all tenants. For lab integrity read batch + mission using `TransactGetItems` if needed; dashboard totals across paginated items are operational snapshots, not atomic global totals.

## 4. Domain rules and lifecycle
- Batch invariant: `donatedQty = available + reserved + inTransit + delivered`; all >=0. MVP has no write-off adjustment; discrepancy remains exception until physical custody reconciled. Returns transfer inTransit → available, not increase donatedQty.
- `uncoveredNeed = max(0, outstandingNeed - committed)`. `committed` equals sum of active Commitment records. `outstandingNeed` is physically still required including incoming. `needRevision` advances on manager demand edits; ordinary commitment updates advance `version` only.
- Reserved mission: planned stop sum equals reserved bundle quantity, remainingCargo=0 before pickup; `unassignedQty=0`. In-transit mission: `remainingCargo = sum(stops.remainingQty) + unassignedQty`; `initialQty = remainingCargo + deliveredQty + returnedQty` after pickup.
- Mission transitions: RESERVED → IN_TRANSIT → COMPLETED (all cargo resolved); RESERVED → CANCELLED; IN_TRANSIT never cancels to AVAILABLE without confirmed physical return. UI may show DELIVERED or RETURNED based on actual quantities; mixed resolutions are COMPLETED with breakdown.
- Pre-pickup demand reduction: to preserve fixed bundles, cancel entire affected reservation if it no longer fits, release commitment and reoffer bundle. Optional coordinator-created smaller bundles is a later enhancement; do not silently split reserved bundle.
- Mid-route changes: move demand commitments and plan only, never batch counters. Unassigned cargo remains in volunteer custody. One current acknowledgement per plan; stale versions rejected. Keep historical plans in audit events.
- No assumed arrival time, live GPS or real-time NGO integration. Display estimated distance only if valid coordinates provided.

## 5. Transaction design by feature

### F01–F05: authentication, directory, donations, demand and offers
- Auth: validate JWT issuer/audience via API Gateway, resolve `sub` to active approved user server-side, check role and assigned location scope. Clients cannot promote themselves. Coordinator creates/approves user membership using privileged setup/approved invitation; demo accounts provisioned after start.
- Directory: authorized edits with expected version. Closing point/shelter prevents new claims; existing custody handled via reconciliation/exception, not deleted.
- Donation: positive integer qty; split into fixed single-type bundles whose quantities sum exactly to donatedQty. One transaction creates batch, bundles, event and idempotency row. Cap at 50 bundles per request (well below transaction size/action limits); larger donations use separate explicit batches.
- Demand edit: update outstanding need, urgency, notes, increment version/needRevision, event + idempotency row in transaction. Set PENDING if new need < committed (or shelter closes); closure sets outstanding need to zero for allocation purposes, record previous need in audit. Reconciliation worker will clear state only once valid.
- Offers: query available bundles, pair with open compatible shelter with uncovered need >= bundle quantity. Sort urgency (HIGH/MEDIUM/LOW), then distance, then stable IDs. Candidate distance from known pickup/shelter or volunteer-selected origin; no location permission required for list fallback. GET results may become stale; claim always revalidates.

### F06: simultaneous claims (critical path)
- Request contains pointId, bundleId, shelterId, expected bundle version (optional hint), idempotency key. Quantity from stored bundle; never trust client quantity.
- Read authoritative bundle, batch, demand and directory. Check roles, open locations, availability and uncovered need. Generate stable mission ID for request and payload hash.
- Single `TransactWriteItems` (one action per target item):
  - Condition-check collection point and shelter open (and expected versions if applicable).
  - Update bundle only if AVAILABLE and expected version; set RESERVED and mission ID.
  - Update batch only if available >= qty and version matches; available -= qty, reserved += qty.
  - Update demand only if expected version and sufficient unmet need (computed from read); committed += qty.
  - Put mission RESERVED (planVersion=1, acknowledgedVersion=1); put commitment; append audit event; put idempotency success result if absent.
- Winner returns 201. Losing contention request rereads; if bundle taken or need reduced, return 409 with current reason. Transient conflict retries bounded with jitter; capacity/network error is retryable 503, not falsely a stock conflict.
- Persistent idempotency row is atomic with successful write; read before retry and after ambiguous failure. Same key/hash → original committed response; different hash → 409 KEY_REUSED. Failed validation/conflicts need not be persisted; UI creates a new key for deliberately new action. ClientToken only for identical low-level transaction retries within AWS window; changed transaction parameters require new token. Persist keys for duration of pilot; if later TTL, define explicit replay window.

### F07: pickup and cancellation
- Pickup only by assigned volunteer after handover confirmation, current reservation and valid plan; validate still open/eligible shelter and no overcommit pending for stop. Atomic batch reserved→inTransit, bundle status, mission state/remainingCargo, event and idempotency row; demand commitment unchanged. Condition checks protect concurrent cancellation/reconciliation.
- Cancel before pickup: mission still RESERVED, current version; batch reserved→available; bundle available, clear mission link; delete commitment, decrement demand committed; terminate mission and write audit/idempotency. Repeat request safe.
- Post-pickup request cancellation: mark coordinator exception only. Actual return handled below; cannot release transit cargo by changing status.

### F08–F09: dynamic redistribution (critical path)
- Streams configured NEW_AND_OLD_IMAGES on Demands; process relevant `needRevision` change or overcommit created by a manager update/closure. Ignore commitment-only updates that would otherwise loop. Use actual current base state, not historical Stream image as authority.
- For each demand: strongly read demand and active commitments. If overcommitted, choose affected reserved missions first, then in-transit missions; stable tie-break by mission ID. Reserved missions that no longer fit are cancelled atomically. For in-transit mission, `excess = min(committed - outstandingNeed, current stop remainingQty)`.
- Read alternative open shelters/demands of same item. Rank urgency then straight-line distance from known route/last confirmed point, then ID; exclude current reduced shelter. Allocate only min(excess, uncoveredNeed), bounded by stop limit; merge existing destination stops. No alternative → unassignedQty.
- Per affected mission transaction: condition on mission version/status, source demand version, old commitment; decrement source committed/old stop; update target demand(s) with fresh version and capacity checks; upsert target commitments; update mission stops/unassigned, planVersion++, version++, audit event. Check target shelter open. Aggregate updates per key; DynamoDB cannot update one item twice in same transaction. Do not alter batch counters for transit reallocation.
- After successful write, repeat from current state until committed <= outstanding need; conditional conflicts re-read and recompute. Set reconcileStatus READY only with condition on current demand version and valid current counters. If no progress/retry exhausted, keep PENDING/ERROR and flag coordinator; never silently mark done.
- Duplicate stream records safe: current excess is recomputed; versioned transaction prevents repeat stock/demand changes. Deterministic event correlation + per-operation conditional audit/idempotency key may be used; **do not mark a whole demand event complete before all necessary transactions commit**. Partial batch failure reports failed records (Go response type); bound retries and send exhausted records to failure destination or visible repair workflow. Manual coordinator reconcile invokes same service.
- Ack endpoint checks latest planVersion and assigned volunteer; updates acknowledgedVersion and audit. If plan changes before receipt, stale acknowledgement cannot authorize delivery. Reject planned receipt while relevant demand overcommitted/closed; physical exception recorded separately.
- Coordinator manual reassignment of unassigned cargo: same conditional target demand/commitment/mission update; no batch movement. Existing plan version increments; acknowledge again.

### F10: delivery, partial receipt, physical return
- Volunteer creates receipt proposal (stopId, planVersion, quantity) for physically agreed handover; only one pending proposal per stop/plan (enforce on mission version or stop flag), does not change inventory. Shelter manager confirms actual quantity after handover; coordinator may reconcile real discrepancy with reason and authorization.
- Confirmation validates assigned shelter, mission IN_TRANSIT, receipt pending, current acknowledged plan, stop remaining >= actual, remainingCargo >= actual, and current demand can accept qty. Read current demand/version and commitment. If mismatch/stale after physical handover, record exception and do not instruct duplicate delivery; reconcile actual custody explicitly.
- Atomic receipt: batch inTransit -= actual, delivered += actual; mission remainingCargo -= actual, stop remaining -= actual, deliveredQty += actual; demand outstandingNeed -= actual, committed -= actual; commitment remaining decreases/deletes; receipt confirmed; event/idempotency row. Set COMPLETED when remainingCargo=0, update original bundle to terminal status. Partial receipt leaves remainder planned or separately reconciled; no negative counters.
- Exception resolution for already-received cargo: authorized coordinator records actual physical quantity and reason, releases obsolete commitments as necessary, increments plan version, updates batch/mission/receipt; demand floor at zero and any remaining affected commitments trigger reconciliation. Require actual <= remainingCargo and custody proof, transaction version checks; may record excess receipt explicitly rather than rejecting physical truth. Limit MVP to one mission/affected stop at a time; log unresolved exceptions for manual review.
- Physical return: coordinator/collection-point operator confirms actual returned cargo at source. Transaction decrements batch inTransit, increments available, creates new available bundle linked to original batch, releases affected planned commitments or unassigned quantity, updates mission remaining/returned, plan version and audit. Original bundle cannot be reoffered while partially delivered/in transit. Completion reflects delivered + returned quantities.

## 6. HTTP API contract
- Base `/v1`; Bearer Cognito JWT. Write header `Idempotency-Key` (UUID); expected versions in mutable request bodies. GET pagination `limit` (max 100), opaque cursor; role scope enforced server-side. JSON response data with IDs, versions, updatedAt; 201 created, 200 success.

| Method / path | Role | Input / purpose |
|---|---|---|
| GET /me | all | approved membership + scope |
| GET /dashboard | coordinator, scoped shelter/volunteer summaries | item filter; KPIs/events |
| GET /collection-points | all | list authorized open points |
| POST/PATCH /collection-points[/{id}] | coordinator | directory fields, expectedVersion on edit |
| GET /inventory?pointId=... | coordinator, read scope volunteer | batch/bundle totals, status filters |
| POST /inventory/donations | coordinator | pointId, itemType, quantity, bundleSizes[], notes |
| GET /shelters | all | directory, scoped demands |
| POST/PATCH /shelters[/{id}] | coordinator | location/status, expectedVersion |
| PATCH /shelters/{id}/demand | assigned shelter/coordinator | itemType, outstandingNeed, urgency, notes, expectedVersion |
| GET /offers | volunteer | point/item/urgency filters, optional coordinates |
| GET /missions, /missions/{id} | scoped roles | own/assigned/all per role |
| POST /missions/claim | volunteer | pointId, bundleId, shelterId |
| POST /missions/{id}/pickup or /cancel | assigned volunteer/coordinator | expectedVersion; cancel only pre-pickup |
| POST /missions/{id}/acknowledge | assigned volunteer | planVersion |
| POST /missions/{id}/receipts | assigned volunteer | stopId, proposedQty, planVersion |
| POST /missions/{id}/receipts/{receiptId}/confirm | assigned shelter/coordinator | actualQty, planVersion |
| POST /missions/{id}/exceptions | scoped role | type, notes, actual handover facts |
| POST /missions/{id}/reassign | coordinator | target shelterId, qty, expectedVersion |
| POST /missions/{id}/return | coordinator | confirmed physical qty, source allocation breakdown, expectedVersion |
| POST /missions/{id}/resolve-receipt | coordinator | receiptId, actualQty, reason, expectedVersion |
| POST /shelters/{id}/reconcile | coordinator | itemType, retry repair |
| GET /events | coordinator, relevant own scoped events | filters and pagination |
| POST /lab/runs | approved lab coordinator | fresh isolated demo scope |
| POST /lab/runs/{id}/actions | lab coordinator | action, parameters, idempotency key; uses real domain services |
| GET /lab/runs/{id} | lab coordinator | actual snapshot, events, metrics |

- All path aliases in table are separate concrete routes, not literal combined URL paths. 400 invalid; 401 unauthenticated; 403 forbidden; 404 scoped missing; 409 conflict (`BUNDLE_TAKEN`, `DEMAND_CHANGED`, `STALE_PLAN`, `STALE_VERSION`, `KEY_REUSED`); 429 rate-limited; 503 retryable. Error body: code, message, correlationId, retryable, optional currentVersion.
- Never expose internal AWS errors, secrets or other organization's data. Return conflict details only for authorized records. UI uses error code, not message parsing.

## 7. Operations Lab implementation — F12
- Separate workspace IDs and allowlisted demo actors; create seed 50 blankets split 40/10, A need 40 and B need 30. No real organization writes; coordinator cannot impersonate arbitrary production users.
- Concurrent claim action launches independent Go goroutines with distinct authorized volunteer identities and keys against same domain transaction service; synchronize start barrier. HTTP endpoint can alternatively dispatch two authorized test requests. Capture actual outcomes; winner is nondeterministic. Clearly distinguish domain-level concurrency from external HTTP load testing.
- Lab steps: real claim race → pickup winning mission → update A need to 10 → wait for actual Stream worker → acknowledge latest plan → propose/confirm demo receipts → retry same key → verify batch integrity and commitment totals. No hardcoded expected response presented as actual.
- New run creates new namespace, not destructive reset. Cap runs and test concurrency (e.g. 10–20 in flight; 100 total attempts for regression test). Rate-limit and authorize lab access; avoid cost spikes.
- Use transactional reads for small lab integrity snapshot; compare donation=all custody buckets, commitment sums and cargo sum. Expose test IDs, durations, actual HTTP/domain results and audit events, not AWS credentials.

## 8. Frontend integration and sync — F13
- Feature data repositories map API DTOs to domain models; Riverpod async providers per screen, auto-dispose polling when not visible, cancel on sign-out; refresh impacted providers after successful writes.
- Auth interceptor obtains current token, refreshes session once on 401; do not loop. Retry safe GET with backoff. For timed-out writes reuse original key/payload; no automatic new request key.
- Show data freshness, reconciliation pending, plan version and last update. No local stock mutations or speculative confirmed deliveries. If offline, disable writes; optional cached reads marked stale.
- GoRouter role guards for UX only; API remains security boundary. Deep-linking on Amplify web needs SPA fallback to index.html; configure API CORS to approved origins. Never store AWS access keys in Flutter app.

## 9. P1/P2 implementation notes
- F14 Map: validate MapLibre web/Android support and tile usage terms; marker layers and straight-line proximity, external navigation. If unavailable, ship list-first.
- F15 Notification: foreground polling already P0; optional push integration only after provider credentials/cost validated. Payload contains mission ID/version, fetch details on open.
- F16 Expiry: store `expiresAt` for unpicked claims; scheduled Lambda queries eligible reservations and calls conditional cancellation. Never rely on DynamoDB TTL to release stock; TTL deletion timing is not a scheduler.
- F17 Hindi: Flutter ARB localization; translate status/errors, preserve IDs/numeric fields; test text wrapping.
- F18 Offline: SQLite cache for authorized read models, scoped by user; clear on logout; no offline stock-changing requests.
- F19 QR: short-lived one-use token scoped to receipt/mission; verify server-side and require authorized shelter confirmation; manual fallback.
- F20 Weather: approved provider/free quota, timestamp and source; optional context only; avoid extra service dependency.
- F21 Analytics: read receipt/event aggregates by item/date; report actual deliveries/uncovered demand, no inferred beneficiaries.

## 10. Security, operations and deployment
- AWS SAM: Cognito/JWT authorizer, HTTP API, API Lambda, worker, tables/indexes, stream mapping, least privilege IAM, log retention and failure handling. Grant only required table/index/stream operations. Separate demo/pilot namespaces; no public database.
- Use supported Go Lambda custom runtime (e.g. provided.al2023), architecture matched to build target; confirm tooling and region before deploy. Secrets/config via protected environment or parameter store; nonsecret API/auth identifiers in Flutter config.
- DynamoDB transactions: <=100 distinct item actions and <=4 MB aggregate; one operation per key; keep mission small. GSI and stream propagation asynchronous. Avoid large unbounded transactions. Use version conditions rather than relying on frontend state.
- CloudWatch: request ID, actor scope (not tokens), action, result, latency; metrics claim conflicts, retries, invariant failures, stream age/errors, pending reconciliation. Alarm on errors/stream age if budget allows.
- Enable billing alerts, verify credits, set bounded Lambda concurrency and short log retention. AWS free tier does not guarantee zero cost. Limit seed data; delete resources after judging only when no longer required.
- Deployment sequence after start: SAM build/deploy → Cognito demo membership → isolated seed → API smoke tests → Amplify web deploy → Android test build → end-to-end smoke → collect test evidence. Store no real personal/medical data.

## 11. Test matrix / release gates

| Test | Expected |
|---|---|
| 100 attempts on one 40 bundle | exactly one committed claim; available 10, reserved 40 |
| Two bundles compete for same shelter | committed never exceeds need at claim commit |
| Same key, same payload after timeout | original success, no duplicate movement |
| Same key, different payload | 409 KEY_REUSED |
| Pickup vs cancellation / expiry | one valid transition, no duplicate cargo |
| A need 40→10 with 40 in transit, B need 30 | plan A10/B30; transit unchanged |
| No target or stop cap reached | excess unassigned, coordinator alert |
| Demand drops before pickup | fixed reservation safely cancelled; full bundle available |
| Duplicate/outdated stream records | recomputation no duplicate allocation |
| Parallel reallocations target B | target capacity respected |
| Stale ack / plan change while receiving | stale planned write rejected; physical exception visible |
| Partial receipt and duplicate confirmation | accurate delivered/remaining counters |
| Return after partial delivery | returned bundle created once; total conserved |
| Auth role, org and shelter mismatch | 403/404; no side effects |
| Dashboard polling & outage | visible freshness; no false success; measure 10s target |

- Unit tests: pure allocation ranking, invariants, validation, state machine. Repository integration tests against isolated local/test DynamoDB, then real AWS transactions for evidence. End-to-end test three roles, Android/web and responsive layout. Local emulator cannot prove production concurrency behavior.
- Test properties after every mutation: nonnegative buckets, batch sum conserved, commitments sum, cargo sum, plan version monotonic, no duplicate events for one successful idempotent mutation.
- Release gate: P0 paths pass on AWS; actual demo can reproduce both hard parts; README setup and known limitations; no claims about performance without measured results.

## 12. References and unresolved assumptions
- Official challenge (stack suggestions, schedule and hard parts): https://www.wemakedevs.org/aws/winter#learn
- DynamoDB transaction mechanics: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transaction-apis.html
- Lambda Streams duplicate processing and partial failure: https://docs.aws.amazon.com/lambda/latest/dg/with-ddb.html
- Amplify Flutter: https://docs.amplify.aws/flutter/
- AWS SAM: https://docs.aws.amazon.com/serverless-application-model/latest/developerguide/what-is-sam.html
- Verified challenge, transaction and Streams docs 16 Dec 2026; other links are implementation references. Exact IAM policies, versions, quotas, provider costs and deployment configuration must be validated during build.
- Proposed single-org, bounded mission/bundle sizes, fixed-bundle pre-pickup release, authoritative shelter receipt, polling and multi-table model are engineering decisions; not imposed by the challenge. No code, AWS resources, tests or NGO integrations created yet.
