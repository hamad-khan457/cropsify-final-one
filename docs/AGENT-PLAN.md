# Plan: the autonomous farm agent (SRS BO-7, BO-10)

Status: **built 2026-12-05, off by default.** Switch it on in Settings → Agents (`ai_agent_enabled`;
it runs in shadow until `ai_agent_live` is on too); approved plan: one week in shadow first. Evaluation (prompt agent-v2, Gemini 3.5 Flash-Lite): 21 of the first 25 scenarios and 8 of 10 held-out ones
right (83% overall), every miss on the cautious side; checked end to end with the real model in shadow and
live (AGENT-IMPLEMENTATION.md §8.7). The chat assistant (M9) is built and is not part of
this plan. How it is built (stack, contracts, files, sessions):
[AGENT-IMPLEMENTATION.md](AGENT-IMPLEMENTATION.md). Read with [GOAL.md](GOAL.md) and
[SRS-COVERAGE.md](SRS-COVERAGE.md) (section *Farm agents*).

## In one paragraph

One LLM agent that **wakes on triggers, not on chat**. It checks a parcel through tools (tasks,
weather, satellite, budget, the crop plan with its guide and current stage), decides what should
change, and acts through write tools: create, update or remove tasks, and notify people. Every write
passes a **policy check written in code**, which decides whether the agent may do it alone, needs the
landowner's approval, or may not do it at all. It works **on top of** the four rule-based agents:
it enriches their tasks instead of duplicating them, and fills the gaps rules can't cover.

**Rule for the whole design:** rules decide **when** the agent wakes; the LLM decides **what** to do;
code decides **whether it may**.

---

## 1. What wakes the agent up (the triggers)

| Trigger | When | Where it hooks in (existing code) |
|---|---|---|
| **Daily farm review** | every morning at 6:00 AM PKT, each parcel with an active plan | new job beside `daily_briefings` (`jobs/index.js`) |
| **Crop stage changed** | the stage today differs from yesterday's (e.g. development → mid-season) | the daily review, from `weather.advisory.stageOn` |
| **Weather alert** | a warning or severe alert raised | after alert evaluation in `poll_weather` (every 30 min) |
| **Heavy rain recorded** | rain in the last 24 h ≥ 10 mm (admin setting) | `poll_weather`, from `weather_observations` / history |
| **Satellite stress found** | a new stressed zone | after `riskService.recordAndAssign` in `jobs/satellite.jobs.js` |
| **Task overdue** | past due plus the grace period | after `escalateOverdueTasks` (`jobs/task.jobs.js`, every 30 min) |
| **Budget threshold crossed** | an approved expense pushes spending past the budget's alert % | in `finance.approveExpense` (the threshold check already exists) |
| **Run agent now** | a button for the landowner, and an admin "simulate trigger" for testing and the demo | new endpoints |

Each trigger **queues** one agent run for one parcel with a reason ("rain 18 mm recorded on North
field"). The same trigger for the same parcel on the same day queues once; triggers for one parcel
within the hour are merged into one run. A queue job runs them **one at a time**, so the hooks never
slow the weather or satellite jobs, and the model's rate limits are respected.

## 2. One run, step by step

```
Trigger (e.g. 18 mm rain on North field)
  → LLM reads the trigger + the tool list
  → calls tools: get_tasks, get_weather, get_crop_plan (stage + guide), get_budget, get_satellite
  → decides: "irrigation task due tomorrow is no longer needed"
  → acts through a write tool → the policy check decides: do it now / ask the landowner / refuse
  → notification sent → everything recorded with its reason
```
At most **4 LLM rounds** and **3 actions** per run. "Nothing needs doing" is a valid and common
outcome, and it is recorded too.

## 3. The tools

| Tool | Kind | What it gives or does |
|---|---|---|
| `get_tasks` | read | the parcel's open and recent tasks, with source, due date, priority and history |
| `get_weather` | read | 7-day forecast, rain in the last 24 h, open alerts, crop advisory, irrigation plan |
| `get_satellite` | read | latest NDVI and NDMI, band, age of the reading, stressed zones and their tasks |
| `get_budget` | read | allocated, spent, pending, remaining, % used |
| `get_crop_plan` | read | crop, sowing and harvest dates, **current stage (day N of M)**, next activities with the crop guide's steps |
| `create_task` | write | new task for the parcel's manager, with a category (check, scouting, irrigation, spray, fertiliser, labour, other) |
| `update_task` | write | move the due date, raise the priority, add context to the instructions, reassign |
| `cancel_task` | write | cancel (or delete, when the service allows) a task that is no longer needed |
| `notify` | write | an information-only message to the manager or landowner |

## 4. What it may do alone, what needs approval, what it may never do

Enforced in code (`agents.policy.js`), never left to the model:

| Action | Policy |
|---|---|
| Read any tool | ✅ alone |
| **Create** a check or scouting task (no cost), for the parcel's manager, when no similar open task exists | ✅ alone |
| **Move a task's due date** by up to 3 days (rain, heat) | ✅ alone, manager notified |
| **Raise a task's priority** | ✅ alone |
| **Add context** to a task's instructions (as a note in its history) | ✅ alone |
| **Notify** the manager or landowner (information only) | ✅ alone, max 3 per parcel per day, quiet hours respected |
| **Create a task that costs money** (spray, fertiliser, labour, irrigation) | 🟡 landowner approves |
| Move a due date by more than 3 days | 🟡 landowner approves |
| **Cancel or delete** a task | 🟡 landowner approves |
| **Reassign** a task | 🟡 landowner approves |
| Anything when the budget is already over | 🟡 landowner approves |
| Approve expenses, change budgets, delete system tasks, edit history | ❌ never (no such tool) |

**Cost is decided by code, not by the model's label:** a task whose title or instructions mention
spray, urea, DAP, fertiliser, pesticide, labour or diesel (English and Urdu words) needs approval even
if the model labels it "check".

**Approval works by push:** "Agent wants to cancel *Irrigate North field*: 18 mm rain fell yesterday.
Approve / Reject." Tapping it opens the **Agent inbox**: pending approvals, and everything the agent
did with its reason. An approval left unanswered expires after 24 hours, or sooner if the task's own
date passes.

## 5. Realistic examples

1. **Stage change (daily review):** wheat enters mid-season, day 62.
   - `get_crop_plan`: the guide says second irrigation plus urea at this stage. `get_tasks`: neither
     exists. `get_weather`: 15 mm rain tomorrow. `get_budget`: 82% used.
   - It proposes "Apply urea after the rain, Sunday 7 Dec". Urea costs money, so the landowner
     approves, and the manager is notified.
2. **Heavy rain:** 18 mm fell.
   - `get_tasks`: an irrigation task is due tomorrow.
   - It moves the task 3 days later by itself and notifies the manager. If the rain was very heavy,
     it asks the landowner to cancel the task instead.
3. **Satellite stress:** the existing rule agent has already created the investigation task.
   - It does not duplicate it. It calls `get_weather` and `get_crop_plan`, adds context to that task
     ("no rain 9 days, mid-season, check the watercourse first"), and sends the landowner a plain
     explanation.
4. **Overdue + heat:** the spray task is 2 days overdue and 41 °C is forecast.
   - It raises the priority, adds "spray before 9 AM" to the instructions and notifies the manager.

## 6. Working alongside the existing rule agents

The four rule agents (disease response, irrigation, disease watch, satellite recovery) and the risk
agent keep running unchanged. The LLM agent:
- **enriches their tasks** with context instead of creating duplicates;
- **fills the gaps rules can't cover:** following the crop guide stage by stage, combining signals
  (rain + task + stage), decisions that weigh the budget;
- **cleans up tasks that are no longer needed** (rain made the watering pointless; after harvest,
  scouting is pointless). This is the realistic use for "remove task".

If the model or its key is unavailable, the agent simply doesn't run. The rule agents still do.

## 7. Safety for autonomy

- **Duplicate check:** one action per parcel, category and week. The policy compares open tasks and
  the agent's recent actions before anything is created.
- **Limits:** 3 actions and 4 LLM rounds per run; 3 notifications per parcel per day.
- **Every action carries its reason,** written into the task's history and the run record. Tasks show
  the source "AI agent".
- **Every number in a reason must appear in the tool results** (the existing number check), so
  "18 mm rain" can't be invented.
- **Shadow mode first:** the agent only records what it *would* do, until you switch it to live.
- **One-tap undo:** the landowner can cancel any agent task.
- **Off switch:** admin settings, `off / shadow / live`.
- **For the demo:** "Run agent now", plus an admin "simulate trigger" (e.g. "18 mm rain on North
  field"), because you can't wait for real rain on viva day.

---

## 8. What is already present

| Piece | Where |
|---|---|
| Rule agents, job scheduler with `job_runs`, admin switches (group *Agents*) | `modules/agents/`, `jobs/index.js`, `settings.service.js` |
| The trigger points | `poll_weather`, `poll_satellite` (`recordAndAssign`), `escalateOverdueTasks`, `finance.approveExpense` (threshold check), `stageOn` |
| Services the read tools wrap, each with its own access rules | `task`, `weather` (`forParcel`, `cropAdvisory`, `irrigationPlan`), `satellite.parcelHealth`, `finance.summary`, `plan` (`listPlans`, `getPlan`) |
| System-side task actions | `task.createAgentTask`, `moveAgentTaskDue`, `addAgentNote`; `changeStatus` / `deleteTask` for approved removals |
| Notifications with quiet hours by type | `notifications.notify`, `TYPES` |
| Model client with a provider chain and JSON mode | `ml/assistant-service/app/services/llm.py` |
| Number check | `ml/assistant-service/app/services/number_check.py` |
| Safe retries | `middleware/idempotency.middleware.js` |

## 9. What was missing (all built 2026-12-05)

- **Tool calling in the model client:** `llm.py` sends no `tools` and reads only text.
- **A service endpoint for one agent step:** `POST /agent/step`.
- **Backend:** tool registry, policy check, run queue and runner, trigger hooks, `setAgentTaskPriority`
  (raising priority on a system task has no helper yet).
- **Database:** `agent_runs`, `agent_steps`, `agent_actions`; `ai_agent` added to the `tasks.source`
  CHECK (migration 014 allows only landowner, manager, calendar, satellite, weather, disease); new
  notification types `agent_action`, `agent_approval`.
- **App:** Agent inbox screen, approval push routing, "Run agent now" button.
- **Admin panel:** agent runs page, simulate trigger, mode setting.
- **Evaluation:** trigger scenarios with expected actions.

## 10. Time (with Claude Code)

| # | Session | Days |
|---|---|---|
| 1 | Groundwork: free Gemini key, tool-calling test on 20 trigger scenarios, pick the model | 1–1.5 |
| 2 | Tool calling in `llm.py` | 0.5–1 |
| 3 | `POST /agent/step` in the assistant service | 0.5–1 |
| 4 | Tools (5 read, 4 write) + migration 068 | 1.5–2 |
| 5 | Policy check, duplicate check, limits, runner, shadow mode, settings | 1.5–2 |
| 6 | Triggers: queue, daily review, stage change, rain, alert, satellite, overdue, budget | 1.5–2 |
| 7 | Approvals: push, approve / reject, expiry | 1 |
| 8 | App: Agent inbox, push routing, "Run agent now" | 1.5–2 |
| 9 | Admin: runs page, simulate trigger | 0.5–1 |
| 10 | Evaluation, shadow review, docs | 1–1.5 |
| | **Total** | **10–14.5 days, about 2–3 weeks** |

Model use: about 20 parcels × (30 daily reviews + ~8 events) × 3–4 calls ≈ **2,500 calls a month**
(~85 a day). That is within a free Gemini key for development and the demo (check your own limits
at aistudio.google.com/rate-limit), and about $5–10 a month on Gemini 3.5 Flash-Lite when paid.

## 11. Decisions (approved 2026-12-05)

1. Heavy-rain threshold: **10 mm** in the last 24 hours (`ai_agent_rain_mm`, admin can change it).
2. Daily review time: **6:00 AM PKT** (`ai_agent_review_hour_pkt`).
3. Language of agent-written tasks and notifications: **each recipient's own language** (`users.lang`).
4. Shadow mode before live: one week on real farms; a few days on the test farm before the demo.
