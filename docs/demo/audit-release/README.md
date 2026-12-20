# Audit release verification

The pilot backend is deployed in ap-south-1. Amplify job 19 published the web release on 19 December 2026. The served main.dart.js SHA-256 was `bfb9d2d8a2d0f158eed012383badd22911d6d31852231f33ec3ffa3bdf58c1fa`.

## Separate evidence sets

- [Volunteer preview](volunteer.png) used the release bundle with live data. When no current shortage exists, it explains why there is no offer without inferring inventory from the restricted volunteer response.
- Live browser history for the earlier demonstration mission `ZNZSO364LFATQJ2QKOGDL23YGF` used two assigned manager accounts. [AIIMS](shelter-detail.png) shows 10. [Safdarjung](shelter2-detail.png) shows 30. API checks found one receipt and one assigned location in each view. Neither account could see the other shelter in that mission response.
- A new isolated Lab run `zyymzjvi3evbzzs6j4epm4yqdy` used separate data. [Competing domain transactions](stage1.png) produced one reservation and one conflict. [The updated plan](stage4.png) covered both shelters. [Final replay](stage6.png) matched the original response, with an unchanged ten-event ledger and stock conserved. This was a single HTTP action starting two concurrent claim workers.
- The optional authenticator flow was verified with a fresh login after enrollment. No setup codes, QR secrets, session tokens or account passwords are included.

## Recovery and support

- If a shelter reports a lost receipt, open Incoming → History using the assigned manager. For older missions the server reconstructs confirmed deliveries from scoped receipts. An index may lag briefly. Refresh before escalating. Do not re-enter a delivered quantity to force visibility.
- The five-minute expiry worker also revisits pilot demand that is pending or overcommitted. Look for pending demand sweep failures in the reconciliation Lambda logs. Check age and open the affected shelter from Operations to retry repair. Check the authoritative allocation before any manual change.
- A Lab action with an unknown outcome has a 30-second lease. Retry the same action and key after expiry. Review incomplete or failed races before creating another run. Ten new runs per owner per rolling hour are allowed. Lab runs do not alter pilot stock.
- New authenticator enrollment is optional for coordinators and shelter managers in Profile. Keep the authenticator entry private. Existing users are not required to enroll to sign in.
