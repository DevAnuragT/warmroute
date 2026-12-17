# WarmRoute | UI Blueprint
**Version 2.0 · 16 Dec 2026 · Planning specification**

Companion: [PRD.md](PRD.md) · [TECHNICAL_SPEC.md](TECHNICAL_SPEC.md). Textual wireframes below define intended structure, not production screenshots. Use PRD feature IDs and priority; no new P0 scope unless agreed.

## 1. Design system

| Token | Value / purpose |
|---|---|
| Primary | #163D35 forest green; navigation, primary buttons |
| Accent | #F4A261 warm orange; warmth, selected highlights |
| Background | #F8F5EE off-white; calm working surface |
| Surface | #FFFFFF; cards and forms |
| Text | #17251F; secondary #52645D |
| Urgent / error | #C94141; use with icon and text |
| Success | #176B4D; confirmation |
| Warning | #925410 text on #FFF2DD; pending changes |
| Transit | #245CB7; physical movement |
| Dark mode | #101C18 background, #1B2B24 surface, #F4F5EF text; P1 polish |
| Type | Plus Jakarta Sans; fallback system sans-serif |
| Scale | 12 captions, 14 secondary, 16 body, 20 section, 28 page title, 32 key number |
| Layout | 4/8/12/16/24/32 spacing; 12 card radius; 48 min touch target; no excessive shadows |

- Brand: small blanket/route or heart-and-hand icon, WarmRoute wordmark, tagline “Every blanket matters.”
- Use orange as an accent, not low-contrast body text. Color + icon + label for every status; test contrast, keyboard navigation and text scaling.
- Mobile: <600 logical px, single column, 16 padding, bottom navigation, safe area, sticky action footer.
- Tablet: 600–1023, two-column cards where appropriate, navigation rail or drawer.
- Desktop: >=1024, 232-wide sidebar, 24 padding, 2–4 KPI columns; constrain content to ~1440. Responsive tables turn into cards on small screens.
- Do not use generic gradient-heavy charity landing pages. Prioritize operational clarity, number hierarchy, concise status and location labels.

## 2. Routes and navigation

| Route | Role / screen | Priority |
|---|---|---|
| /sign-in, /access | Shared login and pending approval | P0 |
| /volunteer/home | Volunteer home | P0 |
| /volunteer/map | Relief map | P1 |
| /volunteer/missions | Active and past missions | P0 |
| /volunteer/offer/:bundleId | Claim preview | P0 |
| /volunteer/missions/:id | Pickup, delivery and revised plan | P0 |
| /coordinator/overview | Operations dashboard | P0 |
| /coordinator/inventory | Collection points, batches, bundles | P0 |
| /coordinator/shelters | Shelter directory and demand | P0 |
| /coordinator/missions | Mission list, detail and exceptions | P0 |
| /coordinator/activity | Audit event feed | P0 |
| /coordinator/lab | Isolated Operations Lab | P0 |
| /shelter/home | Demand dashboard and edit | P0 |
| /shelter/incoming | Incoming and receipt detail | P0 |
| /profile | Identity, language/settings, sign out | P0 basic / P1 language |

- Role loaded from authorized backend profile; redirect after sign-in; no self-selection of privileged role.
- Volunteer tabs: Home / Map (only if enabled) / Missions / Profile. Shelter tabs: Overview / Incoming / Profile.
- Coordinator sidebar: Overview / Inventory / Shelters / Missions / Activity / Lab; user menu at bottom.
- Keep selected tab when returning from detail; deep links must pass backend authorization. Hide routes for disabled stretch features.

## 3. Shared screens and components
- Sign-in: logo, South Delhi pilot caption, email/password, sign in, reset password; pending/denied access screen with coordinator contact. Demo accounts approved in advance, never expose real credentials.
- Profile: name, role, organization, sign out; optional language and theme. No fabricated delivery counts.
- Reusable components: AppShell, StatusChip, QuantityCard, LocationRow, MissionCard, StockBreakdown, DemandRow, Timeline, SyncIndicator, EmptyState, ErrorState, ConfirmSheet, EventRow, RoleGuard.
- Status labels: Available, Reserved, In transit, Delivered, Cancelled, Reconciliation pending, Plan updated, Awaiting receipt, Needs coordinator action.
- Global sync indicator: “Updated just now” / “Refreshing” / “Last updated HH:mm” / “Offline — read only”. Never imply current data if request failed.

## 4. Volunteer screens (mobile-first)

### V1. Home — F05, F13
```text
┌──────────────────────────────┐
│ WarmRoute      Profile / Bell│
│ South Delhi · Demo network   │
│ ┌ Tonight's relief drive ──┐ │
│ │ 128 unmet  | 6 shelters  │ │
│ └──────────────────────────┘ │
│ Active mission (if present)  │
│ Nearby missions   [Filter]   │
│ ┌ AIIMS shelter · Urgent ──┐ │
│ │ 30 blankets · 1.8 km*    │ │
│ │ Pickup: Green Park       │ │
│ │ [View / Claim mission]   │ │
│ └──────────────────────────┘ │
│ [Home] [Map*] [Missions] [Me] │
└──────────────────────────────┘
```
- Header: pilot zone, last sync, profile; bell only if notifications enabled.
- Summary: uncovered demand and operating shelters; sample values are placeholders, bind to API.
- Show active mission banner above offers, with urgent plan-change alert if necessary.
- Filter by item and urgency; sort urgency then estimated pickup distance. Without location permission use selected collection-point/zone and omit unsupported distances.
- Offer card: source, destination, whole bundle quantity, item, urgency, proximity estimate. Show no-missions state and refresh.

### V2. Offer detail and claim — F06
- Header/back → status → quantity and item → pickup/destination addresses → demand and availability → sticky Claim button.
- Confirmation sheet: “Reserve 30 blankets exclusively for this mission?”; disable button while pending, retain same request key on retry.
- Success: navigate to active mission. Conflict: “Another volunteer claimed this bundle. Choose another mission.” Refresh offers. No optimistic stock decrement.

### V3. My missions — F07–F10
- Tabs Active / History; cards show item, quantity, status, current stop, update timestamp.
- Empty: “No active missions” + Browse missions CTA. History only shows authorized own missions.
- Active detail: pickup → transit → stop receipts timeline; planned, delivered, remaining and unassigned quantities.
- RESERVED: confirm pickup after actual collection-point handover; cancel with confirmation; revised claim can require re-claim.
- IN_TRANSIT: show delivery stops and acknowledge latest plan; button Request receipt on valid stop; no instant “delivered” when volunteer merely taps.
- Awaiting receipt: show proposed quantity, pending verification, refresh. Shelter receipt is authoritative; discrepancy goes to coordinator.
- DELIVERED/CANCELLED: read-only summary and audit reference. After pickup, use “Request return / Contact coordinator”, not “Cancel and release”.

### V4. Revised plan — F08, F09 (signature)
```text
┌──────────────────────────────┐
│ ← Active delivery            │
│ Carrying 40 blankets          │
│ ! Mission updated · v2        │
│ AIIMS need reduced from 40→10 │
│ BEFORE      AFTER             │
│ AIIMS 40    AIIMS 10          │
│             Safdarjung 30     │
│ Unassigned cargo: 0           │
│ [Accept updated plan]         │
│ Contact coordinator           │
└──────────────────────────────┘
```
- Highlight why, previous/current quantities, ordered revised stops and unassigned cargo; do not fabricate extra travel distance.
- Ack button submits plan version. If changed again, refresh and require new acknowledgement. Block planned handover while stale/reconciliation pending.
- If no alternative: explicit “30 blankets remain with you”; coordinator contact and return instructions.

### V5. Map — F14 (P1)
- Full map with collection markers, shelter urgency markers and selected/current location only with permission; list fallback always available.
- Bottom sheet: selected point, item totals/demand, open/closed, View mission. External navigation link uses confirmed destination.
- Route preview is a schematic unless a verified routing provider returns a road route. Straight-line distances marked “estimate”. Attribution visible.

## 5. Coordinator screens (desktop-first)

### C1. Overview — F11
```text
┌─────────────────┬──────────────────────────────────────────────┐
│ WarmRoute       │ Delhi Winter Relief       Demo · Last sync │
│ Overview        │ [Available] [Reserved] [In transit] [Delivered]│
│ Inventory       │ [Uncovered demand]   [Exceptions]            │
│ Shelters        │ ┌ Collection stock ─┐ ┌ Shelter shortages ─┐│
│ Missions        │ │ point/item/status │ │ shelter/need/urgency││
│ Activity        │ └────────────────────┘ └────────────────────┘│
│ Operations Lab  │ Active missions table      Live activity     │
│ Profile         │ [Review exceptions]                         │
└─────────────────┴──────────────────────────────────────────────┘
```
- KPI cards: quantities by item (filter blankets/jackets or label total items); never combine unlike quantities without clear units. Uncovered demand and overcommit exceptions separate.
- Inventory table: point, type, available, reserved, in transit, delivered. Shelter table: outstanding, committed, uncovered, urgency, status.
- Missions table: ID, volunteer, source, item, remaining cargo, stop, status, version, updated. Event feed with timestamp, action, actor and result.
- Clicking a metric opens filtered list. Refresh on visible interval and after actions; show snapshot scope and timestamp.

### C2. Inventory — F02, F03
- Point list and selector; create/edit point sheet (name, coordinates/address, hours, open/closed).
- Point detail: per-item totals, donation batches, bundle rows (ID, quantity, status, mission link); filters by type/status.
- Add donation form: point, item type, total quantity, bundle sizes, optional reference/notes; validate positive integers and exact total; preview before commit.
- Returned/released bundles remain traceable to batch; no direct editing aggregate counters. Show audit movements and receipts.

### C3. Shelters — F02, F04
- Directory/table with shelter, operational status, contact, occupancy, urgency, outstanding/committed/uncovered; filter item and urgency.
- Create/edit location and status; detail includes demand history and incoming missions; coordinator can update authorized demand with expected version and audit reason.
- Highlight overcommitted demand and pending reconciliation; closed shelters excluded from new assignments.

### C4. Missions and exceptions — F07–F10
- List filters: volunteer, status, shelter, point, item; detail drawer shows physical custody, plan versions, stops and events.
- Exception queue: unassigned cargo, receipt discrepancy, reconciliation failure, overdue/unpicked reservation (P1 expiry).
- Actions: propose reassignment, authorize physical return, confirm actual returned quantity as point operator, resolve handover discrepancy using logged reason.
- Never provide a generic “set stock” or “force delivered” button.

### C5. Activity — F11
- Chronological audit rows with filters: time, action, actor, mission, point, item; pagination; detail shows old/new quantities, request/correlation ID and result.
- Immutable committed movement events vs rejected attempts clearly distinguished. No secrets or raw tokens.

### C6. Operations Lab — F12 (signature)
```text
┌─────────────────────────────────────────────────────────┐
│ Operations Lab                 Isolated demo · Run ID   │
│ [Available 50] [Reserved 0] [Transit 0] [Delivered 0]  │
│ Inventory integrity: 50 / 50          [Refresh]         │
│ 1 [Run concurrent claims]       A ✓ / B conflict       │
│ 2 [Confirm pickup]             40 in transit          │
│ 3 [Set A demand: 10] [Update]   Worker status          │
│ 4 Revised plan: AIIMS 10 / Safdarjung 30 / Unassigned 0│
│ 5 [Ack] [Confirm demo receipts]                         │
│ [Retry same request] [Run integrity check] [New run]     │
│ Actual API responses, durations, event IDs and audit    │
└─────────────────────────────────────────────────────────┘
```
- Seed isolated run: 50 total (40 bundle + 10 bundle); A need 40, B need 30; two demo volunteers. Run same real domain service with separate server-authorized demo actors.
- Show actual request results and correlation IDs, winner nondeterministic. Disable incompatible steps until backend state confirms prerequisite. Optional advanced 100-attempt test with capped concurrency and rate limits.
- On demand change, poll until worker completes or show pending/error; never hardcode new plan. Integrity reads authoritative batch snapshot; show fail if mismatch.
- New run creates fresh namespace; no deleting shared/pilot data; visible demo badge on every relevant view.

## 6. Shelter screens (mobile-first)

### S1. Overview and edit — F04
```text
┌──────────────────────────────┐
│ AIIMS Night Shelter · Demo   │
│ Occupancy 85 · Open          │
│ Blankets: need 60            │
│ Incoming 30 | Uncovered 30   │
│ Jackets: need 25             │
│ Incoming  0 | Uncovered 25   │
│ [Edit requirements]          │
│ Incoming deliveries          │
│ [Overview] [Incoming] [Me]   │
└──────────────────────────────┘
```
- Edit form: outstanding need (excluding already received supplies but including incoming), urgency, notes, occupancy optional.
- Input helper: “Enter total still physically needed, including supplies on the way.” Show calculated uncovered need; warn if new need < committed.
- Save with expected version. Success shows reconciliation pending if required; conflict reloads latest values and lets manager reapply changes.

### S2. Incoming and receipt — F10
- Incoming list by item/mission; status, remaining quantity and expected stop (no fabricated ETA).
- Detail: proposed receipt quantity, actual received quantity, mission/plan version; confirm only after physical handover.
- Partial receipt allowed; remainder stays in transit. If plan stale or physical quantity differs, flag exception; coordinator reconciles actual custody with audit.

## 7. Stretch UI (only if time remains)
- F15 notifications: unread list, mission update opens current version; foreground alert already in P0.
- F16 expiry: display reservation expiry time from backend; refresh on expiry, no client-only release.
- F17 Hindi: localized labels and errors, flexible wrapping; default English, switch in profile.
- F18 offline: cached list + timestamp; disable mutations; reconnect refresh.
- F19 QR: scanner or manual code fallback; show target/quantity before confirmation.
- F20 weather: optional timestamped context chip; hide on source failure.
- F21 analytics: filter by dates/item, receipts and fulfilled demand; use actual aggregates.

## 8. Interaction and QA checklist
- Every write: disabled while pending, idempotent retry, success/error feedback, refresh authoritative data. No duplicate taps.
- Empty, loading, offline, session expiry, forbidden, conflict, partial failure and stale state designs on all workflows.
- Use server-supplied roles, status, versions and quantities; no fabricated weather, demand, location or outcome. Simulated data clearly labeled.
- Keyboard focus, accessible labels, contrast, text scaling and responsive widths (360, 768, 1280) tested.
- Poll only foreground visible screens; use backoff for failures. Never interrupt a driving volunteer with a forced interaction; acknowledge when safe.
- Verify full flow on Android and browser; desktop coordinator view must work without horizontal page scroll.
