# WarmRoute | Product Requirements Document
**Version 2.0 · 16 Dec 2026 · Planning specification**

> Every blanket matters. — Winter relief logistics for South Delhi.

Read alongside [UI_BLUEPRINT.md](UI_BLUEPRINT.md) and [TECHNICAL_SPEC.md](TECHNICAL_SPEC.md). This document defines WHAT to build; the other two define the interface and HOW to implement it. P0 = required MVP; P1 = next if time remains; P2 = stretch.

## 1. Product identity
- Challenge: AWS Winter Hacks 2026, Blanket Run.
- Primary user: a volunteer collecting winter essentials during an overnight relief drive.
- Other users: NGO coordinator/collection-point operator; shelter manager.
- Beneficiaries: financially vulnerable patients and attendants near AIIMS and Safdarjung hospitals, Delhi.
- Problem: overlapping relief drives can claim the same stock; changing shelter needs can lead to wasted trips and inaccurate inventory.
- Solution: one shared relief network with visible supply, demand, reservations, physical custody and revised delivery plans.
- USP: atomic claims + safe mid-route redistribution, demonstrated with actual AWS transactions.
- Pilot: illustrative South Delhi relief network; real locations for context, simulated organizations/stock/demand. Do not claim partnerships or live deployment to shelters.

## 2. Scope and roles
- One responsive Flutter codebase: mobile-first for volunteers/shelters, desktop-first for coordinator; Android and web are delivery targets.
- One pilot relief organization with multiple collection points and shelters; all records isolated by organization and demo workspace.
- Volunteers: read eligible missions, claim, acknowledge, confirm pickup/request receipt, review own history; never edit stock directly.
- Coordinators: manage points, batches, bundles, shelters, assignments, audit, exceptions; collection-point operator duties included in this role.
- Shelter managers: edit assigned shelter demand, review incoming supplies, confirm actual receipt; no access to other shelters' write actions.
- No public donor marketplace or beneficiary registration. No patient names, medical data or continuous location surveillance.

## 3. Requirements and acceptance criteria

| ID | Priority | Feature / behavior | Done when |
|---|---|---|---|
| F01 | P0 | Authentication, approved roles, scoped access | Each role reaches correct home; unauthorized API mutations denied |
| F02 | P0 | Collection points and shelter directory | Coordinator can create/edit operational locations; closed locations excluded from new missions |
| F03 | P0 | Donation batches and fixed bundles | Blankets and jackets tracked separately; add stock once; show available/reserved/in-transit/delivered |
| F04 | P0 | Shelter demand and occupancy | Edit outstanding need, urgency, notes, optional occupancy; incoming and uncovered needs shown separately |
| F05 | P0 | Nearby missions | Show compatible available bundles, eligible shelter, urgency, quantity, pickup and estimated proximity; filter and sort |
| F06 | P0 | Exclusive claim | Two competing volunteers cannot reserve the same bundle; successful mission confirmed; conflict message for loser |
| F07 | P0 | Pickup and cancellation | Confirm physical pickup; pre-pickup cancellation releases valid reservations; cargo never magically restocked |
| F08 | P0 | Dynamic demand changes | New shelter need triggers redistribution of excess; revised stops, reason and plan version visible |
| F09 | P0 | Acknowledge revised plan | Volunteer accepts latest revision; stale plans blocked; coordinator handles unassigned cargo |
| F10 | P0 | Receipt, partial delivery and returns | Shelter confirms quantity; partial receipt keeps residual cargo in transit; physical return and exceptions audited |
| F11 | P0 | Operations dashboard | Stock KPIs, unmet demand, active missions, points/shelters and event history refresh automatically |
| F12 | P0 | Operations Lab | Isolated demo, real simultaneous API claims, mid-route demand update, retries and stock-integrity evidence |
| F13 | P0 | Sync and feedback | Foreground polling, refresh after writes, loading/empty/error/offline/stale states; safe retries |
| F14 | P1 | Maps and navigation | Permitted tile provider; point pins, stop preview, external navigation; list fallback |
| F15 | P1 | Notifications | In-app mission change already P0; optional background push when validated |
| F16 | P1 | Reservation expiry | Scheduled release of unpicked reservations, with atomic conditions |
| F17 | P1 | Hindi localization | Translated core labels, status/error text, accessible layout |
| F18 | P2 | Offline cache | Read-only cached data with stale banner; no offline claims or delivery mutations |
| F19 | P2 | QR receipt verification | One-time scoped code and server-side validation; no QR bypass of receipt rules |
| F20 | P2 | Weather | Optional city weather context, timestamped; never substitute for reported need |
| F21 | P2 | Impact analytics | Delivered totals and fulfilled demand from audit/receipt data, not vanity counters |

## 4. Core user journeys
- Coordinator: create point → add donation batch → create bundles → observe eligible missions → monitor stock and exceptions.
- Shelter: update outstanding need → see committed incoming → report change → confirm actual arrival.
- Volunteer: browse → inspect bundle/target → claim → pick up → receive changed plan → acknowledge → visit stops → request receipt → see confirmed deliveries.
- Cancel before pickup: return reservation to available, release shelter commitment, terminate mission.
- Cancel after pickup: coordinator arranges safe return or redistribution; keep physical cargo in transit until actual handover.
- If no alternative shelter has demand: retain unassigned cargo, flag exception, coordinate return or new allocation.

## 5. Non-negotiable business rules
- Fixed bundle: one volunteer can reserve it at a time; one item type per bundle; MVP claim is for whole bundle.
- Stock lifecycle: AVAILABLE → RESERVED → IN_TRANSIT → DELIVERED; legitimate return moves undelivered physical cargo to AVAILABLE.
- Per donation batch, original quantity equals available + reserved + in-transit + delivered (unless documented adjustments; no silent loss).
- Outstanding need = quantity still required physically, including pending incoming commitments. Uncovered need = max(0, outstanding − committed).
- Demand reduction can temporarily exceed commitments; show reconciliation pending, prevent stale deliveries, then rebalance.
- Remaining cargo = remaining planned stops + unassigned quantity; rerouting does not change physical custody.
- All stock-changing requests are authorized, conditional, transactional, idempotent and auditable.
- No fake realtime claims: foreground updates targeted within 10 seconds in demo conditions, measured rather than guaranteed.

## 6. UX and differentiation
- Calm forest-green/warm-orange visual identity, highly legible at night; short labels, quantity-first cards, large touch targets.
- Volunteer: Home / Map (P1) / Missions / Profile; most important action is always visible.
- Coordinator: Operations / Inventory / Shelters / Missions / Activity / Lab.
- Shelter: Overview / Incoming / Profile; simple demand edit and receipt action.
- Signature screens: conflicting claim result, revised plan comparison, live inventory integrity, actual transaction evidence.
- List-first interface works without a map or paid external API. Do not show fake live weather or estimated road ETA.
- See [UI blueprint](UI_BLUEPRINT.md) for every screen and state.

## 7. Success measures and release gates
- 100 concurrent independent attempts for one bundle: exactly one committed claim; zero stock discrepancy.
- Duplicate request/stream event: no duplicate reservation, delivery or inventory movement.
- 40 in transit, A needs 10 instead of 40, B needs at least 30: plan becomes A=10, B=30; transit total unchanged.
- No alternative capacity: excess shown as unassigned cargo, not lost or returned automatically.
- Partial receipt, physical return, pre-pickup cancellation, stale acknowledgement and unauthorized actions tested.
- Demonstrate successful delivery and correct audit trail from start to finish; measure refresh latency.
- Release P0 only when critical invariants pass; cut P1/P2 before compromising correctness.

## 8. Four-day execution plan
- Dec 17, after 8 AM IST: infrastructure, auth, data model, seed, atomic claim and cancellation.
- Dec 18: pickup, demand reconciliation, plan acknowledgement, receipt/return, tests.
- Dec 19: role-based UI, integration, dashboard, Operations Lab.
- Dec 20: regression, deployment, demo, README and submission by midnight IST.
- Deliver: source repo, deployed Amplify web app (mobile build if feasible), setup instructions, architecture, test evidence, write-up, video under 3 minutes.
- Demo: Delhi winter context → actual race → pickup → demand reduction → safe reassignment → receipt and audit → AWS explanation.
- Before event: student verification and general AWS learning only; do not start implementation. These specifications are planning notes, not project code.

## 9. Decisions and open questions
- Assumed solo build; one organization/pilot; fixed bundles; polling instead of WebSockets; Go backend; no paid map dependency.
- Validate AWS credits, region/access, billing and permitted map provider; real costs not guaranteed.
- Validate actual NGO/shelter workflow and consent before any real pilot; no real demand data available.
- Official stack suggestions: Amplify, Lambda and DynamoDB; WarmRoute adopts all three. Other AWS services are supporting choices, not official mandates.
- Official challenge/rules: https://www.wemakedevs.org/aws/winter#learn (checked 16 Dec 2026).
