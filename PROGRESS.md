# WarmRoute progress

## Milestones and dependencies

| Milestone | P0 scope and exit gate | Depends on | Safe parallel work |
|---|---|---|---|
| 1. Foundation and reservation | Repository, shared contracts, SAM infrastructure, approved membership, isolated seed, atomic claim and pre-pickup cancellation. Prove the race, replay, authorization and stock conservation locally. | Specifications | Infrastructure and reservation engine after contracts freeze. Root owns integration. |
| 2. Directory, inventory and offer APIs | F02–F05 directory, donation, demand and offers. Verify role scope, versions and bundle/commitment invariants. Flutter role shell can begin against the contract. | 1 | Directory and offers vs. app shell, with independent files. Donation and demand follow the shared transaction design. |
| 3. Physical custody and reconciliation | Finish F07 pickup and F08–F10 redistribution, acknowledgement, receipt, exceptions and physical return. Pass stale-plan, double-processing and cargo conservation gates. | 1–2 | UI integration can continue against contracts. Custody transition logic and redistribution must agree on mission and commitment versions before merging. |
| 4. P0 role workflows and Operations Lab | F01 role redirects, F11–F13 dashboard, real race/revision lab, sync and integration of F02–F10 screens. | 2–3 for complete integration | Flutter role screens and Lab backend in separate directories. |
| 5. Release | Real AWS transaction evidence, web deployment on Amplify, Android and web end-to-end verification, instructions and demo. | 1–4 and approved AWS access/budget | Android and browser checks once the shared release build is ready. |

P1/P2 remain pending until P0 release gates pass. Use ARTEMIS exploration before authoring Android UI tests.

## Decisions

- The three planning specs were at the project root and are now under `docs/`, with original content preserved.
- Treat the technical spec's `/v1` routes and logical multi-table model as the foundation. Pin first milestone storage and HTTP details in [Foundation contract](docs/FOUNDATION_CONTRACT.md).
- The Lambda serves one configured pilot scope. Cognito subject is the scoped user ID, read strongly from approved membership. Each Lab run uses a fresh workspace and approved run-local actors.
- AWS resources are authored locally. Provisioning and AWS evidence depend on credentials and approved budget.

## Status

### Milestone 1 complete locally

- Initialized the repository, captured the shared API and storage contract, and defined the SAM stack and ARM64 Lambda build.
- Added approved Cognito membership resolution, the pilot seed command, and the claim and pre-pickup cancellation routes. Reservation writes atomically cover stock, demand, commitments, missions, audit events and idempotency.
- Ran the DynamoDB Local integration suite with Go's race detector three times. Each run produced one committed claim and 99 bundle conflicts from 100 independent volunteers, with 10 blankets available and 40 reserved. Replay returned the original response. Cancellation restored 50 available, removed the commitment and left one event per successful operation. The suite also covered two different bundles competing for one demand, stale versions, and role/workspace denial.
- Validated the infrastructure with CloudFormation lint and cross-compiled the Lambda bootstrap for Linux ARM64.

### Milestone 2 complete locally

- Added directory and inventory reads/writes, donation splits, scoped demand edits and ranked offers. The Flutter shell includes Cognito auth and access checks, role navigation and backend-driven catalog views.
- DynamoDB Local verified donation replay, scope denial, offer sorting and pagination, and atomic closure preserving a live commitment. Flutter analysis and web compilation passed.

### Milestone 3 complete locally

- Added pickup, plan acknowledgement, conditional redistribution, manual reassignment and repair, partial receipts, verified discrepancy resolution and physical return.
- Reconciliation uses consistent reads and version-conditioned writes. It releases whole unpicked reservations first and preserves transit custody during reallocations. Stale pending handovers require coordinator resolution before another proposal.
- DynamoDB Local integration consumed a real demand-stream record and replayed it. The plan stayed at 10 for A and 30 for B with 40 in transit. The custody suite verifies partial handovers, duplicate confirmation, stale handover, return and access rules.

### Milestone 4 complete locally

- Added scoped mission detail, receipt history, dashboard and activity. Lab creates a fresh isolated workspace, races the domain service, waits on normal reconciliation, delivers through real receipt operations and verifies replay and integrity.
- The local Lab integration completed all 40 deliveries and verified that pilot stock stayed at 50 available. Transaction review led to scope checks on cancellation and reassignment, bounded Lab action leases, paged receipt history, and explicit exception reporting.
- Completed client review fixes: restricted coordinator pickup actions, fixed shelter back navigation, persisted ambiguous writes per identity and workspace in `flutter_secure_storage` with `expectedUserId`/`expectedScope` retry guards, moved `PageFrame` scrolling inside `ShellRoute` routes to prevent `Navigator` layout overflows, and surfaced shelter names and plan/exception alerts in mission views.
- Verified Flutter with `dart format`, `flutter analyze`, 13 unit and widget tests in `app/test/`, `flutter build web`, and `flutter build apk --debug` (Flutter 3.41.9). Production sign-in and authenticated end-to-end UI flows remain pending AWS deployment.

### Milestone 5 release progress

- AWS SAM validated, built, and deployed the `warmroute-pilot` stack in `ap-south-1` (`PilotScope=south-delhi#demo`), provisioning the Cognito user pool, HTTP API, both ARM64 Lambdas, and all 11 DynamoDB tables. Updated `infra/template.yaml` so `ApiConcurrency` and `ReconcileConcurrency` accept `0` (unreserved) for accounts with a 10-execution Lambda concurrency limit. Verified unauthenticated `GET /v1/me` returns HTTP `401`.
- Created the 4 Cognito pilot accounts (`coordinator@warmroute.example`, `volunteer-a@warmroute.example`, `volunteer-b@warmroute.example`, `shelter-manager@warmroute.example`), seeded `south-delhi#demo` in `ap-south-1` with `go run ./cmd/seed`, and passed `TestAWSReservationRace` against live DynamoDB (`south-delhi#audit_1797509285`: 1 committed claim and 99 bundle conflicts from 100 concurrent attempts, plus replay, contention, cancellation, and access checks).
- Verified all three live Cognito role flows (`COORDINATOR` `/v1/dashboard`, `VOLUNTEER` `/v1/offers`, `SHELTER_MANAGER` `/v1/shelters`) and completed a full live Operations Lab run (`bid7o3x3i4sdk4wguxciqthrkq`) in `ap-south-1`: 5-actor race, pickup, demand reduction, real DynamoDB Streams Lambda reconciliation (`1663ms` to `PLAN_UPDATED` with 10 at `aiims-demo` and 30 at `safdarjung-demo`), acknowledgement, delivery, replay match (`true`), all three conservation checks (`true`), and untouched pilot stock (`50` available blankets).
- Provisioned Amplify Hosting app `d2hz0rru7x63hc` in `ap-south-1` with SPA 200 rewrite, deployed the release Flutter web build to `https://main.d2hz0rru7x63hc.amplifyapp.com`, updated `WebOrigin` on `warmroute-pilot` to match, and verified HTTP `200` on `/` and `/coordinator/overview` plus `204` CORS preflight on `/v1/me`.
- Built the configured `android-arm64` release APK (`26M`), installed it on `emulator-5554`, and verified live Cognito sign-in across all three roles against the `ap-south-1` backend: `COORDINATOR` (`Operations overview`, `Blankets · Available 50`), `VOLUNTEER` (`Nearby missions`, `70 uncovered items · 2 operating shelters`, `10 Blankets` and `40 Blankets` offers), and `SHELTER_MANAGER` (`Shelter overview`, `AIIMS Night Shelter · Demo`, `Outstanding 40 · Incoming 0 · Uncovered 40`).
- Measured live `ap-south-1` polling refresh latencies across 5 warm rounds per route: `COORDINATOR GET /dashboard` median `124ms` (`61–237ms`, cold `211ms`), `GET /events` median `103ms` (`69–126ms`), `VOLUNTEER GET /offers` median `67ms` (`61–103ms`), `GET /missions` median `97ms` (`51–107ms`), `SHELTER_MANAGER GET /shelters` median `71ms` (`60–111ms`).

### Milestone 6 P1/P2 polish & live promotion (F14–F21 live)

- Implemented `F20` Timestamped weather context (`app/lib/core/weather.dart`, `WeatherContextBanner` in `app/lib/app/weather_card.dart`, `offers.dart`, `dashboard.dart`) using keyless Open-Meteo South Delhi current weather with UTC timestamp, source label, Hindi translation, graceful `null` fallback when unreachable, and explicit non-substitution advisory.
- Implemented `F15` Foreground mission & custody alert banner (`_ForegroundAlertBanner` in `app/lib/app/shell.dart`, `app/lib/core/l10n.dart`) plus optional decimal `lat`/`lng` coordinate pair editing (`FieldSpec.decimal`, `validateCoordinatePair` in `app/lib/app/actions.dart`, `inventory.dart`, `shelters.dart`) for Coordinator-managed collection points & shelters.
- Implemented `F14` Network proximity map & external navigation (South Delhi coordinates in `backend/internal/seed/pilot.go`, `MissionLocation.Lat`/`Lng` in `backend/internal/browse/missions.go`, `RouteDistanceKm` in `backend/internal/browse/offers.go`, Volunteer `Map` tab `/volunteer/map` in `app/lib/features/map/map_page.dart`, spatial pin canvas + list-first fallback, reference hub distance selector, and external Google Maps navigation via `url_launcher` in `app/lib/features/map/external_maps.dart`, `offers.dart`, and `mission_detail.dart`).

- Implemented `F17` Hindi localization (`app/lib/core/l10n.dart`, `app/lib/core/preferences.dart`) and UI blueprint Dark Mode (`#101C18` background, `#1B2B24` surface, `#F4F5EF` text in `app/lib/app/theme.dart`) with Language (`English` / `हिन्दी`) and Appearance (`Light` / `Dark`) toggles on Profile.
- Fixed `Brand` / `AppShell` header overflow on narrow (`360px`) and desktop (`1280px`) layouts and scoped `PendingWrites._queue` per instance for Zone safety.
- Implemented `F16` Reservation expiry (`DefaultReservationTTL = 30m` stored as `expiresAt` on `Claim`, cleared on `Pickup`/`Cancel`/`Reconcile`, `ExpireScope`/`ExpireMission` conditional cancellation in `backend/internal/service/expiry.go`, EventBridge `rate(5 minutes)` schedule dispatch in `transport.Worker` / `cmd/reconcile` / `infra/template.yaml`, and `expiresAt` display on `MissionDetail`).
- Implemented `F21` Impact analytics (`backend/internal/browse/analytics.go`, `GET /v1/analytics`, `Analytics` summary on `GET /v1/dashboard`, `startDate`/`endDate`/`itemType` filtering, role-scoped actual deliveries/returns/claims/expirations/uncovered need with zero inferred beneficiaries, and `Impact analytics` cards + date breakdown in `app/lib/features/dashboard/dashboard.dart`).
- Implemented `F18` Offline read-only cache (`app/lib/core/read_cache.dart` scoped per `(pool, client, api, orgId, workspaceId, role, userId)`, cleared on `SessionController.signOut()`, wired into `catalogProvider`/`resourceProvider`/`CatalogView` + `DashboardPage`/`MissionDetail`/`OffersPage`/`Lab`/`InventoryPage`/`SheltersPage` with `"Offline — read only"` indicator and disabled mutations while offline/stale).
- Implemented `F19` QR handover verification (`DefaultHandoverCodeTTL = 15m` cryptographic SHA-256 single-use code generated on `POST /v1/missions/{id}/receipts`, rotatable via `POST /v1/missions/{id}/receipts/{receiptId}/qr`, scrubbed by `Receipt.Public()`, atomically verified & consumed in `POST /v1/missions/{id}/receipts/{receiptId}/confirm` alongside authorized `MANUAL_FALLBACK`, and rendered via `QrMatrixView` in `app/lib/features/missions/handover_qr.dart` and `mission_detail.dart`).
- Verified locally with `go test -race -count=1 ./internal/...` (including `TestHandoverQRVerificationAndManualFallback`), `go vet ./...`, DynamoDB Local `./tests`, `sam validate --lint`, `sam build`, `dart format`, `flutter analyze`, and 30 passing Flutter tests (`weather_context_test.dart`, `foreground_alerts_test.dart`, `map_proximity_test.dart`, `handover_qr_test.dart`, `analytics_dashboard_test.dart`, `offline_cache_test.dart`, `l10n_and_theme_test.dart`, `role_routing_and_ui_test.dart`, `pending_writes_test.dart`).
- Promoted to AWS (`warmroute-pilot` in `ap-south-1` with EventBridge `ReservationExpiry` `ENABLED` `rate(5 minutes)` + `/v1/analytics` + `/qr`; Amplify Hosting `d2hz0rru7x63hc` job `8` `SUCCEED` returning `HTTP 200` on `/`, `/volunteer/map` & `/coordinator/overview`, `204` CORS preflight & `401` auth gate on `/v1/analytics` and `/v1/missions/.../qr`, with stop-level external `Directions` on `MissionDetail`, blank-code manual fallback UI coverage, `F20` Open-Meteo weather banner, and fixed `FilledButton` contrast on `VolunteerMapPage`) and verified live signed-in Coordinator (`Overview`, `Weather`, `Profile`), Volunteer (`Home`, `Weather`, `Map`, `हिन्दी`, `Dark`, and `Offline — read only` via ADB network toggle) flows on `emulator-5554` (`org.warmroute.warmroute`, `27.1MB`).
- Executed `TestAWSFeatureLifecycle` (`south-delhi#audit_1797514514`, `1.32s`) and `TestAWSReservationRace` (`south-delhi#audit_race_1797514526`, `6.21s`, 1 claim / 99 conflicts) directly against live `ap-south-1` DynamoDB tables, observed EventBridge `ReservationExpiry` Lambda sweeps in CloudWatch (`41.52 ms` warm, `32 MB` max memory, 0 errors), and updated [README.md](README.md) and [app/README.md](app/README.md).

### Pending

- Verify https://main.d2hz0rru7x63hc.amplifyapp.com interactively in Chrome (requires `chrome://inspect/#remote-debugging` if automated via DevTools) and record the release demo.
- ARTEMIS Android UI automation requires a configured multimodal provider credential. It must be added to `/Users/anurag/artemis/.env` or the MCP server environment, then the MCP server must be restarted.
- Paid/external-provider add-ons (`F14` hosted vector map tiles, `F15` external push broker) remain omitted without external billing/credentials.
