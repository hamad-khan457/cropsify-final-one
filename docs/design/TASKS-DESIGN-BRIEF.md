# Cropsify: design brief for the Tasks pages

You are designing the **Tasks pages** for Cropsify, a mobile farm management app (Flutter, Android first)
for Pakistani landowners who live away from their land, the managers who run it for them, and the field
workers who do the work.

The pages are: **the task list, create, edit and view**. The view page has three stages: with the manager,
waiting for review, and closed.
Design them as **mobile screens at 390 × 844**. Everything below is how the app works today: the rules,
fields and states come from the real backend and must stay. The look, layout and flow are yours to
improve.

---

## 1. Who uses tasks

| Role | What they do with tasks | Look |
|---|---|---|
| **Landowner** (main user of these pages) | Creates tasks for the manager, edits them while the manager has them, reviews photo proof, approves or sends back, deletes or cancels | Near-square corners (3px). Titles in **Schibsted Grotesk** |
| **Manager** | Sees tasks given to them, breaks them into jobs for workers, adds photos and a note, submits for review. Can also create tasks if the landowner allows it | **Rounded corners (14px cards, 8px chips)**, otherwise the same palette |
| **Worker** | Sees their own jobs, follows them step by step, takes a GPS photo, marks the job done. Often reads little; the app reads steps aloud | English **and Urdu (right-to-left, Noto Nastaliq Urdu)**; large tap targets |

Landowners often check the app from a city or abroad, so a task is their only window onto the work. The
photo proof and the history are the evidence that the work was done. Trust is the core of the design.

---

## 2. Visual system (keep it)

The palette is warm paper and dark forest green, with brass accents. It feels like a ledger more than a
SaaS dashboard. No bright greens, no gradients, no heavy shadows.

| Token | Hex | Use |
|---|---|---|
| paper | `#F2EFE8` | Screen background |
| card | `#FBF9F5` | Cards |
| linen | `#F6F3EC` | Bottom sheets |
| field | `#F7F4EE` | Input fill |
| ink | `#16241C` | Primary text |
| forest | `#16281E` | Primary buttons, snackbars |
| moss | `#3E5A46` | Approved / success |
| body | `#5E6A61` | Body text |
| muted | `#6E7A70` | Secondary text |
| faint | `#9AA095` | Kicker labels, "assigned" status, low priority |
| line | `#E2DBCC` | Dividers, card borders |
| hair | `#CFC7B6` | Outlined button borders |
| brass / brassDeep / brassWash | `#A98C4B` / `#8A6F35` / `#EFE7D4` | Accents, links ("VIEW DETAILS ›"), review banner |
| amber / amberWash | `#8A6320` / `#F3E9D6` | Waiting for review, medium priority |
| clay / clayWash | `#8A3F31` / `#F6E9E4` | Sent back, cancelled, high priority, errors |
| slate / slateWash | `#3C5764` / `#E6ECEE` | In progress |
| track | `#E7E1D3` | Empty part of a progress bar |

**Type**
- Titles and big numbers: **Schibsted Grotesk 600**, tracking −0.02em (landowner). The manager and worker
  use **Instrument Serif**.
- Body: **Manrope** 400–700.
- **Kicker**: Manrope 9–10px, uppercase, 600, letter-spacing about 0.2em, colour faint. Used everywhere
  above sections ("PHOTO PROOF", "HIGH PRIORITY").
- Urdu: Noto Nastaliq Urdu, line height 2.

**Existing components** (reuse or restyle; no new component kit is needed):
`PageTitle` (kicker + big title + action buttons), `UnderlineTabs` (filter tabs with counts), `AppCard`,
`StatusChip`, `MetaLine` (icon + text: place, person), `AppButton.primary` / `.outline`, `StepHeader`
(numbered section title), `UnderlineField` (label + underlined input), `IconTile`, `InitialsAvatar`,
`BarMeter`, `SubScreenHeader` (back button + title), a floating forest-green snackbar ("toast").

---

## 3. The task, as data

### Fields

| Field | Rule | Who sets it |
|---|---|---|
| **Title** | Required, up to 200 characters | Creator; editable |
| **Instructions** | Optional, up to 5,000. May contain a Google Maps link, which the app turns into an "Open in Google Maps" chip. Shown to workers as numbered steps (one per line or sentence) | Creator; editable |
| **What does done look like?** (success criteria) | Optional, up to 1,000. Shown to the reviewer next to the photos | Creator; editable |
| **Parcel** | Required. The field or plot the task is on. Cannot change after creation | Creator |
| **Assignee** | Optional. Must be a **manager on that parcel**. The list reloads when the parcel changes. An unassigned task is valid | Creator. Only the landowner can reassign |
| **Priority** | High · Medium (default) · Low | Creator; editable |
| **Due date** | Optional. No past dates. Stored as **17:00 local** on the chosen day | Creator; editable |
| **Repeat** | Once (default) · Daily · Weekly · Monthly. The next one is created when this one is approved or cancelled, counted from the due date | Creator, at creation only |
| **Source** | Who raised it: `landowner`, `manager`, or an automatic agent: `calendar`, `satellite`, `weather`, `disease` | Server |

Server-made extras the view page shows: **jobs (subtasks)**, **photo proof**, a **history log** that can
never be edited, a **comment thread** between landowner and manager, and the **rejection reason** when it
was sent back.

### Jobs (subtasks), made by the manager
Title (up to 200), details (up to 2,000, turned into steps), assigned worker (must work on that parcel).
Per job, the worker must tick each step in order and then take a GPS photo on the parcel. A photo taken
off the parcel is accepted but flagged.

### Status lifecycle

```
pending ─▶ in_progress ─▶ done ─▶ pending_review ─▶ approved   (locked, read-only)
   │            │                      │
   │            │                      └──▶ needs_redo ─▶ (back to the manager, reason shown)
   └────────────┴──▶ cancelled                                  (locked, read-only)
```

| Status | Landowner label | Colour |
|---|---|---|
| pending | Assigned, not started | slate (list chip: faint) |
| in_progress | In progress | slate |
| done | Done, not yet submitted | slate |
| pending_review | Waiting for your review | amber |
| needs_redo | Sent back for redo | clay |
| approved | Approved | moss |
| cancelled | Cancelled | clay |

Submitting needs **at least one photo**. Overdue tasks are **escalated** to the landowner automatically.
Tasks raised by the system, rather than a person, are labelled by their source: "Satellite triggered",
"From calendar", "Weather", "Disease scan". Give them a distinct but quiet treatment.

---

## 4. Pages to design

### 4.1 Task list (landowner): `Tasks` tab
Today: kicker "OPERATIONS", title "Tasks", buttons **Report** (outline) and **+ New** (primary).
- **Review banner** at the top when anything waits on the landowner (brassWash): "2 tasks are waiting
  for your review · *Irrigate block C · 3 proof photos*" ›
- **Filter tabs with counts**: All · Assigned · Review · Closed.
- **Task card**: status chip + "HIGH PRIORITY" kicker, title, parcel (📍), manager (👤), then a footer
  that depends on the state:
  - waiting for review → **Review proof · 3** (primary) + **Details** (outline)
  - approved → 🔒 "APPROVED — LOCKED"
  - otherwise → "VIEW DETAILS ›"
- Empty states: "No tasks yet · Tap NEW to give your manager a task." / "Nothing here."
- Pull to refresh.

**Ideas welcome:** due date and overdue on the card (it isn't shown today), the source of system-raised
tasks, job progress (2/4 jobs done), grouping by parcel or by day.

### 4.2 Create task (landowner) — **main focus**
Today: header "Create task", a sticky bottom button **Create & assign task** (56px, forest).
1. **Templates row**: **Use a template** (opens a bottom sheet listing saved templates with title,
   priority and an instructions preview, plus delete) and **Save as template**. Hint: "A template keeps
   the title, instructions, definition of done and priority. The parcel, person and date are chosen each
   time."
2. **Card 1, What needs doing**: Task title (hint "e.g. Apply potassium spray"), Instructions (multiline,
   "Quantities, method, anything the manager needs…"), **What does done look like?** with the helper
   text "Shown to whoever reviews the work. Optional, but a task without it can only be judged on how it
   looks in a photo." (hint "e.g. All 12 acres sprayed, no runoff into the channel").
3. **Card 2, Where and who**: Parcel picker (pre-selected if there is only one), then Assignee: the
   managers on that parcel, or **Unassigned**. Its states must be designed:
   - no parcel yet: "Pick a parcel first — only its managers can be assigned."
   - loading: "Loading managers…"
   - none: "No managers on this parcel yet. The task will be created unassigned and you can assign it later."
   - failed: "Could not load the managers on this parcel. You can still create the task unassigned."
4. **Card 3, When**: Priority (High / Medium / Low chips), Due date (date picker, from today, shown as
   "5 Dec"), **Repeat** chips Once / Daily / Weekly / Monthly. When repeating, explain: "the next one is
   created when this one is approved or cancelled, counted forward from the due date above so a late
   approval does not drag the schedule with it."
- Inline error notice above the button. Errors come back per field (title, parcel, assignee, due date).
- **Manager variant**: the same fields in one column, rounded corners. If the landowner has turned off the
  manager's right to create tasks on that parcel, the form says so and the button is disabled. Design
  that blocked state.
- Success: toast "Task created & assigned to Imran Khan", then back to the list.

### 4.3 Edit task (landowner) — **needs the most design work**
Today it is a **plain Material bottom sheet** that does not match the rest of the app: "Edit task",
Title, Instructions, Success criteria, priority choice chips, "Set a due date" text button, **Save
changes**. Redesign it so it matches the create form: a full screen or a styled sheet, your choice.
- Editable: title, instructions, success criteria, priority, due date, **assignee** (the backend allows
  reassigning, but the current sheet doesn't offer it; the landowner only).
- Not editable: parcel, repeat.
- Only allowed while the task is **with the manager** (pending, in progress, done, sent back). Approved
  and cancelled tasks are read-only.
- Only changed fields are sent. On save: toast "Task updated — the manager has been told".
- Consider showing that the manager will be notified **before** saving, and a "discard changes?" guard.

### 4.4 View task (landowner): one screen, three stages
Header "Task", or "Review task" when it is waiting on them.
Top: status chip, title, kicker "PARCEL — MANAGER", the source.
Sections, in today's order:
1. **Sent-back banner** (clay) when needs_redo: "You sent it back: <reason>".
2. **Photo proof**: a grid of photos with captions ("3 photos · tap one to see it full size"), or "No
   photos yet. The manager adds them before submitting."
3. **Success criteria**, or when none was set: "No success criteria were set for this task. Judge it on
   the instructions and the proof above."
4. **Instructions given** (+ Maps chip).
5. **Jobs · 2 of 4 done**: each job with a tick and the worker's name or "Unassigned".
6. **History**: the log that can never be edited, "5/12 14:30 · Photo added". Event labels: Task created,
   Task edited, Work started, Marked done, Submitted for your review, Approved, Sent back, Photo
   added/removed, Job done/reopened, Job given to a worker, Escalated — overdue, Zone scanned.
7. **Comments**: a thread with the manager (1–1,000 characters, can be reported).

Bottom actions depend on the stage:
- **With the manager** → **Delete** (only a task the landowner made with no work on it; otherwise it
  becomes **Cancel task** with the explanation "Cancelling stops it and keeps its photos and history")
  + **Edit task** (primary).
- **Waiting for review** → **Needs redo** + **Approve task** (primary). Tapping Needs redo shows a
  required field "What needs redoing (required)" ("Explain what needs to be redone…", at least 3
  characters) and swaps the buttons to **Back** / **Send back**. Note: "This decision is written to the
  immutable activity log with a timestamp."
- **Approved / cancelled** → no actions, a locked record.

Confirmation dialogs: "Delete this task? It is removed and the manager is told. This cannot be undone."

### 4.5 View task (manager)
Header "Task", "FROM LANDOWNER" kicker, "PARCEL — due 5 Dec", an **Assign** shortcut, Instructions with
**Open in Google Maps** and (satellite tasks) **Scan this zone for disease**, **Subtasks** with
**Add subtask** (dialog: heading + details) and **Give to a worker** (sheet listing the parcel's workers;
empty: "No workers on this parcel yet. Add one from the Workers tab."), **Worker photo proof**,
**Photo proof** with **Take photo** (remove your own photo: "Remove this photo?"), **Note for the
landowner** ("What was done (optional)"), then **Submit for review**. When sent back, show the
landowner's reason prominently.

### 4.6 Job view (worker): optional, lower priority
"My Tasks" list, then a job: numbered **steps**, each ticked in order (a locked step says "Finish the step
above first"), "Get directions", then **Take a photo of the finished work** ("GPS & TIME STAMPED
AUTOMATICALLY"; before the last step: "Finish every step, then take the photo"), then **Mark done**.
Photo states: sent · "saved — it will be sent when there is signal" (offline) · "taken outside the farm —
your manager will see that". Status lines: "Marked done — your manager will check it", "Approved by
landowner". **Must work in Urdu, right to left.**

---

## 5. Constraints to respect

- **Never let the phone decide** what the server decides: area, timestamps, who may assign. The UI only
  reflects it.
- The history log and photo proof are **evidence**. They cannot be hidden, edited or reported. Make them
  feel permanent.
- Assignees are always **people on that parcel**. Never show a global people picker.
- Offline is real (fields have weak signal): the worker's actions queue and send later. Show a "queued"
  state, not an error.
- No new external services or icon packs beyond Material icons.
- Tap targets ≥ 44px. Workers: ≥ 56px for primary actions.

---

## 6. What to hand back

1. Task list (landowner), with the review banner and one card in each state, plus the empty state.
2. Create task (landowner): default, filled, the assignee states, the error state, the templates sheet.
3. Create task (manager): the rounded variant, plus the blocked state.
4. **Edit task**, redesigned, including the reassign picker and the discard guard.
5. View task (landowner) × 3: with manager · waiting for review (including the needs-redo open state) ·
   approved/locked.
6. View task (manager): in progress, with jobs and photos.
7. (Optional) Worker job view, in English and Urdu.

Give the colour and type tokens per screen, so they can be mapped back to `AppColors` / `AppText` in
`cropsify/lib/theme.dart`.
