# Security and privacy

WarmRoute is a demonstration using simulated inventory and shelter requests. Use fictional participants and locations for testing. Keep medical details, patient identities and real delivery records out of the pilot.

## Access boundaries

- Cognito verifies email ownership. Signing in after verification enrolls the account as a volunteer in the configured pilot. Anyone who completes this flow can reserve eligible demo stock and attest to pickup. Email verification does not establish affiliation with a relief group or physical possession.
- A coordinator reviews requests for shelter access and assigns a shelter. Coordinator membership and the Lab entitlement require separate provisioning. Privileged users can enroll an authenticator in Profile.
- API Gateway validates the token. The backend checks active membership, workspace, role and assignments. A receipt requires a separate authorized confirmation. A short-lived handover code supports verification. Authorized manual confirmation remains available.
- Lab runs have separate inventory, owner checks and a rolling creation budget. The Lab and pilot share infrastructure. Run contention tests only in the Lab or locally.

## Before operating with real supplies

Restrict enrollment to vetted volunteers, require MFA for privileged accounts, verify custody at collection points and review manual handover policy. Set route and account limits, spending alerts, retention periods and monitoring for unusual reservations, repeated signup and delayed reconciliation. Test authorization and recovery again in a dedicated staging workspace. Use a protected Android release signing key for distribution. The current Android release configuration uses debug signing for demonstrations.

## Handling credentials

Only public client settings belong in Flutter build defines. Keep operator credentials in local AWS profiles or short-lived workload roles. Keep tokens, authenticator setup material, active QR codes, keystores, browser traces and private recordings out of Git and screenshots. Sign out on shared devices. Rotate any exposed credentials immediately.

## Reporting

Use GitHub private vulnerability reporting under the repository’s Security tab if available. Otherwise contact the maintainer privately. Include the affected version and a minimal example with synthetic data. Do not post sensitive details in a public issue or probe the hosted pilot.
