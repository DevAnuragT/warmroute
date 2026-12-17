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

## Publish and record release evidence

Provisioning is pending an approved AWS account, region and cost budget. The
SAM stack builds both Linux ARM64 functions and the [Amplify build
specification](amplify.yml) builds the Flutter web application. Set
`COGNITO_USER_POOL_ID`, `COGNITO_CLIENT_ID` and `API_BASE_URL` in Amplify.
The API URL must include `/v1`. Set the SAM stack's `WebOrigin` to the
exact deployed web origin and configure a [SPA 200 rewrite](https://docs.aws.amazon.com/amplify/latest/userguide/redirect-rewrite-examples.html)
if using path-based URLs.

Before release, confirm real Cognito sign-in for all three roles, run the
100-attempt gate against the AWS-backed transactions, and run the Lab with
normal Lambda stream delivery. Capture claim outcomes, plan and audit IDs,
batch accounting, and measured foreground refresh latency. For Android UI
automation, first explore the installed application interactively with ARTEMIS.

A demo under three minutes can cover the South Delhi scenario in 20 seconds,
the claim race and stock evidence in 40 seconds, the pickup and demand change
in 50 seconds, then the revised deliveries and audit in 45 seconds. Use the
real run's activity and counters as evidence.

The cloud reservation gate is opt-in and runs against existing tables. With
approved test access and the eleven table environment variables set, run from
`backend/`:

```sh
WARMROUTE_VERIFY_AWS=1 WARMROUTE_VERIFY_AWS_SCOPE='south-delhi#audit_first-run' \
  go test -race -count=1 -v ./tests -run '^TestAWSReservationRace$'
```

Use a fresh `audit_` workspace for every run. This gate retains its evidence
in the test stack and exercises real DynamoDB transactions with independent
actors. Gateway JWT verification and Lambda stream delivery are covered by
the separate signed-in release smoke checks.
