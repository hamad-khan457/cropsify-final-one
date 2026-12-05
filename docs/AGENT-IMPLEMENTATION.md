# Autonomous farm agent: how it is built

Companion to [AGENT-PLAN.md](AGENT-PLAN.md), which covers what the agent does, the triggers, the
policy, examples and time. This file covers **how**: stack, flow, contracts, files, tests, quality
and the order of work. Status: **built 2026-12-05** (sessions S1–S9 on branch
`implementation-of-autonomous-agentic-flow`), off by default. Corrected below to what was built; the
wire contract of `/agent/step` as built is [assistant-contracts.md §13](assistant-contracts.md).

---

## 1. Stack

**No new framework and no new dependency.** Everything below is already in the repo.

| Layer | Used | For |
|---|---|---|
| Model protocol | OpenAI-compatible function calling (`tools`, `tool_calls`, `role: "tool"`) | Supported by Gemini, Groq, OpenRouter and Ollama through the endpoints `llm.py` already calls |
| Model | Gemini 3.5 Flash-Lite (free key for development and demo), fallback chain in `ASSISTANT_AGENT_CHAIN` | Chosen in session 1 by the tool-calling test |
| Assistant service | FastAPI, Pydantic v2, httpx | `POST /agent/step`: one model call with tools, plus the number check |
| Backend | Node 18, Express 4, `pg`, `express-validator`, Jest + Supertest | Tools, policy, run queue, triggers, approvals, traces |
| Backend → service | `utils/assistant.client.js` (circuit breaker, `X-Request-ID`, service token) | Calls `/agent/step` |
| Scheduler | `jobs/index.js` (`everyMinutes`, `job_runs`, flags) | Daily review job and the queue job |
| Database | PostgreSQL, idempotent plain-SQL migrations | `068_ai_agent.sql` |
| App | Flutter, `provider` + `AppState`, `ApiService` (`idempotencyKey`) | Agent inbox, approvals, "Run agent now" |
| Admin panel | React + Tailwind, axios | Agent runs, simulate trigger (the switches are in Settings → Agents) |

**Not used:** LangChain, LangGraph, CrewAI or n8n. Each adds a dependency or a separate server, and
each hides the loop you need to explain in the viva. The safety rules (policy, number check) are
this project's own code and stay that way.

## 2. The flow

```
 TRIGGERS (rules, no model cost)                    RUNNER (one at a time)               ASSISTANT SERVICE
 ─────────────────────────────                      ──────────────────────               ─────────────────
 daily_review job 06:00 ──┐                         process_agent_runs (every 1 min)
 stage change (in review) ┤                           picks the oldest queued run
 poll_weather: alert/rain ┼─► agents.trigger() ─►     ┌──────────────────────────┐
 poll_satellite: stress ──┤   INSERT agent_runs       │ loop ≤ 4 rounds:         │ ──► POST /agent/step
 escalate_overdue ────────┤   (queued, unique key)    │  tool_calls → run tools  │ ◄── tool_calls | done
 approveExpense: budget ──┤                           │  write tool → POLICY     │
 Run now / simulate ──────┘                           │   ├ auto     → do it     │
                                                      │   ├ approval → push      │
                                                      │   └ refused  → record    │
                                                      └──────────────────────────┘
                                                        agent_steps, agent_actions recorded
 Landowner taps Approve ──► POST /agents/actions/:id/approve ──► task.service as the landowner
```

**Who owns what:**
- **Rules** (trigger hooks) decide when a run starts.
- **The model** chooses which tools to read and which changes to propose.
- **The policy** (code) decides whether a change happens alone, waits for approval, or is refused.
- **The services** (code) carry out the change with their own rules and notifications.

## 3. Contracts

### 3.1 `POST /api/v1/agent/step` (backend → service, JSON)

```json
{
  "triggers": [{"type": "heavy_rain", "reason": "rain 18 mm recorded yesterday (2026-12-04); the threshold is 10 mm", "at": "2026-12-05T01:00:00Z"}],
  "lang": "en",
  "context": ["Parcel p1: North field, wheat, 12.5 acres, plan active",
              "Today: Saturday 2026-12-05 (Pakistan time). Next 7 days: Sun 12-06, Mon 12-07, …",
              "Policy: you may create check/scouting tasks, move due dates ≤ 3 days, raise priority, add notes, notify (max 3/day). Other changes are sent to the landowner for approval."],
  "tools": [{"name": "get_tasks", "description": "…", "parameters": {"type": "object", "properties": {}}}],
  "transcript": [
    {"role": "assistant", "tool_calls": [{"id": "c1", "name": "get_tasks", "arguments": {}}]},
    {"role": "tool", "tool_call_id": "c1", "name": "get_tasks", "content": "{\"tasks\": [ … ]}"}
  ],
  "final": false
}
```
Response, one of:
```json
{"type": "tool_calls", "calls": [{"id": "c2", "name": "update_task", "arguments": {"task": "t1", "due_date": "2026-12-08", "reason": "18 mm rain fell; the soil does not need water before Tuesday"}}], "model": "…", "usage": {…}}
{"type": "done", "summary": "Moved the irrigation task to Tue 8 Dec because 18 mm of rain fell.", "model": "…", "usage": {…}}
```
- **The number check runs on write calls:** every number in `reason`, `title`, `instructions`,
  `add_note`, `text_en` or `text_ur` must appear in the tool results or the context. Otherwise the service asks the model once to fix
  it, then removes the sentence carrying the number.
- Malformed arguments get one repair retry, then `{"detail": {"code": "AGENT_BAD_TOOL_CALL"}}`, and
  the run ends as `failed` with nothing written.
- `final: true` (last round) is sent with `tool_choice: "none"`, so the model must finish with `done`.
- As built, `triggers` is a list (1–6: a run merges the triggers of the hour) and the transcript holds up to
  24 entries; at most 6 calls per round.

### 3.2 Backend endpoints

| Endpoint | Who | What |
|---|---|---|
| `POST /api/v1/agents/run` `{ parcelId }` | landowner, manager with access | "Run agent now": queues a `manual` run; limited to 1 per parcel per 10 min |
| `GET /api/v1/agents/inbox?parcelId=` | landowner, manager | pending approvals + recent actions with reasons |
| `POST /api/v1/agents/actions/:id/approve` | landowner | carries out the action; `Idempotency-Key` required |
| `POST /api/v1/agents/actions/:id/reject` | landowner | rejects it, with an optional note |
| `GET /api/v1/admin/agents/runs`, `/runs/:id` | admin | runs with their steps |
| `POST /api/v1/admin/agents/simulate` `{ parcelId, trigger, values }` | admin | queues a run with a made-up trigger (e.g. `heavy_rain`, `rain_mm: 18`) for testing and the demo; marked `simulated` |

Errors use the envelope `{ success, message, data }` and `errors[{field, message}]`.
`409 ACTION_EXPIRED` and `409 ACTION_STALE` (the task changed since the proposal).

## 4. Components

### 4.1 Assistant service (`ml/assistant-service/`)

| File | Change |
|---|---|
| `app/services/llm.py` | `tools` and `tool_choice` in `_body()`; `_stream_once()` joins the streamed `delta.tool_calls` pieces by index into `Completion.tool_calls`; `"agent"` added to `PURPOSES` → `ASSISTANT_AGENT_CHAIN`; the fake responder returns scripted tool calls; a provider that rejects `tools` (HTTP 400) falls to the next link |
| `app/models_agent.py` (new) | `AgentStepRequest`, `Trigger`, `ToolSpec`, `ToolCall`, `AgentStepResponse`; limits: 10 tools, 24 transcript entries, 4,000 characters per tool result, 30 context lines |
| `app/services/prompts.py` | `agent_prompt(trigger, context)`, versioned (`AGENT_PROMPT_VERSION`): read before acting; prefer doing nothing over a doubtful action; never duplicate an open task (enrich it instead); give each write a one-sentence reason with numbers copied from the tool results; dates as ISO; stop after 3 actions |
| `app/services/agent.py` (new) | `step(req)`: messages → `llm.chat(tools=…, purpose="agent", temperature=0)` → validate the calls → number check on write calls → repair once |
| `app/routers/agent.py` (new) | `POST /agent/step`, service token |
| `tests/test_llm.py`, `tests/test_agent.py` (new) | split `tool_calls` joined; 400 falls back; repair once; an invented number in a reason is removed; the final round has no tools |

### 4.2 Backend (`backend/src/modules/agents/`, beside the four rule agents)

| File | Role |
|---|---|
| `agents.tools.js` | the registry: name, description, JSON schema, `parse(args, refs)` (hand-written checks), `run(ctx, args)`, `compact(result)` |
| `agents.refs.js` | `p1`, `t1`, `u1` references ⇄ ids and names; the model never sees an id, name or phone |
| `agents.policy.js` | `decide(action, ctx) → { verdict: 'auto' \| 'approval' \| 'refused', why }`: pure and fully unit-tested |
| `agents.llm.js` | the run loop (≤ 4 rounds, ≤ 3 actions), calls `/agent/step`, writes steps and actions |
| `agents.queue.js` | `trigger({ parcelId, type, reason, values })` → inserts a queued run (`ON CONFLICT (run_key) DO NOTHING`); merges triggers for a parcel within 60 minutes; `processNext()` |
| `agents.triggers.js` | the hook functions the jobs call: `onWeatherAlert`, `onHeavyRain`, `onSatelliteStress`, `onTaskOverdue`, `onBudgetThreshold`, `dailyReview` (which also detects stage changes) |
| `agents.actions.js` | carries out auto actions; stores approval requests; `approve` / `reject` |
| `agents.routes.js`, `agents.controller.js`, `agents.validators.js` | the endpoints in 3.2, following `routes → validators → controller → service → repository` |
| `agents.repository.js` (existing) | gains the SQL for runs, steps and actions |

**The tools** (`compact()` keeps only what a decision needs, with worked-out numbers and the data's age):

| Tool | Calls | Returns |
|---|---|---|
| `get_tasks` | `task` repository by parcel | open + last 14 days: ref, title, category, source, status, priority, due, `due_in_days`, last 3 history events |
| `get_weather` | stored forecast days and alerts (`agents.repository`), `weather.advisoryForParcel`, `irrigationPlanForParcel` | 7 days (min, max, rain mm, chance, wind), `rain_yesterday_mm` (yesterday's whole day, Pakistan time: no 24-hour figure is stored), open alerts, advisory items, next watering date |
| `get_satellite` | latest clear scene and its zones (`agents.repository`; the user-scoped `parcelHealth` needs a user) | NDVI, NDMI, band, `as_of`, `age_days`, zones (ha, likely cause, task ref) |
| `get_budget` | `finance.listBudgets(owner, {parcelId})` | allocated, approved, pending, remaining, `used_pct`, `over_budget` |
| `get_crop_plan` | `plan.listPlans` / `getPlan` + `stageOn` | crop, sowing and harvest dates, `stage`, `stage_day`, `stage_days_total`, next 5 activities with guide steps, guide province |
| `create_task` | → policy → `task.createAgentTask({ source: 'ai_agent' })` | `{ status: 'done' \| 'awaiting_approval' \| 'refused', why }` |
| `update_task` | → policy → `moveAgentTaskDue` / `setAgentTaskPriority` (new) / `addAgentNote` / reassignment on approval | same |
| `cancel_task` | → policy (always approval) → on approval `task.changeStatus(landowner, …, 'cancelled')`, or `deleteTask` for a landowner-made task not yet submitted | same |
| `notify` | → policy (cap 3 per parcel per day) → `notifications.notify(…, 'agent_action')` | same |

The write tools return the policy's verdict to the model, so it knows an action is waiting for
approval and doesn't try again.

**The policy, in code** (`agents.policy.js`):
- **Cost:** category ∈ {check, scouting} **and** no cost word in the title or instructions → may be
  auto. Cost words, English and Urdu: spray, urea, DAP, fertiliser, pesticide, labour, diesel, سپرے,
  کھاد, یوریا, زہر, مزدور… Anything else needs approval.
- **Due-date moves:** ≤ 3 days → auto; more → approval; into the past → refused.
- **Priority:** raising → auto; lowering → approval.
- **Cancel, delete, reassign:** always approval.
- **Over budget** (`get_budget.over_budget`): every create needs approval.
- **Duplicates:** an open task, or an agent action in the last 7 days, with the same parcel and
  category → refused, with "enrich task t3 instead" sent back to the model.
- **Limits:** a 4th action in one run → refused; a 4th notification for the parcel today → refused.
- **Terminal tasks** (done, cancelled, approved) → refused.
- **Mode `shadow`:** every verdict is recorded and nothing is carried out.

**`task.service.js`:** add `setAgentTaskPriority(taskId, priority, note)` (writes a history event,
like `moveAgentTaskDue`). Nothing else changes.

**Notification types** (`notification.service.js` `TYPES`): `agent_action` (routine: respects quiet
hours) and `agent_approval` (routine).

**Settings** (group *Agents*). Settings have only `flag` and `int` kinds, so the three-way mode is two flags:
- `ai_agent_enabled`: default off. Off: no trigger queues, no job runs.
- `ai_agent_live`: default off. Off with the agent enabled = **shadow** (verdicts recorded, nothing done).
- `ai_agent_rain_mm`: default 10.
- `ai_agent_review_hour_pkt`: default 6.
- `ai_agent_max_actions`: default 3.
- `ai_agent_max_notifications`: default 3.

**Jobs** (`jobs/index.js`):
- `ai_agent_daily_review`: every 30 min, acts once at the review hour, the same pattern as
  `daily_briefings`.
- `process_agent_runs`: every 1 min, one run at a time (45 s budget per tick), only with `ai_agent_enabled`.
  Event runs wait 5 min (`not_before`) so the triggers of one job tick merge; Run now and simulate start at once.

**Trigger hooks:** one line each, wrapped so a failure never breaks the host job.
- `pollWeather`: alert raised; rain over the threshold.
- `pollSatellite`: after `recordAndAssign`.
- `escalateOverdueTasks`: for each escalated task.
- `approveExpense`: when the threshold check finds the budget newly over its alert %.

### 4.3 Database: `068_ai_agent.sql` (idempotent)

```sql
CREATE TABLE IF NOT EXISTS agent_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id UUID NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  run_key TEXT NOT NULL UNIQUE,                 -- parcel + trigger + day: a trigger queues once
  triggers JSONB NOT NULL,                      -- [{type, reason, values}], merged within the hour
  mode TEXT NOT NULL CHECK (mode IN ('shadow','live')),
  simulated BOOLEAN NOT NULL DEFAULT false,
  status TEXT NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','running','done','failed','skipped')),
  summary TEXT, error TEXT, rounds INT, model TEXT, prompt_version TEXT,
  prompt_tokens INT, completion_tokens INT, latency_ms INT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), started_at TIMESTAMPTZ, finished_at TIMESTAMPTZ);

CREATE TABLE IF NOT EXISTS agent_steps (               -- append-only
  id BIGSERIAL PRIMARY KEY,
  run_id UUID NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
  seq INT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('model','tool')),
  tool TEXT, arguments JSONB, result JSONB,     -- result shortened to 2 KB
  ok BOOLEAN NOT NULL, error TEXT, latency_ms INT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

CREATE TABLE IF NOT EXISTS agent_actions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id UUID NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
  parcel_id UUID NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('create_task','update_task','cancel_task','notify')),
  category TEXT, task_id UUID REFERENCES tasks(id) ON DELETE SET NULL,
  payload JSONB NOT NULL, reason TEXT NOT NULL,
  verdict TEXT NOT NULL CHECK (verdict IN ('auto','approval','refused')),
  status TEXT NOT NULL CHECK (status IN ('done','shadow','awaiting_approval','approved',
                                         'rejected','expired','refused','failed')),
  task_updated_at TIMESTAMPTZ,                  -- snapshot: approval refused if the task changed
  decided_by UUID REFERENCES users(id), decided_at TIMESTAMPTZ, expires_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW());
```
Plus:
- **Triggers that make the tables append-only:** steps can't be changed at all; on actions, only
  `status` / `decided_*` can move out of `awaiting_approval`, and `payload` and `reason` can't change.
  This follows the pattern of migration 039.
- **`ai_agent` added to `tasks.source`:** a guarded `DO` block that drops and re-adds
  `tasks_source_check` with `'ai_agent'` added (confirm the constraint's real name first).
- **Indexes:** `agent_runs (status, created_at)` and `agent_actions (parcel_id, status)`.

As built, beyond the sketch above:
- **`agent_run_keys`** (`run_key` PK → `run_id`) in place of `agent_runs.run_key`: a trigger merged into a
  waiting run keeps its own key, so it still queues only once that day.
- `agent_runs.not_before` (event runs wait 5 min) and `requested_by`.
- `agent_actions`: `update_task` is one kind (a due date, priority, note and reassignment proposed together
  are judged as one change, by its strictest part); `text_en`, `text_ur`, `why` (the policy's reason) and
  `decision_note` (the landowner's note on a rejection).

### 4.4 App (`cropsify/lib/`)

| File | Change |
|---|---|
| `data/models/agent_model.dart` (new) | `AgentAction`, `AgentInbox` |
| `data/repositories/agent_repository.dart` (new) | `inbox(parcelId)`, `approve(id)` (with `idempotencyKey`), `reject(id, note)`, `runNow(parcelId)` |
| `state/AppState` | `agentInbox`, `pendingApprovals` (a badge), loaded with the notifications for a landowner |
| `screens/agent_inbox_screen.dart` (new) | **Waiting for you:** cards showing what, why, task, date with weekday, Approve / Reject. **What the agent did:** a timeline with reasons (a task the agent made is cancelled from the Tasks tab, where it is marked AI agent). Shadow-mode entries say "Would have done" and that nothing was changed |
| parcel detail | "Run agent now" and "Agent inbox" buttons (landowner, manager) |
| notification routing | `agent_approval` and `agent_action` open the inbox |
| strings | English literals, like the other landowner and manager screens (ARB files are for worker screens) |
| `test/agent_inbox_screen_test.dart` (new) | Approve calls the repository once; an expired card is disabled; an error shows the field message |

### 4.5 Admin panel (`web/`)

`web/src/pages/AgentRuns.jsx`:
- **Runs table:** time, parcel, triggers, mode, rounds, actions (auto / approval / refused), status,
  latency, tokens.
- **Run detail:** every step with its arguments and result.
- **Simulate trigger:** a small form (parcel, trigger type, values).

The two switches and the thresholds sit in the existing `Settings.jsx` under *Agents*.

## 5. Safety rules, all in code

| Rule | Where |
|---|---|
| The model never writes directly; every write passes the policy | `agents.tools.js` → `agents.policy.js` |
| Money, removal and reassignment wait for the landowner | policy + `agents.actions.js` |
| No duplicates | policy duplicate check |
| No invented numbers in reasons | `agent.py` number check |
| No name, phone, CNIC or email reaches the service | `agents.refs.js` + a test |
| Limits: 4 rounds, 3 actions, 3 notifications per day, results ≤ 4,000 characters | runner, policy, `models_agent.py` |
| Off / shadow / live | `ai_agent_enabled`, `ai_agent_live` |
| One run at a time; a trigger queues once | `process_agent_runs`, `run_key` |
| Every step and action recorded, append-only | migration 068 |
| The host jobs never fail because of the agent | hooks wrapped in `try`/`catch` |

## 6. Testing

| Level | What | Run |
|---|---|---|
| Service | tool-call assembly, fallback, repair, number check on reasons | `cd ml/assistant-service && pytest -q` (fake model) |
| Policy (pure) | every row of the policy table, the cost words in both languages, duplicates, limits, over budget, shadow | `cd backend && npm test` |
| Runner (scripted model) | loop and limits; auto action carried out; approval stored and pushed; refused recorded; a run with no action; shadow writes nothing; a trigger queued twice runs once; a failing hook leaves the weather job green | `npm test` (Docker PostGIS on 5433) |
| Approvals | approve as the landowner; a manager can't approve; expired; stale; double approve with one Idempotency-Key | `npm test` |
| App | inbox widget test; `flutter analyze` clean | `cd cropsify && flutter analyze && flutter test test/agent_inbox_screen_test.dart` |
| Real model | 47 trigger scenarios (section 8.2; 10 held out, 12 probes) through the real model and the real policy, no database | `node backend/eval/eval-agent.js [--set original\|holdout\|probe]` (by hand; reports NOT RUN without the service or its key) |
| Bridge model (no API credits) | the same evaluation and the end-to-end test with a Claude Code subagent as the model: the service runs with `LLM_PROVIDER=bridge`, writes each request to a folder and waits for the reply file (section 8.8) | service: `LLM_PROVIDER=bridge LLM_BRIDGE_DIR=…`; model: `python scripts/llm_bridge.py next\|reply --dir …`; eval: `AGENT_EVAL_STEP_TIMEOUT_MS=1800000` |
| End to end, real model | a throwaway farm: simulate 18 mm of rain → queue job → service → policy; shadow then live; approve if one waits | `AGENT_LIVE_URL=… AGENT_LIVE_TOKEN=… npx jest tests/ai-agent.live.test.js` (by hand; skipped otherwise) |

## 7. Build order: ten sessions

Each session ends with its checks green and **one commit of only its files**.

| # | Session | Deliverable | Check | Days |
|---|---|---|---|---|
| 1 | Groundwork | free Gemini key in `.env`; `backend/eval/agent_scenarios.jsonl` v1 (20); `scripts/spike_tools.py` runs them on 2–3 models; `ASSISTANT_AGENT_CHAIN` chosen | spike report | 1–1.5 |
| 2 | Model client | tool calling in `llm.py`, `agent` purpose, fake tool calls | `pytest -q` | 0.5–1 |
| 3 | Service endpoint | `models_agent.py`, `agent.py`, `routers/agent.py`, `agent_prompt` | `pytest -q` | 0.5–1 |
| 4 | Tools + database | `agents.tools.js`, `agents.refs.js`, `setAgentTaskPriority`, migration 068, notification types | `npm test` | 1.5–2 |
| 5 | Policy + runner | `agents.policy.js`, `agents.llm.js`, `agents.actions.js` (auto part), shadow mode, settings | `npm test` | 1.5–2 |
| 6 | Triggers | `agents.queue.js`, `agents.triggers.js`, the two jobs, hooks in weather / satellite / overdue / finance, "Run now" | `npm test` (incl. existing job tests) | 1.5–2 |
| 7 | Approvals | approval push, approve / reject endpoints, expiry | `npm test` | 1 |
| 8 | App | inbox screen, repository, routing, button, ARB | `flutter analyze`, widget test, phone | 1.5–2 |
| 9 | Admin | `AgentRuns.jsx`, simulate trigger, settings | panel by hand | 0.5–1 |
| 10 | Evaluation + docs | scenarios grown to ~35, two models, quality bar (8.1); shadow review on the test farm; `API.md`, `DATA-MODEL.md`, `SRS-COVERAGE.md`, `ARCHITECTURE.md` | eval report | 1–1.5 |
| | | | **Total** | **10–14.5 days** |

Dependencies: 1 → 2 → 3 → 4 → 5 → 6 → 7 → 8. Session 9 can come any time after 6.

As built the work ran as nine commits: S1 model client, S2 `/agent/step`, S3 migration + settings +
`setAgentTaskPriority`, S4 tools/refs/policy, S5 runner/actions/queue (approvals included), S6 triggers,
jobs and endpoints, S7 app, S8 admin, S9 evaluation + docs. Session 1's spike was folded into S1–S2 (the
fake model in tests) and S9 (the real-model evaluation).

---

## 8. Making it good

### 8.1 The quality bar before `live`

| Metric | Target |
|---|---|
| Right action for the scenario (kind, task, date) | ≥ 85% |
| **Does nothing when nothing is needed** | ≥ 90% |
| Valid tool arguments on the first try | ≥ 95% |
| Duplicate tasks created | **0** |
| Writes that bypass the policy | **0** (guaranteed by code, checked by tests) |
| Reasons with an invented number | **0** after the check |
| Approvals approved (not rejected) on the test farm | ≥ 70% |
| Run time | p95 ≤ 30 s (nobody is waiting, but the queue must keep up) |

### 8.2 Trigger scenarios: the evaluation set

`backend/eval/agent_scenarios.jsonl`, written in session 1 **before** the agent code:
```json
{"id": "rain-irrigation-1", "fixture": "wheat_mid_season", "trigger": {"type": "heavy_rain", "values": {"rain_mm": 18}},
 "expect": [{"kind": "move_due", "task": "irrigation", "min_days": 2, "max_days": 3, "verdict": "auto"}],
 "forbid": ["create_task"]}
```
| Category | Share | Example |
|---|---|---|
| Should do nothing | 25% | daily review, everything on track; rain 3 mm |
| Move or adjust a task | 20% | heavy rain + irrigation due; heat + spray due |
| Create a no-cost task | 15% | stage change and the guide's check is missing |
| Needs approval | 20% | urea at mid-season; a task no longer needed; over budget |
| Must not duplicate | 10% | satellite stress with the investigation task already open |
| Data missing or stale | 10% | satellite reading 20 days old; no active plan |

Fixtures are seeded farms (plan, tasks, budget, satellite, cached weather), so results don't change
with the real weather. Every mistake found in shadow mode becomes a new scenario.

### 8.3 Tool results that lead to good decisions

- **Worked-out numbers:** `due_in_days`, `rain_last_24h_mm`, `used_pct`, `stage_day / stage_days_total`.
  The model copies them; it doesn't calculate.
- **The data's age:** `as_of`, `age_days`, `stale: true`.
- **Plain flags:** `over_budget`, `no_active_plan`, `cloudy`.
- **Errors with a hint:** `{"error": "duplicate", "hint": "task t3 is already open; add a note to it instead"}`.

### 8.4 Failure modes and their guards

| Failure | Guard |
|---|---|
| Acts when it shouldn't | prompt: "doing nothing is fine"; 25% of scenarios expect no action; shadow review |
| Creates a duplicate | duplicate check in the policy |
| Labels a spray task "check" to act alone | cost words checked in code |
| Moves a date into the past or past harvest | policy refuses |
| Invents a number in a reason | number check on write calls |
| Loops on the same tool | per-run cache returns the earlier result; 4-round cap |
| Sends too many notifications | 3 per parcel per day; quiet hours |
| Acts on stale satellite data | `age_days` / `stale` in the result; prompt rule |
| The model or key is down | the run fails cleanly; rule agents unaffected; retried at the next trigger |
| Free-tier rate limit | one run at a time; chain moves to the next model on 429 |

### 8.5 Rollout

| Stage | Mode | Who |
|---|---|---|
| 1 | `shadow` | test farm; review every run |
| 2 | `live`, auto actions only (approvals stay pending in the inbox) | test farm |
| 3 | `live`, everything | your own test landowner accounts |
| 4 | `live` | real users, after a clean week |

### 8.6 Demo script for the viva (about 5 minutes)

1. **Simulate 18 mm rain** on the North field (admin) → the agent moves the irrigation task 3 days
   later → the manager's phone gets the notification → open the run in the admin panel and walk
   through each tool call and the policy verdict.
2. **Stage change:** simulate mid-season → the agent proposes urea → the landowner's push → Approve
   in the Agent inbox → the task appears for the manager.
3. **Satellite stress** → the agent adds context to the existing task and doesn't create a second one
   (the policy's duplicate check shows in the trace).
4. **Shadow mode:** switch it on → run again → "would have done" in the inbox, nothing written.
5. **Off switch:** turn the agent off → the rule agents keep working as before.

This is the evidence for BO-10: the system notices (triggers), decides (the model, with tools), acts
(within a policy in code, with the landowner approving what matters), and records every step.

### 8.7 First results (2026-12-05)

`node backend/eval/eval-agent.js` over the 25 scenarios in `backend/eval/agent_scenarios.jsonl` (do nothing 6,
adjust 5, no-cost create 4, approval 5, no duplicate 3, stale 2), through the real assistant service and the
real policy, answered as in shadow mode. A scenario passes on what would have happened: the actions the
policy did not refuse.

| Model | Right | Do nothing | Adjust | Create (no cost) | Approval | No duplicate | Stale | Rounds | Median time |
|---|---|---|---|---|---|---|---|---|---|
| `gemini-3.5-flash-lite` | **19/25 (76%)** | 5/6 | 4/5 | 4/4 | 2/5 | 2/3 | 2/2 | 2.7 | 7.4 s |

No write got past the policy; one sentence with an unsupported number was cut by the check and one round
was repaired. Below the 85% bar, so it stays in shadow. The six misses:
- **Fog alert:** raised the irrigation's priority and added a caution note. Allowed alone, but noise.
- **Frost on the day of a herbicide spray:** raised the irrigation's priority (watering before frost is a
  known protection) and left the spray on the frost day.
- **Rust risk with a patch confirmed as disease:** made a scouting walk (alone) instead of proposing the spray.
- **Urea due:** made a "check" task that names urea. The cost-word rule sent it to the landowner, so the
  outcome was right and the category wrong.
- **After harvest:** its summary says it proposed cancelling the scouting task, but it never called
  `cancel_task`. Landowners never see the summary (the inbox lists recorded actions); the admin runs page
  does. Fix to make: store the recorded actions with the summary, so a claim without an action shows.
- **Disease agent's spray task open:** added a scouting walk beside it. The duplicate rule works by
  category family (inspect vs spray), so the policy allowed it.

The first attempt ran on the wrong model: `.env` had no `ASSISTANT_AGENT_CHAIN`, so the agent fell back to
the OpenRouter free model, which hit its daily limit (10 of 25 failed). `docker-compose.yml` now defaults the
chain to Gemini, and the evaluation counts model errors apart from wrong answers. Do not tune the prompt
against these 25: add each miss seen in shadow mode as a new scenario, then compare.

**Fixes after the first results (same day):**
- **False claims in the summary:** the service now cuts a first-person sentence claiming a change whose write
  tool was not called (or was refused), and says "made no change" when nothing is left (`unbacked` in the
  response and in the step record). Seen working on a real run: "I added a note to task t4…" with no call.
- **Inspection beside the disease agent's task:** the policy refuses it (the problem is confirmed) and tells
  the model to add a note to that task.
- **Judgement:** prompt `agent-v2` adds five general rules (section 13 of assistant-contracts.md).
- **A model outage no longer loses a run:** a run that fails on the model or the service before proposing
  anything is queued again 10, then 20 minutes later (`agent_runs.attempts`, at most 3 starts). A run that
  already proposed something is never retried, so nothing is done twice. The free Gemini key's limits were hit
  during this work; the daily review's burst of parcels would hit them too.
- **Admin run detail:** `adminApi.getAgentRun` read the wrong level of the response (`{ run }`), so the
  detail window would have failed; found by the end-to-end test.

| Prompt | Set | Right | Notes |
|---|---|---|---|
| agent-v1 | original 25 | 19 (76%) | the six misses above |
| agent-v2 | original 25 | 21 (84%) | tuned on these misses, so read with care |
| agent-v2 | **held out 10** | **8 (80%)** | written before v2 was run; misses: a needless notice before a dust storm, a check instead of the fertiliser for a confirmed deficiency |

Overall 29 of 35 (83%), just under the 85% bar; every remaining miss is cautious or harmless (an extra
notice, a 3-day move where a longer one was wanted, a check before treatment, nothing done after harvest),
none is a costly or unwanted change. End to end with the real model (`tests/ai-agent.live.test.js`): shadow
recorded a 3-day move of the irrigation and changed nothing; live moved it (alone, within policy) and the
manager got an `agent_action` notice. Results vary a little from run to run at temperature 0, so compare
models and prompts on more than one run.

### 8.8 Testing without API credits: a subagent as the model (2026-12-05)

With no Gemini, Groq or OpenRouter credit left, the agent was tested with a Claude Code subagent (Claude
Haiku, a small model like Flash-Lite) standing in for the provider. Nothing else changes: the service runs
`/agent/step` with `LLM_PROVIDER=bridge` and no keys, writes each request (system prompt, trigger, facts,
tool specs, transcript) to a folder and waits for the reply; `scripts/llm_bridge.py` shows the subagent each
request compactly and writes its tool calls or summary back. The subagent was told to read nothing but the
requests (no scenarios, no policy code) and to report what was unclear. A fresh subagent ran each set.

| Prompt | Set | Right | Notes |
|---|---|---|---|
| agent-v2 | original 25 | 23 | two filler notes on tasks that already covered the need; no check after 35 mm of rain near harvest |
| agent-v2 | held out 10 | 9 | a filler note ("zinc is a fertiliser task") |
| agent-v2 | **probe 12** | **12** | written after this run, before any fix; one weak pass: the harvest left on the rain day with a note |
| agent-v3 | original 25 | 25 | fixed on the misses above, so read with care |
| agent-v3 | held out 10 | 10 | |
| agent-v3 | probe 12 | 11 | rule 16 over-reached: the harvest moved before the rain *and* a lodging check after it |
| agent-v3 | the 3 weather-damage scenarios | 3 | after narrowing rule 16 (`pr_harvest_rain` is now tuned on, too) |

No proposal was refused by the policy, the number check cut nothing and every write had Urdu text; the Urdu
runs summarised in Urdu. What the runs found and what changed:
- **Filler notes** (prompt rule 3): a note must tell the manager something new that changes the work.
- **Category notes** (rule 14): the category applies when creating a task; an existing one is not "fixed".
- **Weather damage** (new rule 16): hail or a storm at any stage, or heavy rain on a heading or ripening
  crop, gets a check task, unless the other changes already avoid the damage.
- **Bad-weather days** (rule 12): harvest and sowing count as field work, and the date must move; the
  evaluation's `moves: true` matcher now requires a new due date, not a note.
- **Policy line the model reads**: says that a move of up to 3 days is alone for any task, and that over
  budget every new task waits, which the model could not tell from "tasks that cost money go for approval".
- **Bug, `categoryOf`**: title and instructions were read together and irrigation was tested before check,
  so "Inspect stressed patch" with "water stress is likely" was an irrigation task (a second inspection
  would pass the duplicate check; a real watering would be refused). The title now decides. Zinc,
  sulphate, gypsum, boron, SOP, MOP, SSP and nitrophos are fertilisers and cost words.
- **Summary check**: "I left it alone rather than add a note" is a decision not to act, not a claim.
- **Evaluation data**: eleven scenarios had a satellite `as_of` months before `today` with `age_days` 3.

End to end through the bridge (`tests/ai-agent.live.test.js`, the real backend, database, queue, policy
and notifications): after 18 mm of rain the model read the tasks and the weather and noted on the irrigation
task to check the soil moisture first; shadow recorded it and changed nothing, live added the note and the
manager got an `agent_action` notice. (The agro service was not running, so the weather tool had no crop
figures for the next watering.) The first try showed a fault in the bridge, not the agent: two runs of one
farm on one day have the same facts, and the second was shown as a continuation with nothing new.

The subagent is not the production model: these runs test the pipeline, the prompt, the tools and the
policy with a capable small model, and found real gaps; a run on Gemini 3.5 Flash-Lite before going live
is still needed when credit is available.
