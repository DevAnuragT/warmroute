# WarmRoute progress

## Submission preparation · 20 December 2026

- Added the [submission writeup](docs/SUBMISSION.md), [AWS architecture](docs/ARCHITECTURE.md) and [security guidance](SECURITY.md). Kept raw recordings, scripts, signup details and unredacted audit exports outside the public tree.
- Retained earlier demo evidence as historical examples. The [release verification](docs/demo/audit-release/README.md) separates real pilot transactions on demo stock from isolated Lab runs.
- Rechecked 40 Go tests with the race detector and DynamoDB Local, 45 Flutter tests, Go vet, Flutter analysis and SAM lint. The two direct AWS suites stayed disabled. The Go vulnerability scan returned no findings on the updated source or either rebuilt Lambda binary.
- Raised the Go minimum to 1.26.12 after dependency review. Deployment of the rebuilt binaries remains separate. Pending team tasks include uploading the final video and submitting the form.

## Audit remediation · 19 December 2026

- **High priority** — D1, D4, R1 and R2. Confirmed allocations persist per shelter, with receipt-based reads for older missions. New queries use existing indexes as hints and authorize strongly read mission records. The scheduled worker now revisits pending demand from the configured pilot partition, giving expiry its own time budget. Current state is authoritative even after a discarded stream event.
- **Concurrency** — D3, R3, R5, R8 and R9. Enforce pickup deadlines at transition and transaction construction. Expiry targets reserved candidates. New active-owner records share the domain transaction. Reconciliation batches reads and uses a version-bound selection cache. Same-urgency allocation considers remaining stop capacity before choosing a nearer destination. Interrupted Lab steps retain their lease and resume with deterministic sub-operation keys.
- **Client** — D2, D5, D6, D8, D10, D11, R4 and R7. Separate access and server errors from connectivity, keep cached history navigable, distinguish covered demand, paginate lists, stagger polling, improve keyboard controls and localize receipt actions.
- **Lab and account controls** — D7, D9, D12 and R6. Require exclusive winner evidence, show completed stop quantities, limit Lab creation to 10 per owner per rolling hour, cap burst traffic and offer authenticator enrollment to privileged users. Preserve direct volunteer enrollment.
- **Deployed** — CloudFormation warmroute-pilot reached UPDATE_COMPLETE. Amplify main job 19 succeeded. Served JavaScript, HTML and icon font matched release bytes. ARM64 release 2002 installed on emulator-5554. Hindi signup checked with ARTEMIS and at 200% text size, original font scale restored.
- **Regression checks** — 40 Go tests passed with the race detector and DynamoDB Local. This includes a 2,501-mission archive, both managers after a split, a 100-way claim race (1 success, 99 conflicts), duplicate stream processing, failure isolation, and interruption before saving each Lab action result. Go vet, SAM lint and build, Flutter analysis, 45 Flutter tests and release builds passed. Two opt-in direct AWS load/lifecycle suites skipped to avoid extra writes.
- **Live verification** — run `zyymzjvi3evbzzs6j4epm4yqdy` [race](docs/demo/audit-release/stage1.png) returned 201 in 106 ms and BUNDLE_TAKEN in 135 ms. [Plan v2](docs/demo/audit-release/stage4.png) allocated 10 and 30. [Replay](docs/demo/audit-release/stage6.png) matched, with identical event history and 10 available, 40 delivered. Verified legacy pilot history separately via API and browser. [AIIMS](docs/demo/audit-release/shelter-detail.png) saw only 10 and [Safdarjung](docs/demo/audit-release/shelter2-detail.png) saw only 30. No pilot stock was moved. [Volunteer preview](docs/demo/audit-release/volunteer.png) no longer implies unreported stock is zero.
- **Authenticator check · 20 December** — a temporary shelter manager enrolled via the published Profile QR, then completed a fresh sign-in using a new authenticator code. Verified deletion of all four temporary Cognito accounts and their pilot memberships. [Release notes and verification evidence](docs/demo/audit-release/README.md).
- **Operational limits** — index discovery may briefly lag. Base records still govern authorization and conditional changes. Pre-index promotion checks retain a strong legacy fallback. Scheduled demand recovery covers the pilot partition, not disposable Lab runs. No paid alarm, separate dead-letter queue, forced MFA, production load certification or external notification service was added.

## Live split delivery · 19 December 2026

- [Receipt verification](docs/demo/audit-release/README.md). Completed the live demo pickup and manual handovers of 10 to AIIMS and 30 to Safdarjung. Both demands reached zero. Removed all three temporary accounts.
- Local Flutter change returns managers to overview after a confirmed receipt and hides the obsolete plan notice on completion. Superseded by the deployed audit release above.

## Live three-role walkthrough · 18 December 2026

- Verified live shelter-manager approval, AIIMS assignment and role refresh. Isolated Lab run `wia4bhl74vlrj6mc7bprszik23` split 40 into 10 and 30, completed both deliveries and passed replay and conservation checks. Pilot stock untouched. Removed all four temporary identities and their records. The review event and Lab history remain.
- Amplify jobs 17 and 18 removed the empty retry section and irrelevant zero quantity on role decisions. Verified both in Chrome and matched the final release checksum. Flutter analysis and all 45 tests passed.

## Pilot deployment · 18 December 2026

- Published release `db36463` to the existing AWS stack and Amplify main job 16. Confirmed the live web checksum and [signup screen](docs/demo/delhi-after-dark/signup.png).
- Passed 45 Flutter tests, Flutter analysis, Go vet, Go race tests including DynamoDB Local, SAM lint and build. Two email-suppressed test accounts verified repeat enrollment, immediate volunteer access and coordinator-only review of promotion requests. Both accounts and temporary rows were removed.
- Kept Cognito default email delivery. Live OTP delivery and spam placement were not tested.

## Direct volunteer access and shelter manager promotion · 18 December 2026

- Switched verified email OTP registration (`POST /v1/access-requests`) to immediate active `VOLUNTEER` access without coordinator queuing, and restricted the coordinator **Approvals** queue (`GET /v1/access-requests`, `POST /v1/access-requests/shelter-manager`, `POST /v1/access-requests/{sub}/decision`) to `SHELTER_MANAGER` promotion requests with required `shelterId` assignment. Updated the app `dialogTheme` (`theme.dart`) and the coordinator **Assign a shelter** dialog (`approvals.dart`) to use the emerald bordered card system, shelter artwork, applicant context, and open/closed status chips.
- Added an animated bowing thank-you celebration (`app/lib/features/missions/delivery_thank_you.dart` and `mission_detail.dart`) triggered in a celebration modal when final physical handover completes a mission (`showDeliveryThankYouDialog`, falling back to `receipt['actualQty']` when `Mission.For` omits completed shelter stops) and shown inline (`DeliveryThankYouBanner`) on completed mission detail views, with English/Hindi localization and reduced-motion support.
- Serialized shelter-manager promotions against concurrent volunteer claims (`AdvanceMissionGuard` in `Users#mission-guards`, `GuardRole` condition checks, and active `RESERVED`/`IN_TRANSIT` mission block returning `ACTIVE_MISSIONS`), updated `infra/template.yaml` `SubmitAndDecideAccess` IAM policy to allow `${PilotScope}#mission-guards`, and retained the default Cognito code template with a client spam-folder hint. Removed the proposed custom subject and body because they require developer-managed email.
- Verified locally after completion: `go vet ./...`, `go test -race -count=1 ./internal/...` (all 7 tested packages pass), `WARMROUTE_DYNAMODB_LOCAL_PORT=18999 go test -race -count=1 ./tests` (all 7 local DynamoDB integration tests pass; live AWS-only tests skipped), `sam validate --lint`, `sam build`, `dart format --output=none --set-exit-if-changed lib test` (`0` changes across 48 files), `flutter analyze` (`0` issues), `flutter test` (`45/45` pass across all suites, including `test/delivery_thank_you_test.dart`), plus interactive headless Chrome (`390 × 844`) walkthroughs against the real Go API handler (`transport.API`) and DynamoDB Local (`south-delhi#demo`):
  - **Onboarding & promotion**: [Sign up](docs/demo/delhi-after-dark/signup.png), [Verify email](docs/demo/delhi-after-dark/signup-verify.png), [Volunteer home](docs/demo/delhi-after-dark/volunteer-direct-home.png), [Volunteer profile](docs/demo/delhi-after-dark/volunteer-profile-promotion.png), [Approvals](docs/demo/delhi-after-dark/coordinator-approvals.png), [Assign a shelter](docs/demo/delhi-after-dark/coordinator-assign-shelter.png), and promoted [Shelter overview](docs/demo/delhi-after-dark/shelter-promoted-home.png).
  - **Map, custody & delivery completion**: [Volunteer network map](docs/demo/delhi-after-dark/volunteer-map-view.png), [Mission offer preview](docs/demo/delhi-after-dark/volunteer-offer-detail.png), [Reserved mission cargo](docs/demo/delhi-after-dark/volunteer-mission-reserved.png), [Handover verification QR](docs/demo/delhi-after-dark/volunteer-handover-qr.png), [Delivery Thank You bowing dialog](docs/demo/delhi-after-dark/delivery-thank-you-dialog.png), [Volunteer completed banner](docs/demo/delhi-after-dark/volunteer-completed-thank-you.png), and [Coordinator overview & live analytics](docs/demo/delhi-after-dark/coordinator-overview-analytics.png) (`40 Delivered`).
  - **Dynamic 2-shelter split (`reconcile.Engine`)**: reducing AIIMS need mid-transit from `40` to `10` reconciled `Plan v1 -> v2` (`10 AIIMS + 30 Safdarjung`) across [Live split map](docs/demo/delhi-after-dark/volunteer-map-split-routes.png), [Revised delivery plan](docs/demo/delhi-after-dark/volunteer-plan-updated.png), and [Multi-stop mission view](docs/demo/delhi-after-dark/volunteer-plan-two-stops.png), followed by `Accept updated plan` (`POST /v1/missions/{id}/acknowledge -> 200`). Temporary local harnesses were removed after testing; live `warmroute-pilot`, Amplify Hosting, and `origin/main` remain untouched per user instruction.

## Email verification and approvals · 18 December 2026

- Replaced manual invitation copying with Cognito signup, email code verification, resend, automatic enrollment, pending status refresh and coordinator approval or denial. Approval creates a volunteer membership only. Applicant emails stay out of the offline cache.
- [Web signup](docs/demo/delhi-after-dark/signup.png) and [Android Hindi signup](docs/demo/delhi-after-dark/signup-hi.png) reviewed. Flutter analysis clean, 42 tests passed. SAM lint and build, Go vet and full race tests with DynamoDB Local passed. Corrected a catalog test origin that had become closer to a seeded pickup.
- Deployed SAM and Amplify main job 15. Verified the live bundle checksum and signup in Chrome. Cognito and Flutter now require at least eight characters, with uppercase, lowercase, digit and symbol. Tested seven-character rejection and eight-character acceptance.
- With delivery suppressed, two temporary Cognito identities verified pending-user isolation, idempotent request submission and coordinator queue visibility. Both identities and their records were removed. Approval and denial were tested locally. Live email delivery was skipped at the user's request.

## Delhi After Dark · 18 December 2026

- Completed shared artwork, midnight and light themes, volunteer manifests, schematic network and inspectors, version-driven cargo splits, proportional custody bars, coordinator attention queue, Lab, sign-in and supporting role screens. New installs default to dark. Saved preferences take precedence.
- Existing APIs and transaction rules retained. The map shows logical connections and eligible volunteer offers. Directions open separately. A superseded plan cannot be restored.
- Flutter analysis clean, 35 tests passed, web and ARM64 release builds successful. [Visual review](docs/demo/delhi-after-dark/README.md) covers all roles with local fixtures, plus release sign-in on Chrome and Android. No new cloud transaction was performed.
- Published with the signup release above. Earlier deployment notes below refer to previous builds.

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

### Milestone 6 P1/P2 polish & live verification (`F14`–`F21` complete)

- Implemented `F14` Network proximity map & external navigation (South Delhi coordinates in `backend/internal/seed/pilot.go`, `MissionLocation.Lat`/`Lng` in `backend/internal/browse/missions.go`, `RouteDistanceKm` in `backend/internal/browse/offers.go`, Volunteer `Map` tab `/volunteer/map` in `app/lib/features/map/map_page.dart`, spatial pin canvas + list-first fallback, reference hub distance selector, `FilledButton` contrast fix, and external Google Maps navigation via `url_launcher` in `app/lib/features/map/external_maps.dart`, `offers.dart`, and `mission_detail.dart`).
- Implemented `F15` Foreground mission & custody alert banner (`_ForegroundAlertBanner` in `app/lib/app/shell.dart`, `app/lib/core/l10n.dart`) plus optional decimal `lat`/`lng` coordinate pair editing (`FieldSpec.decimal`, `validateCoordinatePair` in `app/lib/app/actions.dart`, `inventory.dart`, `shelters.dart`) for Coordinator-managed collection points & shelters.
- Implemented `F16` Reservation expiry (`DefaultReservationTTL = 30m` stored as `expiresAt` on `Claim`, cleared on `Pickup`/`Cancel`/`Reconcile`, `ExpireScope`/`ExpireMission` conditional cancellation in `backend/internal/service/expiry.go`, EventBridge `rate(5 minutes)` schedule dispatch in `transport.Worker` / `cmd/reconcile` / `infra/template.yaml`, and `expiresAt` display on `MissionDetail`).
- Implemented `F17` Hindi localization (`app/lib/core/l10n.dart`, `app/lib/core/preferences.dart`) and UI blueprint Dark Mode (`#101C18` background, `#1B2B24` surface, `#F4F5EF` text in `app/lib/app/theme.dart`) with Language (`English` / `हिन्दी`) and Appearance (`Light` / `Dark`) toggles on Profile, plus overflow-safe `Brand` / `AppShell` header and instance-scoped `PendingWrites._queue`.
- Implemented `F18` Offline read-only cache (`app/lib/core/read_cache.dart` scoped per `(pool, client, api, orgId, workspaceId, role, userId)`, cleared on `SessionController.signOut()`, wired into `catalogProvider`/`resourceProvider`/`CatalogView` + `DashboardPage`/`MissionDetail`/`OffersPage`/`Lab`/`InventoryPage`/`SheltersPage` with `"Offline — read only"` indicator and disabled mutations while offline/stale).
- Implemented `F19` QR handover verification (`DefaultHandoverCodeTTL = 15m` cryptographic SHA-256 single-use code generated on `POST /v1/missions/{id}/receipts`, rotatable via `POST /v1/missions/{id}/receipts/{receiptId}/qr`, scrubbed by `Receipt.Public()`, atomically verified & consumed in `POST /v1/missions/{id}/receipts/{receiptId}/confirm` alongside authorized `MANUAL_FALLBACK`, and rendered via `QrMatrixView` in `app/lib/features/missions/handover_qr.dart` and `mission_detail.dart`).
- Implemented `F20` Timestamped weather context (`app/lib/core/weather.dart`, `WeatherContextBanner` in `app/lib/app/weather_card.dart`, `offers.dart`, `dashboard.dart`) using keyless Open-Meteo South Delhi current weather with UTC timestamp, source label, Hindi translation, graceful `null` fallback when unreachable, and explicit non-substitution advisory.
- Implemented `F21` Impact analytics (`backend/internal/browse/analytics.go`, `GET /v1/analytics`, `Analytics` summary on `GET /v1/dashboard`, `startDate`/`endDate`/`itemType` filtering, role-scoped actual deliveries/returns/claims/expirations/uncovered need with zero inferred beneficiaries, and `Impact analytics` cards + date breakdown in `app/lib/features/dashboard/dashboard.dart`).
- Verified locally on `HEAD` (`a9267e9`): `go test -race -count=1 ./internal/...`, `go vet ./...`, DynamoDB Local `./tests`, `sam validate --lint`, `sam build`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze` (`0` issues), `flutter test` (`30/30` passing across 9 suites), `flutter build web --release`, and `flutter build apk --release --target-platform android-arm64` (`27.1MB`).
- Promoted & verified live on AWS (`warmroute-pilot` `ap-south-1`): EventBridge `ReservationExpiry` Lambda sweeps in CloudWatch (`41.52 ms` warm, `32 MB` max memory, 0 errors); `TestAWSFeatureLifecycle` (`south-delhi#audit_1797515565`, `1.27s`); `TestAWSReservationRace` (`south-delhi#audit_race_1797515565`, `5.39s`, 1 claim / 99 conflicts); Amplify Hosting `d2hz0rru7x63hc` job `8` `SUCCEED` (`HTTP 200` on `/`, `/volunteer/home`, `/volunteer/map`, `/coordinator/overview`, `/shelter/home`, `204` CORS & `401` auth gate on `/v1/dashboard`, `/v1/analytics`, `/qr`).
- Verified end-to-end on Android `emulator-5554` (`org.warmroute.warmroute`) via `adb` + screenshots: `Reset password` flow, live Cognito `USER_SRP_AUTH`, Coordinator (`Overview`, live `14.6°C` Open-Meteo `F20` banner, `Shelter demand`, `Profile`), Volunteer (`Home`, `Map` button contrast fix in Light Mode, `हिन्दी` + `Dark` Mode, and live `Offline — read only` fallback via `svc wifi disable` / `svc data disable`), with all temporary smoke identities cleaned up and [README.md](README.md) / [app/README.md](app/README.md) synced.

### Mobile design revision and release

- Replaced oversized offline panels with compact status rows, localized timestamps and a refresh action. Simplified the volunteer map heading, grouped pickup and shelter stops, and prioritized the route list when coordinates are absent. Cached routes hide unavailable actions. Refresh reloads all three map sources.
- Restricted cache fallback to connection failures and server errors. Added regression coverage for HTTP 403 after a cache has been populated.
- Flutter formatting and analysis passed, all 30 tests passed, and release web and Android ARM64 builds succeeded. Installed the APK on emulator-5554. The existing session returned access denied after restart.
- Updated the existing Amplify pilot with approval. Job 9 succeeded. The former rewrite served HTML for icon fonts. Verified the deployed JS and OTF match the release files, WebAssembly returns application/wasm, and Chrome renders icons and opens password reset from sign-in.
- The [earlier map clip](docs/demo/volunteer-map.mp4) used simulated recovery and sample coordinates. The latest Android screenshots below use pilot data.

### Three-role walkthrough and compact release complete

- [Watch the 1 minute 55 second walkthrough](docs/demo/walkthrough.mp4). The volunteer tour starts at 0:00, shelter at 0:17 and coordinator at 0:25. The live reservation starts at 0:55, cancellation at 1:15 and isolated Lab at 1:21. The video includes the transaction screens captured before the final sizing pass. The three workspace tours show the compact release.
- Checked all role routes in authenticated Chrome at 390 × 844 and 1280 × 800. Reviewed create/edit point, donation, shelter, demand, activity detail, profile, filters and claim dialogs without submitting inventory edits. Checked pending handover views separately using local sample responses.
- Reduced header, navigation, typography, badges and button sizes while retaining the color palette. Moved weather detail into an expandable row, combined filters and refresh on volunteer home, replaced nested demand cards with divided rows, and grouped coordinator stock counts. Disabled claims on stale previews. Updated the mission back link, local expiry display and role-specific empty states.
- The user-approved reservation of 10 blankets was visible to all three roles. The coordinator saw 40 available and 10 reserved. Cancellation restored 50 available, zero reserved and zero active missions. Both events remain in pilot history. No physical pickup or handover was submitted in the pilot.
- Isolated Lab run `zux5byyoj2lcvkqaxcjp73mdof` produced one winner and one conflict. Verified pickup, reduced demand, revised plan of 10 / 30, acknowledgement, delivery of all 40, matched replay and all three integrity checks.
- Amplify job 12 succeeded. Deployed JavaScript matched the local release. Formatting, static analysis, 30 Flutter tests, Android ARM64 build and install passed. Verified all three accounts on emulator-5554, including Hindi dark mode and [offline](docs/demo/offline-hi.png) to [online](docs/demo/online-hi.png) recovery. Signed out and verified deletion of all three temporary Cognito users and DynamoDB memberships.
- Current mobile screens include [volunteer](docs/demo/volunteer-home.png), [shelter](docs/demo/shelter-home.png) and [coordinator](docs/demo/coordinator-overview.png). Pilot locations lack coordinates, so the map uses the address list.

### Navigation, authentication and Lab review

- Amplify job 13 succeeded and the deployed JavaScript matched the tested release. Installed the Android ARM64 release on emulator-5554. All 33 Flutter tests, formatting and static analysis passed.
- [Bottom navigation](docs/demo/navigation.png) follows the page palette with an active tab marker. Replaced segmented checkmarks, adjusted action spacing, combined map filter and refresh, and checked the narrow layout at 320 px and on [Android in Hindi dark mode](docs/demo/navigation-hi.png).
- [Claim results](docs/demo/claim-results.png) show the winning reservation first and compare response times. Technical details expand to reveal IDs and HTTP codes. Tested 150% text scaling in both themes and a rejected request faster than the winner. The earlier walkthrough predates this revision.
- Confirmed live admin-only registration, rejected unknown email, unauthenticated 401 and valid Cognito identity without membership 403. Malformed email was rejected before any Cognito request. Removed all three temporary accounts and memberships after verification.

### Map spacing

- Reduced map-only outer padding from 16 to 10 logical pixels on phones. Wider layouts use 16 with a 1000-pixel content cap. Other pages retain their previous padding.
- Amplify job 14 succeeded and the live JavaScript matched the release. Installed the ARM64 build on emulator-5554. Verified both margins at widths 320 and 390 and the content cap at 1280 in the router widget test. The AWS admin session expired before a repeat signed-in browser check.

### Optional follow-up

- ARTEMIS Android UI automation requires a configured multimodal provider credential. It must be added to `/Users/anurag/artemis/.env` or the MCP server environment, then the MCP server must be restarted.
- Paid/external-provider add-ons (`F14` hosted vector map tiles, `F15` external push broker) remain omitted without external billing/credentials.
