# WarmRoute Flutter

Android and web client for the South Delhi winter relief workspace.

## Run

Install Flutter stable with Dart 3.11.5 or later. From `app/` run

```sh
flutter pub get
flutter run -d chrome \
  --dart-define=COGNITO_USER_POOL_ID="$COGNITO_USER_POOL_ID" \
  --dart-define=COGNITO_CLIENT_ID="$COGNITO_CLIENT_ID" \
  --dart-define=API_BASE_URL="$API_BASE_URL"
```

Set the three shell variables to your pool ID, public app client ID and HTTPS API URL before running.
Use `flutter devices` to select an Android device and replace `chrome` with its ID.
For hosting, use the same defines with `flutter build web`. The API URL includes
`/v1`. Values are public build configuration. Never include client secrets or AWS
credentials. The Cognito app client must allow SRP and refresh tokens. Verified users enroll as volunteers. Shelter managers require approval and coordinators are provisioned separately. Password recovery
requires a verified recovery email and Cognito delivery configuration. Configure
API CORS for the web origin and Authorization, Content-Type and Idempotency-Key.
For web path-based hosting, route unknown paths to index.html if using a
non-hash URL strategy. Unconfigured builds show a setup screen.

## Workflows

- Cognito sign in, password reset, session restore and sign out. The backend
  profile determines role and workspace access.
- Responsive role navigation, forest/orange light & dark themes, English/Hindi UI
  toggles in **My profile**, and approved workspace profile.
- Volunteer offers, claim, mission history, pickup, cancellation, revised
  plans, acknowledgement, receipt proposals and 15-minute single-use handover QR
  codes (`F19`).
- Shelter demand editing, incoming deliveries and physical receipt confirmation
  via scanned QR/code or authorized manual fallback.
- Coordinator dashboard with Impact analytics (`F21`, filtered by item and UTC
  date window), inventory and directory management, donation forms, mission
  exceptions, physical returns, activity and the isolated Operations Lab.
- Catalog and detail views use staggered foreground polling, with slower history refresh and
  a longer retry interval after errors. Authorized read snapshots are cached
  per `(org, workspace, role, user)` in secure storage (`F18`), cleared on
  sign-out, and mark offline/stale views `"Offline — read only"` with actions
  disabled until refreshed.
- Writes use version checks and UUID idempotency keys. Uncertain writes are
  persisted per identity and workspace in secure storage before the request is
  sent, so they can be retried with the original payload and key in the dialog
  or later from **My profile**.

The client requires a configured backend. No operational data or credentials
are embedded. Lab navigation is available to coordinators with the
`labEnabled` entitlement. Live Cognito and deployed API behavior require
environment-specific verification. Privileged users can enroll an authenticator in Profile and sign in with a TOTP code.

## Screen ownership

| Location | Work |
| --- | --- |
| `lib/features/missions/` | Offers, claim, custody detail, QR handover and mission history |
| `lib/features/map/` | Volunteer proximity map canvas, list-first fallback and external Maps links |
| `lib/features/inventory/` | Point and donation forms, custody views |
| `lib/features/shelters/` | Directory and demand forms |
| `lib/features/dashboard/` | Coordinator dashboard and activity |
| `lib/features/lab/` | Isolated Operations Lab |
| `lib/app/` | Routes, navigation, shared components and write dialogs |
| `lib/core/` | API, configuration, weather context, scoped cache and polling |

## Verification

`flutter analyze`, `flutter test` (45 unit and widget tests covering durable retry
recovery, identity/scope guards, role routing, custody UI, Hindi localization,
dark mode, Impact analytics, scoped offline read cache, QR handover
verification, proximity map / external navigation, foreground alert banners,
coordinate pair forms, and optional weather context), `flutter build web --release`,
and `flutter build apk --release` (`android-arm64`) passed locally with Flutter 3.41.9.
