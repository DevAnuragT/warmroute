# Foundation contract

The [Technical Specification](TECHNICAL_SPEC.md) defines the API and data model. This records the concrete first milestone interfaces.

## Packages and ownership

- `backend/internal/domain` defines shared records and HTTP problems.
- `backend/internal/repository` defines logical keys, strongly consistent reads and versioned transaction writes.
- `backend/internal/service` owns claim and reserved cancellation.
- `backend/internal/auth`, `backend/internal/transport`, and `backend/cmd/{api,seed}` own server-side identity, HTTP and executable entry points.
- `infra/` owns SAM. `app/` is the Flutter boundary for later milestones.

## Storage

Eleven scoped tables from the technical specification use physical string keys `pk` and `sk`. Records are flat camelCase attributes with JSON tags shared by the encoder. Table names are supplied as `TABLE_` followed by the uppercase logical name, such as `TABLE_COLLECTIONPOINTS`. Every versioned mutation is conditioned on the previous version and writes the next version. Use a strong Get for every transaction-critical read. The active membership row is also version-checked in claim/cancel so revocations racing with writes are respected.

| Logical table | pk | sk |
|---|---|---|
| Users | scope | Cognito sub |
| Users (applications) | scope#requests | Cognito sub |
| CollectionPoints | scope | pointId |
| Shelters | scope | shelterId |
| Batches | scope#pointId | batchId |
| Bundles | scope#pointId | bundleId |
| Demands | scope | shelterId#itemType |
| Missions | scope | missionId |
| Commitments | scope#shelterId#itemType | missionId |
| Receipts | scope#missionId | receiptId |
| InventoryEvents | scope | ISO UTC timestamp#eventId |
| Idempotency | scope#actorId | operation#UUID |

Bundle index `ByStatus` uses `byStatusPk` / `byStatusSk` as defined in the technical spec. Mission indexes `ByVolunteer` and `ByStatus` use `byVolunteerPk` / `byVolunteerSk` and `byStatusPk` / `byStatusSk`. Service writes populate these attributes. Use fixed-width UTC fractional timestamps for chronological sort keys. Commitments use versioned writes with their own record version. The Demands stream captures new and old images, with the consumer added in milestone 3.

## HTTP

Use API Gateway JWT authorizer claims only. Except for access enrollment and shelter-manager role requests, accept Cognito access tokens (`token_use=access`); obtain active membership from `PILOT_SCOPE` and `sub`. The public profile uses `userId, name, role, orgId, workspaceId, assignedShelterIds, assignedPointIds`. Role values are VOLUNTEER, COORDINATOR and SHELTER_MANAGER. Responses contain a direct JSON object. Errors use the technical spec's structured envelope.

| Route | Body and result |
|---|---|
| POST /v1/access-requests | Empty JSON object with a verified Cognito ID token (`token_use=id`, `email_verified=true`). Creates an active `VOLUNTEER` membership directly or returns current status (`APPROVED`, `DENIED`). |
| POST /v1/access-requests/shelter-manager | Empty JSON object with a verified Cognito ID token for an active `VOLUNTEER`. Queues or returns a `SHELTER_MANAGER` promotion request (`PENDING`, `APPROVED`, `DENIED`). |
| GET /v1/access-requests | Active coordinator only. Returns pending shelter-manager promotion requests with `sub`, `name`, `email`, `version` and `createdAt`. |
| POST /v1/access-requests/{sub}/decision | Active coordinator only. Body includes `decision` (`APPROVE` or `DENY`), `version`, and `shelterId` on `APPROVE`. Blocks promotion while active missions exist and serializes against claims via the per-volunteer mission guard. |
| GET /v1/me | 200 approved profile |
| POST /v1/missions/claim | `pointId, bundleId, shelterId, expectedBundleVersion?`. 201 with the stored mission. |
| POST /v1/missions/{id}/cancel | `expectedVersion`. 200 with the cancelled mission. Own volunteer or scoped coordinator. |

Enrollment is idempotent by subject. Other write requests require UUID `Idempotency-Key`. Idempotency rows hold a canonical typed-request hash, status code, JSON response and UTC creation time. Include mission ID in the cancellation hash. Preserve original HTTP status and response on replay. Store the result and audit event in the same transaction as custody changes. Never expose DynamoDB errors in HTTP responses.

## Catalog and offers

The directory and inventory reads use `{items: [], nextCursor?: string}`, with a default page size of 25 and a maximum of 100. Each cursor is scoped to the authenticated workspace, resource and filters. Volunteers see open locations. An assigned shelter manager can also see their own closed shelter. Coordinator and assigned shelter managers can read relevant shelter demand. Volunteers receive only operational shelter details here and use offers for eligible demand summaries.

| Route | Body or query and result |
|---|---|
| GET /v1/collection-points | Page of point records |
| POST /v1/collection-points | `name, address, lat?, lng?, hours?, open`. 201 point |
| PATCH /v1/collection-points/{id} | Editable point fields plus mandatory `expectedVersion`. 200 point |
| GET /v1/shelters | Page of shelter records, with authorized `demands` and demand-level `uncoveredNeed` |
| POST /v1/shelters | `name, address, lat?, lng?, contact?, open, occupancy?`. 201 shelter. Initialize both supported demand items with zero outstanding |
| PATCH /v1/shelters/{id} | Editable shelter fields plus mandatory `expectedVersion`. 200 shelter |
| PATCH /v1/shelters/{id}/demand | `itemType, outstandingNeed, urgency, notes?, expectedVersion, occupancy?, expectedShelterVersion?`. 200 demand. When occupancy is present, require the shelter version and update both records atomically. Urgency is HIGH, MEDIUM or LOW |
| GET /v1/inventory | `pointId` required, `view=batches\|bundles` (batches default), optional `itemType` and bundle `status`. Page of batch or bundle records |
| POST /v1/inventory/donations | `pointId, itemType, quantity, bundleSizes, notes?`. 201 `{batch, bundles}` |
| GET /v1/offers | `pointId?, itemType?, urgency?, lat?, lng?`. Page of `{point, shelter, bundleId, bundleVersion, itemType, quantity, urgency, uncoveredNeed, distanceKm?}` |

Directory create requires name, address and open. On patch, omitted properties preserve their values. Coordinate values may be cleared only together with JSON nulls. Occupancy may be cleared with JSON null. Shelter closure sets outstanding need to zero and records the former value in audit, increments the demand version and need revision, and marks both item demands pending. Reopening keeps zero need until an authorized edit. Stock or demand writes for closed locations are restricted to legacy custody and reconciliation flows. Seeded workspaces have BLANKET and JACKET demand rows for each shelter.

Availability is rechecked atomically by claim. Volunteer offers are ranked by urgency, then valid pickup distance when requested, then persistent IDs. Browse uses a bounded pilot workspace and caps its listing work. Assignment arrays restrict volunteer point and shelter eligibility when populated.

## Physical custody and reconciliation

- Keep at most five outstanding stops and one pending receipt per shelter. Store pending receipt references on the mission as bounded `pendingReceipts` entries (`receiptId, stopId, shelterId, planVersion`). Receipt details are authoritative in Receipts. Retain a stale reference through reroutes so the app and coordinator can resolve the physical outcome without sending the volunteer back for a duplicate handover. Receipt confirmation and exception resolution remove the reference atomically.
- Drop empty stops after an allocation moves away unless needed for the current display. Audit events carry before/after plans, including `planVersion, stops, unassignedQty`. Preserve stop IDs for shelters that retain a positive allocation. Historical stops and receipt details remain in audit and receipt records.
- Plan mutations increment `planVersion` and mission version. The previous acknowledgement remains visible; the next acknowledgement must submit the current plan version. Commitment planVersion records the last allocation affecting that commitment; unrelated stops remain valid even if their commitment was last updated on an earlier plan.
- For ordinary planned delivery or pickup, demand must be READY, the shelter open, and all authorization and capacity checks must be valid in the committing transaction. Reconciliation and manual reallocation do not move batch or bundle custody.
- Worker and manual repair use a common per-demand `Run(ctx, scope, shelterID, itemType, correlationID)`. A repeat recomputes from strong reads; affected mission writes and counter changes are atomic. Stream events are processed on INSERT or change of `needRevision`; only pending/overcommitted demand warrants work. Commitment-only changes do not trigger another run. Conditional retries are bounded. On stream failure report failed sequence numbers for bounded stream retries. A demand that remains pending is visible in the shelter list and can be retried by the coordinator.
- Mission return and receipt discrepancy resolution must preserve `initialQty = remainingCargo + deliveredQty + returnedQty` and `remainingCargo = unassignedQty + sum(active stop remainingQty)`, plus batch and commitment conservation. Explicit return allocation comes from unassigned cargo and named stops, sums exactly to the physical return, and creates a new available bundle in the same transaction. Confirming a later receipt never reuses a prior receipt ID.

| Route suffix (under /v1) | Body and result |
|---|---|
| /missions/{id}/pickup | `expectedVersion`. 200 mission |
| /missions/{id}/acknowledge | `planVersion`. 200 mission |
| /missions/{id}/receipts | `stopId, proposedQty, planVersion`. 201 `{mission, receipt}` |
| /missions/{id}/receipts/{receiptId}/confirm | `actualQty, planVersion`. 200 `{mission, receipt}`. Partial receipt is valid up to the proposal and allocated quantity |
| /missions/{id}/exceptions | `type, notes, receiptId?, actualQty?`. 201 records the exception with no stock movement |
| /missions/{id}/resolve-receipt | `receiptId, actualQty, reason, handoverConfirmed, expectedVersion`. 200 `{mission, receipt}` |
| /missions/{id}/return | `quantity, unassignedQty, stops: [{stopId, quantity}], returnConfirmed, expectedVersion`. 200 `{mission, bundle}` |
| /missions/{id}/reassign | `shelterId, qty, expectedVersion`. 200 mission |
| /shelters/{id}/reconcile | `itemType`. 200 repaired demand |

The P0 exception types are `RETURN_REQUESTED`, `RECEIPT_DISCREPANCY` and `CUSTODY_DISCREPANCY`. A zero-quantity coordinator resolution closes the pending proposal with a recorded reason and no physical stock movement.

## Operations reads and Lab

- `GET /v1/missions` returns `{items, nextCursor?}`. Supports `status, itemType, pointId, shelterId` filters. `GET /v1/missions/{id}` returns the mission with optional pending `receipts`, `pickupPoint`, and relevant destination `locations` containing names and addresses. `GET /v1/missions/{id}/receipts` pages receipt history. A mission's optional `planChange` contains `previousVersion, previousStops, previousUnassignedQty, reason`; its `pendingReceipts` reference unconfirmed handovers. Shelter managers receive their own allocations and receipts.
- `GET /v1/dashboard?itemType=BLANKET|JACKET` returns `{updatedAt, stock, stockByPoint, demand, activeMissionCount, operatingShelters, exceptionCount, activeMissions, recentEvents}`. Stock entries carry itemType, available, reserved, inTransit, delivered. Point stock entries add pointId and name. Demand entries include shelterId, name, itemType, outstandingNeed, committed, uncoveredNeed, urgency, reconcileStatus, open. Active missions and events use their normal scoped shape.
- `GET /v1/events` returns `{items, nextCursor?}`. Filters `itemType, missionId, action`; event summaries include `eventId, actor, action, itemType?, quantity, createdAt, missionId?, batchId?, shelterId?, reason?, correlationId`.
- `POST /v1/lab/runs` starts an isolated workspace (body `{}`) and returns `{runId, createdAt}`. Only approved coordinators with the Lab entitlement can start runs. `GET /v1/lab/runs/{id}` returns `{runId, createdAt, stage, batch, demands, mission?, events, integrity, raceAttempts?, replayMatched?}`. Stages are `READY, CLAIMED, IN_TRANSIT, RECONCILING, PLAN_UPDATED, ACKNOWLEDGED, COMPLETE`. Integrity carries `batchConserved, cargoConserved, commitmentsConserved`.
- `POST /v1/lab/runs/{id}/actions` takes `{action, attempts?}` with action `RACE, PICKUP, REDUCE_DEMAND, ACKNOWLEDGE, DELIVER, RETRY_CLAIM`. Response is `{action, snapshot, attempts?, replayMatched?}`. Race attempts contain `actor, statusCode, code?, durationMs`, sourced from actual domain transactions. DELIVER proposes and confirms pending quantities at current plan stops under independently approved lab actor identities. The REDUCE_DEMAND response reflects accepted demand and progress; only normal stream processing can change its plan. The controller can poll GET until PLAN_UPDATED. Each user write preserves its UUID across retries.
