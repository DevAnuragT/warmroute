# WarmRoute

WarmRoute coordinates winter relief across collection points, shelters and volunteers in a simulated South Delhi network. It connects verified shelter demand to available bundles and tracks physical custody through delivery.

Families travelling for treatment may need a warm place to stay near the hospital. WarmRoute helps a relief team answer a practical question. If one shelter receives another donation while a volunteer is on the road, where should the remaining blankets go?

**Blanket Run** · In our [recorded pilot](docs/demo/audit-release/README.md), one pickup of 40 became two confirmed deliveries of 10 and 30. The remaining 10 of the original 50 stayed at Green Park.

<p align="center">
  <img src="docs/demo/delhi-after-dark/volunteer-map-view.png" width="26%" alt="Volunteer map showing collection points and shelter needs">
  <img src="docs/demo/delhi-after-dark/volunteer-plan-updated.png" width="26%" alt="Volunteer reviewing a changed delivery plan">
  <img src="docs/demo/delhi-after-dark/volunteer-completed-thank-you.png" width="26%" alt="Completed volunteer mission">
</p>

These [interface examples](docs/demo/delhi-after-dark/README.md) use simulated data. For AWS results, see the [claim race](docs/demo/audit-release/stage1.png) and [replay](docs/demo/audit-release/stage6.png).

## The experience

- **Volunteer** — discover offers, reserve a bundle, confirm pickup, acknowledge revised plans and propose handover.
- **Shelter manager** — update demand and confirm deliveries with a single-use QR code or authorized manual fallback.
- **Coordinator** — manage inventory and assignments, review exceptions and access requests, and inspect impact analytics.
- **Operations Lab** — run an isolated claim race and demand change, then follow reconciliation, acknowledgement and delivery without changing pilot stock.

The client supports English and Hindi, light and dark themes, proximity views and read-only cached data when offline. The map opens external directions. Weather is optional context and does not determine dispatch.

## Explore the project

- [Submission guide](docs/SUBMISSION.md) — judging walkthrough and evidence
- [Architecture](docs/ARCHITECTURE.md) — AWS components, transactions and isolation
- [Security](SECURITY.md) — access boundaries and configuration
- [Technical specification](docs/TECHNICAL_SPEC.md) and [product requirements](docs/PRD.md)
- [API and storage contract](docs/FOUNDATION_CONTRACT.md)

## Run locally

Requirements include Go 1.26.12 or newer and Flutter with Dart 3.11.5 or newer. The client needs a configured Cognito pool and API for live workflows.

```sh
cd backend
go test -race ./...
go vet ./...
```

For real DynamoDB transaction integration tests, start [DynamoDB Local](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.DownloadingAndRunning.html) with Java 17 or newer from its extracted directory.

```sh
java -Djava.library.path=./DynamoDBLocal_lib -jar DynamoDBLocal.jar -inMemory -sharedDb -port 18821 -disableTelemetry
```

Then from `backend/` in another terminal:

```sh
WARMROUTE_DYNAMODB_LOCAL_PORT=18821 go test -race -count=1 -v ./tests
```

The suite uses uniquely named local tables and dummy credentials. It exercises concurrent claims, custody transitions and stream reconciliation.

From `app/`:

```sh
flutter pub get
flutter analyze
flutter test
```

To run against your own provisioned backend, set the following shell variables to your public Cognito pool ID, public app client ID and HTTPS API base URL ending in `/v1`.

```sh
flutter run -d chrome \
  --dart-define=COGNITO_USER_POOL_ID="$COGNITO_USER_POOL_ID" \
  --dart-define=COGNITO_CLIENT_ID="$COGNITO_CLIENT_ID" \
  --dart-define=API_BASE_URL="$API_BASE_URL"
```

Use `flutter devices` to select an Android device instead. Never put AWS credentials or client secrets in the app.

## Provision a pilot

From the repository root, validate and build with AWS SAM CLI.

```sh
sam validate --lint --template-file infra/template.yaml
sam build --template-file infra/template.yaml
```

Deploy only to an AWS account and region you are authorized to use. Supply `PilotScope` in `orgId#workspaceId` form and `WebOrigin` as the exact browser origin. Review concurrency settings and AWS costs before deployment. The stack creates Cognito, API Gateway, Lambda, DynamoDB, an EventBridge schedule and log groups.

Provision four Cognito identities for the coordinator, two volunteers and shelter manager. Configure the eleven `TABLE_*` variables from the stack resources as listed in the [contract](docs/FOUNDATION_CONTRACT.md), plus the AWS SDK region and an authorized operator identity. From `backend/`, seed an empty scope using their Cognito subject IDs.

```sh
go run ./cmd/seed -scope "$PILOT_SCOPE" \
  -coordinator "$COORDINATOR_SUB" -volunteer-a "$VOLUNTEER_A_SUB" \
  -volunteer-b "$VOLUNTEER_B_SUB" -shelter-manager "$SHELTER_MANAGER_SUB"
```

The seed creates 50 blankets in two bundles and two shelter demands. It fails atomically if a seed record already exists. Coordinators are provisioned separately. New users can verify their email and enroll as volunteers, then request shelter-manager access for coordinator approval.

For web hosting, [the build script](infra/build-amplify-web.sh) accepts the same three public configuration values. Configure the exact origin on the stack and use the [SPA rewrite rules](infra/amplify-rewrites.json) for deep links.

## Scope and limits

This is a simulated relief pilot. The Lab has a rolling limit of ten runs per coordinator per hour and uses separate workspace records and service actors. Unpicked reservations expire through a scheduled worker. Foreground alerts use polling, and offline access is read-only. Privileged users can enroll an authenticator. Email-verified volunteers can claim shared demo stock, so use synthetic data only. Cloud deployment and live sign-in require your own configured environment.

## Credits

Built for [Winter Hacks](https://www.wemakedevs.org/aws/winter) with Flutter, Go and AWS. See the [Flutter dependencies](app/pubspec.yaml), [locked versions](app/pubspec.lock) and [Go modules](backend/go.mod) for the libraries used. Optional weather data comes from [Open-Meteo](https://open-meteo.com/). [The submission writeup](docs/SUBMISSION.md) includes the reporting behind the project and AI tool disclosure.
