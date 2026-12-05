# Cropsify: project structure at a glance

Cropsify helps Pakistani landowners who live away from their land run it through a farm manager and field
workers. This page is the abstract view: the parts, what each one does and how they connect, with the
**RAG assistant** and the **autonomous farm agent** in more depth. Each section links to the detailed doc.

---

## 1. The whole system in one picture

```
                         ┌─────────────────────────────────────────────┐
  Flutter app ─────────► │  Node API (Express): the only public door   │ ◄──────── React admin panel
  landowner · manager ·  │  login, roles, farm records, tasks, money,  │           (web/)
  worker (+ on-phone     │  jobs (weather, satellite, agent...)        │
  disease model)         └──────┬───────────────┬───────────────┬──────┘
                                │ private REST  │               │
                 ┌──────────────▼───┐  ┌────────▼────────┐  ┌───▼───────────────────────────┐
                 │ Agro service     │  │ Satellite svc   │  │ Assistant service             │
                 │ crop             │  │ Sentinel-2,     │  │ RAG chat answers  AND         │
                 │ recommendation   │  │ NDVI, stress    │  │ the agent's model step        │
                 │ (own database)   │  │ zones (no DB)   │  │ (own database, LLM access)    │
                 └──────────────────┘  └─────────────────┘  └───────────────┬───────────────┘
                                                                            │
                                                     Gemini / Groq / OpenRouter / Ollama
       One PostgreSQL + PostGIS server, one database per service:
       cropsify_db (Node API) · cropsify_agro (agro) · cropsify_assistant (assistant)
```

| Part | Folder | Technology | Job |
|---|---|---|---|
| Mobile app | `cropsify/` | Flutter | Three roles in one app; disease detection runs on the phone (TFLite) |
| Admin panel | `web/` | React + Vite + Tailwind | Users, payouts, settings, moderation, knowledge base, agent runs |
| API gateway | `backend/` | Node 18 + Express + PostgreSQL | Everything clients call; owns users and farm data; runs scheduled jobs |
| Agro service | `cropsify-agro-service/` | FastAPI | Which crop to grow: zones, suitability, yield, economics |
| Satellite service | `ml/satellite-service/` | FastAPI | Sentinel-2 imagery, NDVI/NDMI, stressed zones (stateless) |
| Assistant service | `ml/assistant-service/` | FastAPI | The AI assistant (RAG) and the farm agent's model step |

**Rules that hold everywhere:** clients only ever talk to the Node API; services talk only through their
APIs (never another service's database); every response is `{ success, message, data }`; anything the
server can work out (area, dates, money) is never taken from the client.

More: [ARCHITECTURE.md](ARCHITECTURE.md), [ARCHITECTURE-OVERVIEW.md](ARCHITECTURE-OVERVIEW.md).

---

## 2. Inside each part (layers)

```
Flutter app      screen ─► AppState ─► repository ─► ApiService (JWT, refresh) ─► Node API
Node API         route ─► validator ─► controller ─► service (rules) ─► repository (SQL only) ─► PostgreSQL
Python services  router ─► service (logic, pure where possible) ─► tables / database
```

Main Node API modules (`backend/src/modules/`), grouped:

| Group | Modules |
|---|---|
| People | auth, users, managers, workers, admin |
| Land and crops | parcels (PostGIS boundary), plans, recommendations, weather, satellite, scan, risks |
| Work | tasks, wages, payouts, messages, notifications |
| Money | finance (budgets, expenses), billing |
| AI | assistant (chat gateway), **agents (the autonomous farm agent)** |
| Platform | settings, announcements, moderation, reports, support, idempotency |

Scheduled jobs (`backend/src/jobs/`): weather, satellite, tasks (overdue), plans, prices, digests,
reports, billing, **agent** (daily review and the run queue).

---

## 3. The RAG assistant (chat)

A farmer asks in **Urdu, Roman Urdu or English**. The answer comes from the knowledge base (Pakistani
crop guides, with citations), the farmer's own records, or a short diagnosis interview. **The model writes
the sentences; the code finds the facts, checks the answer and adds the safety rules.**

### 3.1 Who does what

```
 Flutter chat screen
        │  question (streamed answer back, SSE)
        ▼
 Node API: modules/assistant  (the gateway)
   • who is asking, may they see this parcel, daily limits
   • asks the service to classify the message, then picks a route
   • canned replies, the diagnosis interview, the farm's own figures
   • stores the conversation
        │  X-Service-Token, X-Request-ID, circuit breaker
        ▼
 Assistant service (ml/assistant-service)
   • classifier: intent, language, crop
   • RAG: understand ─► search ─► grounded answer ─► rules in code
   • the only part that talks to the language model
```

### 3.2 Routes: one message, one path

| Route | Example | Answered by | Model call? |
|---|---|---|---|
| greeting | "Assalam o alaikum" | fixed text | no |
| out of scope | "cricket score" | polite refusal | no |
| figures | "how much budget is left?" | the farm's records; the model only phrases them, every number checked | yes (phrasing) |
| **knowledge** | "gandum ko pani kab dena hai" | **the RAG pipeline below** | yes |
| diagnosis | "leaves turning yellow" | the crop's decision key, one question per turn, then a cited treatment | at the end |

### 3.3 The RAG pipeline (knowledge route)

```
 question + recent history
   │
   ▼  1. UNDERSTAND  (one small model call)
   │     → English search query, crop id, topic ids (sowing, fertilizer, pests...), is it a broad
   │       "complete guide" question, optional hypothetical passage (HyDE)
   ▼  2. SEARCH  (in the service's own database, no model)
   │     ├─ full-text search (English stemmed, Urdu as written, glossary Urdu keywords)
   │     ├─ vector search (multilingual-e5-small embeddings, Urdu and English in one space)
   │     ├─ crop and topic boosts (a preference, not a filter)
   │     ├─ English "twins" of Urdu passages
   │     └─ Reciprocal Rank Fusion ─► optional cross-encoder rerank ─► max 2 per document
   │        broad question: one sub-search per topic, the best of each
   ▼  3. ANSWER  (the main model call, streamed)
   │     system prompt: answer ONLY from these numbered passages, cite [1] [2], reply in the
   │     farmer's language, pass the warnings on
   ▼  4. RULES IN CODE (not just asked of the model)
         • citations kept as snapshots of the source page; an uncited answer is flagged
         • number check: every number must be in a cited passage (else regenerate, then drop)
         • spraying ─► safety line + helpline added
         • every model failed ─► the top passages themselves become the answer, cited
```

Knowledge base: Punjab/Pakistan production plans and FAO guides, cut into passages with headers, topic
tags and embeddings (`data/knowledge_base`, loaded by `scripts/load_knowledge_base.py`).

Model providers are a **chain per purpose** (rewrite, answer, translate, agent): for example Gemini first,
then Groq, then OpenRouter. A link without a key is skipped. Tests use a fake model, so they never make a
paid call.

Measured with `scripts/eval_retrieval.py` (does search find the right passage?) and
`scripts/eval_answers.py` (are the answers right?).

More: [ASSISTANT-ARCHITECTURE.md](ASSISTANT-ARCHITECTURE.md), [assistant-contracts.md](assistant-contracts.md),
[ml/assistant-service/README.md](../ml/assistant-service/README.md).

---

## 4. The autonomous farm agent

The chat assistant waits to be asked. The agent **wakes up by itself** when something happens on a
parcel, looks at the data, and changes the farm's tasks or tells people, within strict limits.
**The model only proposes; code decides.**

It sits on top of **four rule agents** in the same folder, which raise tasks from fixed rules: disease
follow-up after a scan (`agents.disease`), irrigation (`agents.irrigation`), disease early warning from the
weather (`agents.watch`) and satellite recovery checks (`agents.verify`). The AI agent improves their tasks
(a moved date, a note, a raised priority) instead of duplicating them.

### 4.1 The loop

```
 TRIGGERS                       QUEUE                         RUNNER (backend, ≤ 4 rounds)
 ─────────                      ─────                         ───────────────────────────
 daily review 06:00 PKT   ┐     agent_runs table              ┌────────────────────────────┐
 crop stage change        │     one run per parcel +          │ facts about the parcel     │
 weather alert            ├──►  trigger + day; triggers  ──►  │ (refs p1/t1/u1, no names)  │
 rain ≥ 10 mm             │     within an hour merged;        │          │                 │
 satellite stress         │     job picks one a minute        │          ▼                 │
 task overdue             │     (retries if model down)       │ assistant /agent/step      │
 budget threshold         │                                   │ (one model call with tools)│
 "Run agent now" / admin  ┘                                   │          │                 │
 simulate                                                     │   tool calls come back     │
                                                              └──────────┼─────────────────┘
                                   ┌─────────────────────────────────────┴───────────┐
                                   ▼                                                 ▼
                         READ TOOLS (data)                              WRITE TOOLS (changes)
                         get_tasks                                      create_task
                         get_weather                                    update_task (move, priority,
                         get_satellite                                    note, reassign)
                         get_budget                                     cancel_task
                         get_crop_plan                                  notify (manager/landowner)
                                   │                                                 │
                     result goes back to the model                                   ▼
                     for the next round                               POLICY (code, agents.policy)
                                                                      ├─ auto: free check/scouting task,
                                                                      │   move ≤ 3 days, raise priority,
                                                                      │   note, a few messages a day
                                                                      ├─ approval: anything costing money,
                                                                      │   longer moves, cancel, reassign,
                                                                      │   every new task when over budget
                                                                      └─ refused: duplicates, past dates,
                                                                          over the limit, closed tasks
                                                                                     │
                                                                                     ▼
                                                                      ACTIONS: done │ awaiting_approval
                                                                      │ refused │ shadow (recorded only)
```

### 4.2 The parts and where they live

| Part | Where | What it does |
|---|---|---|
| Trigger hooks | `backend/src/modules/agents/agents.triggers.js` + the weather, satellite, task and finance jobs | Queue a run when something happens; never break the job that called them |
| Queue | `agents.queue.js`, table `agent_runs` | One run per parcel, trigger and day; merges triggers within an hour; retries a run the model could not answer (10, then 20 minutes, at most 3 starts, never after something was proposed) |
| Runner | `agents.llm.js` | Up to 4 rounds: send facts + tools + transcript to the service, run the tool calls, send the results back |
| References | `agents.refs.js` | The model sees `p1`, `t1`, `u1`, never an id, name or phone |
| Tools | `agents.tools.js` | 5 read tools with worked-out numbers and data age; 4 write tools |
| Policy | `agents.policy.js` (pure, unit-tested) | Decides auto / approval / refused for every write |
| Actions | `agents.actions.js` | Carries out through `task.service` and `notifications`; stores approvals with an expiry; approve and reject |
| Model step | `ml/assistant-service` `POST /agent/step` (`services/agent.py`) | One model call with tools; repairs bad calls once; **number check** on reasons and messages; cuts summary claims that no tool call backs |
| Records | tables `agent_runs`, `agent_steps` (append-only), `agent_actions` | Every round, tool call, verdict and decision, for the admin panel and audit |
| Switches | admin settings `ai_agent_enabled`, `ai_agent_live` | Off by default. Enabled + not live = **shadow mode**: everything recorded, nothing changed |

### 4.3 Who sees what

- **Landowner (app):** the Agent inbox on a parcel: "Waiting for you" (Approve / Reject) and "What the
  agent did", with the reason for each. Approval notices arrive as push notifications.
- **Manager (app):** the changed task and an `agent_action` notice in their own language (English or Urdu).
- **Admin (web):** the Agent runs page: every run with its steps, verdicts, tokens and time, plus
  "Simulate trigger" to test a parcel.

### 4.4 Safety, all in code

| Risk | Guard |
|---|---|
| The model invents a number | The service checks every number in a write's text against the facts and tool results; it is removed or the call is dropped |
| The model claims a change it did not make | First-person claims without a matching successful tool call are cut from the summary |
| It spends money | Costly categories and cost words (spray, urea, labour, سپرے, کھاد...) always need the landowner's approval |
| It duplicates the rule agents | The policy refuses a new task when an open one does the same work, and suggests improving that one |
| It does too much | At most 3 actions a run and a few messages a day per parcel |
| Personal data leaks | Only references reach the model |
| A provider is down | The run is queued again later; a run that already proposed something is never repeated |
| Trust before going live | Shadow mode first; an evaluation of 47 scenarios before `ai_agent_live` is switched on |

### 4.5 How it is tested

| Level | What |
|---|---|
| Unit and integration (`npm test`, `pytest`) | Policy table, tools, runner with a scripted model, approvals, idempotency, the service step with a fake model |
| Evaluation (`backend/eval/eval-agent.js`) | 47 scenarios (original 25, 10 held out, 12 probes) through the real model and the real policy, no database |
| End to end (`backend/tests/ai-agent.live.test.js`) | A throwaway farm: simulate rain → queue → model → policy; shadow, then live |
| Without API credits | The service's **bridge mode** (`LLM_PROVIDER=bridge`): a Claude Code subagent answers the model requests through a folder (`scripts/llm_bridge.py`), so the whole pipeline runs without any API key |

More: [AGENT-PLAN.md](AGENT-PLAN.md) (what and why), [AGENT-IMPLEMENTATION.md](AGENT-IMPLEMENTATION.md)
(how, results), [assistant-contracts.md](assistant-contracts.md) §13 (`/agent/step`).

---

## 5. RAG assistant vs farm agent

| | RAG assistant | Farm agent |
|---|---|---|
| Starts when | a person asks a question | something happens on the parcel (or a schedule) |
| Model's job | write an answer from retrieved passages | choose tools to read, then propose changes |
| Grounding | numbered knowledge-base passages, cited | the farm's own data through read tools |
| Output | a cited answer in the farmer's language | task changes, approvals, notices, a summary |
| Who decides | code checks the answer (citations, numbers, safety line) | code decides every write (policy), then carries it out |
| Where the model is called | `/answer/knowledge` in the assistant service | `/agent/step` in the assistant service |
| State | conversation kept by the Node API | runs, steps and actions kept by the Node API; the service is stateless |

Both share the assistant service's model chain and its number check, and in both the Node API owns the
user's data and decides what is allowed.
