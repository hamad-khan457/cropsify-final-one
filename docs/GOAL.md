# Goal

## The one sentence

An absentee landowner in an urban city should be able to open one app and know — with evidence, not
with trust — what is happening on land they have not visited in months, and act on it.

Everything below serves that. A feature that produces a screen but no verifiable fact does not.

## What the product must prove

The SRS calls this a "trust deficit in remote farm management". Concretely, four things must be true
before the project has delivered anything:

1. **Facts come from the system, not from a phone call.** Parcel area is measured from a polygon, not
   typed in. Attendance is a GPS fix inside a geofence, not a manager's word. Task completion is a
   timestamped, GPS-tagged photo. Expenses have receipts.
2. **The system acts, it does not just display.** The SRS's distinguishing claim (BO-10) is *agentic*:
   satellite anomaly → investigation task assigned to a named manager → photo → disease diagnosis →
   treatment plan, with no landowner input at any step. A dashboard that only renders NDVI is the thing
   the SRS explicitly criticises competitors for.
3. **Money is defensible.** Every profit figure must trace to a stored input: a measured area, a trained
   yield model version, a dated market price. A number that cannot be traced is a liability, not a feature.
4. **A low-literacy Urdu-speaking worker can use it unaided.** Urdu-first, icon-led, voice-guided.
   NFR-U4 sets this at 90% task comprehension without assistance.

## Non-negotiable engineering invariants

These hold for every module, including ones not yet written:

- **The server derives; the client displays.** Anything a client could inflate in its own favour — area,
  wages, budget consumption, performance scores, timestamps — is computed server-side. Already enforced
  for parcel area (PostGIS `ST_Area`) and expense timestamps (SRS FR7.14, ER22).
- **Evidence is immutable.** Task history, the Risk Log and the admin audit log are append-only
  (FR5.10, FR3.5, NFR-S5). Never expose an endpoint that edits or deletes them.
- **Role isolation is enforced at the API, not the UI** (NFR-S4). A worker's token must not reach a
  landowner endpoint even by direct request.
- **Recommendations are snapshots.** `crop_recommendations.result` stores what the landowner actually
  saw. Retraining a yield model or editing a price must never retroactively change an accepted plan.
- **Degrade honestly.** Satellite needs clear skies (LI-1), GPS needs signal (LI-2), the CNN needs a sharp
  photo (LI-3). Every one of these must surface as a stated limitation in the UI, never as a confident
  wrong answer. The recommendation pipeline already returns its reasons — keep that pattern.

## Build order

Dependency-driven, not SRS-numbered. Each stage unblocks the next.

| Stage | Build | Why it comes here |
|---|---|---|
| **0 — done** | Auth, parcels + PostGIS, crop recommendation pipeline, admin panel | The spine: identity, land, and the one working agent |
| **1 — done** | Tasks & delegation (SRS M5) | Every agentic loop in the SRS terminates in "create a task and assign it". Nothing downstream works without this table |
| **2 — done** | Managers & workers (M4, M1 FE-6/7) | A task needs someone to be assigned to. Manager–parcel linkage and worker records |
| **3 — done** | Attendance & wages (M1 FE-6/11) | First real proof-of-work loop; uses the PostGIS boundary for the geofence |
| **4 — done** | Expenses & budgets (M7) | Completes the accountability triangle: work done, money spent, both with photo evidence |
| **5 — done** | Weather (M8) | Cheapest external signal; feeds advisories and calendar adjustment |
| **6 — done** | Disease detection wiring (M6) | On-device TFLite in `lib/data/ml/`; the screen captures, classifies and records. Treatment guidance (FE-2/3/4) is still missing and is a *data* gap, not an ML one |
| **7 — done** | Satellite monitoring (M3) | Real Sentinel-2 → NDVI/NDMI → DBSCAN zones → risk + investigation task for the manager. No U-Net (no training data); statistical confirmation instead, stated in ARCHITECTURE.md |
| **8** | AI assistant (M9) | Retrieval over a knowledge base plus live farm data — needs the farm data to exist first |

Detail and current status per feature: [SRS-COVERAGE.md](SRS-COVERAGE.md).

## Definition of done, per feature

A feature is done when all of these hold. Partial credit is tracked as "partial" in SRS-COVERAGE, never
as done.

- [ ] Backend: migration + module (`routes → validators → controller → service → repository`), role-guarded
- [ ] Server derives every value the client must not control
- [ ] Tests that would fail if the rule broke — not tests that restate the implementation
- [ ] Flutter screen reads the API, not `SampleData`, and `flutter analyze` is clean
- [ ] Error paths surface a message the user can act on, in the `errors[{field,message}]` shape
- [ ] `docs/API.md`, `docs/DATA-MODEL.md` and `docs/SRS-COVERAGE.md` updated in the same commit

## Explicit non-goals

- Offline-first sync beyond the worker's cached task list and queued uploads (SRS FR5.22, OE-9).
- Multi-tenant or multi-country support. Pakistan, PARC guidance, PKR, Urdu.
- Replacing an agronomist. The system recommends with stated reasons and defers low-confidence cases to
  a helpline (FR6.6, FR9.4).
- Real-money payment processing. Wages are calculated and shown, not disbursed. Paying a manager through
  Cropsify (`/payouts`) is built end to end but runs in **sandbox** only — Safepay sandbox to collect, a
  sandbox payout rail to pay out. Going live needs a payout provider contract and, for holding other
  people's money at scale, State Bank of Pakistan approval.
