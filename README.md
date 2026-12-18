# WarmRoute

WarmRoute coordinates winter relief inventory, shelter demand and volunteer missions in a simulated South Delhi network. The [product requirements](docs/PRD.md), [UI blueprint](docs/UI_BLUEPRINT.md) and [technical specification](docs/TECHNICAL_SPEC.md) define the MVP. See [progress](PROGRESS.md) for the current milestone and [foundation contract](docs/FOUNDATION_CONTRACT.md) for concrete storage and API decisions.

## Verify the foundation locally

Use Go 1.26.3 or newer. From `backend/`:

```sh
go test -race ./...
go vet ./...
```

The DynamoDB integration suite is opt-in. Download [DynamoDB Local](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.DownloadingAndRunning.html) and run it from the extracted directory with Java 17 or newer:

```sh
java -Djava.library.path=./DynamoDBLocal_lib -jar DynamoDBLocal.jar -inMemory -sharedDb -port 18821 -disableTelemetry
```

From `backend/`, run:

```sh
WARMROUTE_DYNAMODB_LOCAL_PORT=18821 go test -race -count=1 -v ./tests
```

The suite creates and removes uniquely named local tables and uses dummy credentials. It passes mocked API Gateway claims to the actual Lambda handler and runs the reservation transactions through the AWS SDK against DynamoDB Local.

## Volunteer signup and elevated role requests

Choose **Create an account**, enter a name, email and a password of at least eight characters with uppercase and lowercase letters, a number and a symbol, then enter the six-digit verification code sent by Cognito (`no-reply@verificationemail.com` when using Cognito's built-in email sender). After email OTP verification, signing in enrolls the user directly as an active `VOLUNTEER` via `POST /v1/access-requests`.

Volunteers who also manage a shelter can request `SHELTER_MANAGER` promotion from **Profile** (`POST /v1/access-requests/shelter-manager`). An existing coordinator opens **Approvals**, selects the assigned shelter, and approves (once the volunteer has no active `RESERVED`/`IN_TRANSIT` missions) or denies while preserving volunteer access. Coordinators remain provisioned separately.

Deploy the updated SAM stack before publishing the client. The pilot uses Cognito's built-in email sender with a clear transactional verification template at zero extra cost (up to Cognito's built-in quota; inbox vs spam placement on shared Cognito sender domains depends on mailbox providers unless a custom verified domain via Amazon SES is configured). [API contract](docs/FOUNDATION_CONTRACT.md)

## Build and provision the pilot

From the project root, build with the AWS SAM CLI:

```sh
sam validate --lint --template-file infra/template.yaml
sam build --template-file infra/template.yaml
```

Provision the template only in the approved AWS account and region. Set `PilotScope` to the isolated demo `orgId#workspaceId`, set `WebOrigin` to the exact client origin, and review the API concurrency parameter. The template provides the Cognito user pool and app client, HTTP API, arm64 Lambda and DynamoDB tables. The reconciliation Lambda consumes the demand stream with bounded partial-batch retries. Pending demand also remains visible for coordinator repair.

Create four demo Cognito identities in the stack's user pool. Use the stack resource list to set the eleven `TABLE_*` variables to the corresponding physical table names in [Foundation contract](docs/FOUNDATION_CONTRACT.md). Set the AWS SDK region and use an operator identity authorized to seed the demo tables. From `backend/`:

```sh
go run ./cmd/seed -scope 'south-delhi#demo' \
  -coordinator "$COORDINATOR_SUB" -volunteer-a "$VOLUNTEER_A_SUB" \
  -volunteer-b "$VOLUNTEER_B_SUB" -shelter-manager "$SHELTER_MANAGER_SUB"
```

Use the configured `PilotScope` for `-scope`. The seed transaction initializes 50 blankets in 40- and 10-blanket bundles, two shelter demands and four scoped memberships. It fails atomically if a seed record already exists.

Use a Cognito access token for `GET /v1/me`. The volunteer claim body is `{"pointId":"green-park","bundleId":"blankets-40","shelterId":"aiims-demo","expectedBundleVersion":1}`. Cancel a reserved mission through `POST /v1/missions/{id}/cancel` using its current `expectedVersion`. Supply a UUID `Idempotency-Key` for either write and reuse it with the same payload when retrying.

## Run the Operations Lab

A seeded demo coordinator has Lab access. In the web client, open **Lab**, start a
run and run the claim race. Confirm pickup, then reduce the first shelter's
need to 10. The worker must change the plan before acknowledgement appears.
Acknowledge, confirm shelter delivery, then replay the winning claim. The
activity and integrity panels show the recorded outcomes. A run uses its own
workspace and temporary service actors. Its transactions leave the pilot's
stock unchanged.

The DynamoDB Local suite exercises that sequence through the API handler. It
reads the actual demand change from DynamoDB Streams, delivers it to the
worker handler twice and verifies the 10/30 split, acknowledgement, full
delivery, replay and isolation. It also races 100 independent volunteers for
one bundle and races pickup against pre-pickup cancellation.

## Implemented P1/P2 extensions

- **`F14` Network proximity map & external navigation**: Volunteer Map tab (`/volunteer/map`), straight-line proximity leg (`routeDistanceKm` & reference-origin `?lat=&lng=`), Coordinator optional `lat`/`lng` coordinate editing on points & shelters, spatial marker canvas with list-first fallback when coordinates are absent, and 1-tap external Google Maps directions via `url_launcher` (no external tile server/key required).
- **`F15` Foreground mission & custody alerts**: Role-aware foreground alert banner in `AppShell` surfaced from 10-second foreground polling (`/missions`) for unacknowledged revised plans (`VOLUNTEER`), pending handover confirmations (`SHELTER_MANAGER`), and mission exceptions/unassigned cargo (`COORDINATOR`), fetching mission details on tap (zero paid push broker).
- **`F16` Reservation expiry**: Unpicked claims expire after `DefaultReservationTTL` (`30m`) via conditional transactions driven by the EventBridge `ReservationExpiry` `rate(5 minutes)` schedule (`WarmRouteReconcileFunction`) without relying on DynamoDB TTL.
- **`F17` Hindi localization & Dark Mode**: Language (`English` / `हिन्दी`) and Appearance (`Light` / `Dark`) toggles on Profile with persisted preferences.
- **`F18` Scoped offline read-only cache**: Read snapshots cached per `(pool, client, api, orgId, workspaceId, role, userId)` in secure storage, cleared on sign-out, displaying `Offline — read only` with write actions disabled when stale/offline.
- **`F19` QR handover verification**: Single-use, 15-minute SHA-256 handover tokens generated on receipt proposal (`POST /v1/missions/{id}/receipts`), rotatable via `POST /v1/missions/{id}/receipts/{receiptId}/qr`, verified atomically on confirmation alongside authorized `MANUAL_FALLBACK`.
- **`F20` Timestamped weather context**: Optional keyless South Delhi weather context banner (`WeatherContextBanner` using Open-Meteo in `app/lib/core/weather.dart`) with source attribution, UTC timestamp, English/Hindi labels, graceful offline hiding, and explicit notice that dispatch follows shelter demand rather than weather estimates.
- **`F21` Impact analytics**: Role-scoped aggregations from committed events and shelter demand (`GET /v1/analytics` and `GET /v1/dashboard`) filtered by `itemType`, `startDate`, and `endDate` (`YYYY-MM-DD`), reporting delivered/returned/claimed totals and uncovered need with zero inferred beneficiaries.

## Deployed pilot & release evidence

The pilot stack (`warmroute-pilot`) is deployed in `ap-south-1`:
- Web client (Amplify Hosting `d2hz0rru7x63hc`): `https://main.d2hz0rru7x63hc.amplifyapp.com`
- SAM builds both Linux ARM64 Go functions (`provided.al2023`) and [infra/build-amplify-web.sh](infra/build-amplify-web.sh) builds the Flutter web application with `COGNITO_USER_POOL_ID`, `COGNITO_CLIENT_ID`, and `API_BASE_URL` (ending in `/v1`).
- Set `WebOrigin` on the SAM stack to the deployed web origin and keep a [SPA 200 rewrite](https://docs.aws.amazon.com/amplify/latest/userguide/redirect-rewrite-examples.html) for deep links. Use [infra/amplify-rewrites.json](infra/amplify-rewrites.json) to rewrite only extensionless paths. Verify that `/assets/fonts/MaterialIcons-Regular.otf` returns a font and that `.wasm` requests return WebAssembly.

The cloud reservation and feature gates are opt-in and run against existing tables in an isolated `audit_` workspace. With approved test access and the eleven `TABLE_*` environment variables set, run from `backend/`:

```sh
WARMROUTE_VERIFY_AWS=1 WARMROUTE_VERIFY_AWS_SCOPE="south-delhi#audit_$(date +%s)" \
  go test -race -count=1 -v ./tests -run '^TestAWS(ReservationRace|FeatureLifecycle)$'
```

Use a fresh `audit_` workspace for every run. These gates retain their audit evidence in the test stack and exercise real DynamoDB transactions across race claims, reservation expiry, QR handover verification, and `F21` analytics. Gateway JWT verification, Cognito sign-in for all three roles, Lambda stream delivery in the Lab, CORS preflight checks, and measured foreground polling latencies are documented in [PROGRESS.md](PROGRESS.md).
