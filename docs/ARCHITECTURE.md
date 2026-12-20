# Architecture

WarmRoute uses a Flutter client and a serverless AWS backend defined in [the SAM template](../infra/template.yaml). The client receives public configuration at build time. Cognito authenticates users, and API Gateway validates JWTs before invoking the API.

```mermaid
flowchart TD
    Hosting["AWS Amplify Hosting"] -->|Serves web build| Client
    Client["Flutter web / Android"] -->|"Sign in / verify email"| Cognito["Amazon Cognito"]
    Client -->|"JWT + HTTPS"| API["API Gateway HTTP API"]
    Cognito -.->|"JWT issuer and audience"| API
    API --> Lambda["Go API Lambda"]
    Lambda -->|"Scoped reads and conditional transactions"| Tables[("DynamoDB tables")]
    Tables -->|"Demand changes"| Stream["Demand stream"]
    Stream --> Worker["Go reconciliation Lambda"]
    Schedule["EventBridge · every 5 minutes"] --> Worker
    Worker -->|"Conditional reconciliation / expiry writes"| Tables
    Lambda --> Logs["CloudWatch logs"]
    Worker --> Logs
```

## Access and isolation

The API resolves the Cognito subject against active workspace membership. Roles and assignments govern reads and mutations. Records use organization and workspace scope in their keys. The Operations Lab creates a separate `lab_` workspace for each run with temporary service actors. The owner and entitlement are checked before Lab actions. The configured pilot scope cannot use the reserved Lab prefix.

## Consistent custody

A claim uses a DynamoDB transaction to update the bundle, batch and demand commitment alongside the mission, inventory event and idempotency result. Conditional versions and membership checks protect against concurrent changes. A repeated request with the same key and payload can replay the stored result. A changed payload with the same key is rejected.

Demand changes feed the reconciliation Lambda through DynamoDB Streams. The worker recalculates commitments and revised plans using conditional writes. Stream processing has bounded retries and partial-batch failure reporting. The same worker runs on an EventBridge schedule to expire unpicked reservations and revisit stalled demand. Physical handover uses a short-lived, single-use QR token or an authorized manual fallback.

## Client behavior

Foreground polling refreshes role-specific views and alerts. Scoped snapshots support read-only offline views. Pending writes retain their request keys for safe retries and are guarded against identity or workspace changes. The client can open external navigation and optionally display timestamped weather context.

## Implementation

- [Backend](../backend/) — Go handlers, domain services, repository transactions and reconciliation.
- [Client](../app/) — Flutter screens, authentication and API integration.
- [Infrastructure](../infra/template.yaml) — resource definitions, IAM permissions and event sources.
- [Storage and API contract](FOUNDATION_CONTRACT.md) — key structures and endpoint details.
