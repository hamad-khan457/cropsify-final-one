# Cropsify AI assistant: how it works (SRS Module 9)

The assistant answers a farmer's question in Urdu, Roman Urdu or English. It answers from four places:
- **The knowledge base:** 42 farming guides, with citations.
- **The farmer's own records:** budget, tasks, weather alerts.
- **Today's market prices.**
- **A short diagnosis interview**, when the farmer describes symptoms.

The language model writes the sentences. It never decides the facts: the code finds the facts, checks the
answer and adds the safety rules.

> The diagrams use Mermaid. GitHub renders them. In VS Code, install the "Markdown Preview Mermaid
> Support" extension, or read the plain-text overview below, which shows the same thing.

---

## 1. The big picture

The assistant is its own microservice, `ml/assistant-service` (FastAPI), one of the three AI services the
SRS's AI Microservices Layer names. It owns the NLP and the RAG: the classifier, the knowledge base, the
prompts, the language model and the rules on its answers. The Node backend stays the gateway: it knows who
is asking and what they may see, and it keeps the conversation.

```
 ┌──────────────────────┐   HTTPS + JWT    ┌──────────────────────────────┐  private network   ┌────────────────────────────────┐
 │  Flutter app         │ ───────────────► │  Node backend (gateway)      │  X-Service-Token   │  Assistant service (FastAPI)   │
 │  ai_chat_screen      │ ◄─── streamed ── │  modules/assistant           │  X-Request-ID      │  /nlp/classify                 │
 │  advisor_tab         │   answer (SSE)   │  - who you are, what you may │ ─────────────────► │  /answer/knowledge (SSE)       │
 │  AssistantRepository │                  │    see (role, parcel access) │ ◄── streamed ───── │  /answer/figures               │
 └──────────────────────┘                  │  - routes the question       │   answer (SSE)     │  /kb/search (hybrid)           │
                                           │  - diagnosis interview       │                    │  e5 embedding model (CPU)      │
                                           │  - reads the farm's figures  │                    │  prompts + safety rules        │
                                           │  - stores the conversation   │                    └───────┬──────────────┬─────────┘
                                           └───────┬──────────────────────┘                            │ HTTPS        │ reads
                                                   │ reads/writes                                      ▼              ▼
                                                   ▼                              ┌────────────────────────┐  ┌──────────────────────────┐
                     ┌───────────────────────────────────────────────┐            │  OpenRouter, or Ollama │  │  cropsify_assistant (DB) │
                     │  cropsify_db (the backend's database)          │            │  (self-hosted, option) │  │  kb_documents, kb_chunks │
                     │  assistant_sessions, assistant_messages,       │            │  writes the wording    │  │  (text + embedding)      │
                     │  parcels, tasks, expenses, budgets (farm data) │            └────────────────────────┘  └──────────────────────────┘
                     └───────────────────────────────────────────────┘
```

```mermaid
flowchart LR
    subgraph Phone["Flutter app"]
        UI["ai_chat_screen / advisor_tab"] --> AS["AppState.sendChat"] --> AR["AssistantRepository"] --> API["ApiService.authPostEvents (SSE)"]
    end
    subgraph Node["Node backend: modules/assistant (gateway)"]
        R["routes + validators<br/>auth, role, rate limit"] --> C["controller<br/>JSON or SSE stream"] --> S["service<br/>gate → classify → route → store"]
        S --> P["assistant.prompt<br/>canned replies"]
        S --> X["assistant.context<br/>farm figures"]
        S --> D["assistant.diagnosis<br/>decision keys"]
        S --> REPO["assistant.repository<br/>SQL"]
        S --> CL["utils/assistant.client<br/>token, request id, circuit breaker"]
    end
    subgraph Assist["Assistant service (Python, own database)"]
        NLP["/nlp/classify<br/>intent + language + crops"]
        ANS["/answer/knowledge · /answer/figures<br/>rewrite → search → prompt → model → rules"]
        KB["hybrid search<br/>text + vector + crop, fused"]
        EMB["e5 model<br/>(in memory)"]
        LLM["services/llm<br/>OpenRouter · Ollama · fake"]
    end
    DB[("cropsify_db")]
    ADB[("cropsify_assistant")]
    OR["OpenRouter / Ollama"]
    API -->|POST /assistant/sessions/:id/messages| R
    CL -->|"1. what is this?"| NLP
    CL -->|"2. answer it"| ANS
    ANS --> KB --> EMB
    KB --> ADB
    ANS --> LLM -->|"rewrite, answer"| OR
    REPO --> DB
    X --> DB
```

**Why it is split this way**

| Part | Its job | Why there |
|---|---|---|
| **Flutter app** | Shows the conversation as it is written, with sources and choices | Never talks to the assistant service or the model directly; it only knows the backend |
| **Node backend** | Knows *who* is asking, *what they may see*, and runs the conversation | Users, roles and farm data already live here, and so does every access rule (a worker never sees finances). It sends the service only the question, the earlier turns and, for a figures answer, the figures it read |
| **Assistant service** | Understands the question, searches the guides, has the model write the answer, and enforces the rules on it | One job, one container: the machine-learning tools (scikit-learn, sentence-transformers, torch) and the model connection live only here. It is private: only the backend can reach it, with a service token |
| **OpenRouter** (default) or **Ollama** | Turns facts into a well-worded answer in the farmer's language | OpenRouter reaches many models (Claude, GPT, Gemini), so the model is a setting, not code. Ollama runs an open model on your own machine (`docker compose --profile llm up`, `LLM_PROVIDER=ollama`), and falls back to OpenRouter when it fails and a key is set |
| **Two databases** | `cropsify_db`: conversations and farm data (backend). `cropsify_assistant`: the knowledge base (assistant service) | A database per service: neither can read the other's tables. The vectors sit in a plain `real[]` column, so no pgvector is needed |

---

## 2. The journey of one question

Example: a worker types **"gandum ko pani kab dena hai"** (Roman Urdu: "when should wheat be watered?").

```mermaid
sequenceDiagram
    autonumber
    actor F as Farmer
    participant App as Flutter app
    participant N as Node assistant
    participant A as Assistant service
    participant O as OpenRouter
    participant DB as cropsify_db

    F->>App: types the question
    App->>N: POST /assistant/sessions/{id}/messages<br/>Accept: text/event-stream
    N->>DB: is this your conversation? daily limit left?
    N->>A: /nlp/classify
    A-->>N: kb_question · 0.95 · roman_ur · crops [wheat]
    N-->>App: event: meta (route = knowledge)
    N->>A: /answer/knowledge {question, lang, history, crop_hint}
    A->>O: rewrite for search (cheap model, JSON)
    O-->>A: {"en": "when to irrigate wheat", "ur": "گندم کو پانی کب لگائیں"}
    A->>A: hybrid search {query, rewrites}: 6 passages + warnings
    A->>O: answer ONLY from these numbered passages, in Roman Urdu
    O-->>A: the answer, word by word
    A-->>N: event: token ... event: token ...
    N-->>App: event: token ... event: token ...
    A->>A: check citations [n]; add safety line if spraying
    A-->>N: event: done {content, citations, warnings, model, usage}
    N->>DB: store both turns + citations + warnings
    N-->>App: event: done (the full envelope)
    App-->>F: answer with "Sources" chips
```

Every call from the backend carries the same `X-Request-ID`, which the assistant service puts on its log
lines and forwards to the model, so one question can be followed through every log.

Step by step, in plain words:

1. **Gate.** The backend checks the login, that the conversation belongs to this user (anyone else's gives
   404), the per-minute and daily limits, and the admin's on/off switch.
2. **Understand.** The assistant service's **trained classifier** says what the message is (`kb_question`), how
   sure it is (0.95), which language it is in (`roman_ur`) and which crop it names (`wheat`). Below 0.5
   confidence, the backend treats the message as a knowledge question, because that route can do least
   harm.
3. **Rewrite** (in the assistant service, like steps 4 to 6). A cheap model call turns the question into a short English search and a short Urdu search,
   using the earlier messages, so "and its fertilizer?" becomes "wheat fertilizer". This matters because
   most Pakistani guidance in the knowledge base is in Urdu.
4. **Search.** Hybrid search returns the 6 best passages, each with its document and page, plus warnings
   (for example "results from India are foreign guidance").
5. **Answer.** The model gets a strict system prompt: answer only from these passages, cite them as [1],
   [2], reply in Roman Urdu, and pass the warnings on. The words stream to the phone as they are written.
6. **Check, in code.** Did the answer cite anything? If not, it is flagged. Is it about spraying? Then the
   safety line and helpline are added.
7. **Store.** Both turns are saved with intent, language, citations (as snapshots), model, tokens and
   time taken.

---

## 3. The five routes

The classifier's intent decides which path a message takes.

```mermaid
flowchart TD
    Q["message"] --> CL{"classifier<br/>intent + confidence"}
    CL -->|"confidence < 0.5"| K
    CL -->|greeting| G["canned greeting<br/>(no model call)"]
    CL -->|out_of_scope| OS["polite refusal<br/>(no model call)"]
    CL -->|"farm_status / finance / market_price"| FIG{"landowner<br/>or manager?"}
    FIG -->|no, worker| NR["'ask your landowner'"]
    FIG -->|yes| F["farm figures from the records<br/>→ model phrases them<br/>→ numbers checked"]
    CL -->|kb_question| K["rewrite → hybrid search<br/>→ cited answer"]
    CL -->|diagnosis| DG{"decision key<br/>for this crop?"}
    DG -->|yes| DQ["one question per turn<br/>→ cause → cited treatment"]
    DG -->|no| K2["knowledge answer<br/>in symptom mode"]
```

| Route | Example | What answers it | Model used? |
|---|---|---|---|
| `greeting` | "Assalam o alaikum" | Fixed text in the user's language | No |
| `out_of_scope` | "cricket match ka score" | Fixed polite refusal | No |
| `figures` (FE-3, FE-7) | "how much of my budget is used?" | Finance summary, dashboard, AMIS prices | Only to phrase them, and every number is checked |
| `knowledge` (FE-4) | "gandum ko pani kab dena hai" | Hybrid search of the 42 guides | Rewrite + answer, cited |
| `diagnosis` (FE-5) | "my wheat leaves are turning yellow" | The crop's decision key, then the knowledge base | Only for the final treatment answer |

---

## 4. Inside the search (assistant service)

```mermaid
flowchart LR
    Q["question<br/>+ English rewrite<br/>+ Urdu rewrite"] --> T["1. Full text<br/>(PostgreSQL words:<br/>English stemmed,<br/>Urdu as written)"]
    Q --> V["2. Vector<br/>(e5 embedding vs every<br/>passage's, cosine)"]
    Q --> CR["3. Crop ranking<br/>(vector, only passages<br/>about the crop named)"]
    T --> F["Reciprocal Rank Fusion<br/>score = Σ 1/(60 + rank)"]
    V --> F
    CR --> F
    F --> DV["at most 2 passages<br/>per document"] --> OUT["top 6 + warnings"]
```

- **Full text** finds exact words ("aphid" also finds "aphids"). It is fast and precise, but an English
  word never matches Urdu text.
- **Vector search** compares meaning. Each passage was turned into 384 numbers by the
  `multilingual-e5-small` model, which places Urdu and English text on the same topic near each other. The
  question is turned into numbers the same way and compared with every passage. All 4,490 passages fit in
  memory (about 7 MB), so the comparison takes milliseconds.
- **The crop ranking** is the same comparison, limited to passages about the crop the question names. It
  is a boost, not a filter, so general FAO advice still comes through.
- **Reciprocal Rank Fusion** merges the rankings by position, not by score. The scores of the different
  methods are not comparable, but positions are. A passage found by several methods rises to the top.
- **Diversity:** at most 2 passages come from one document while others are left, so one long table cannot
  fill every slot.
- **Warnings** travel with the results: no match, foreign guidance (India), international guides (FAO, used
  only for principles), and sources on this crop that could not be read.

Measured on 86 labelled questions (`scripts/eval_retrieval.py`). Recall@5 is the share of answerable
questions with a right source in the top 5:

| Search | Question only | With English + Urdu rewrite* |
|---|---|---|
| Full text | 0.63 | 0.83 |
| Vector | 0.74 | 0.85 |
| **Hybrid** | **0.77** | **0.89** |

\*Hand-written rewrites, so this column is the best the rewrite step can do, not yet a measurement of the
real model.

---

## 5. The classifier (the "custom-trained NLP model", FE-1)

```
 message ──► Urdu letters ≥ 50%? ──yes──► lang = ur
                 │ no
                 ▼
          Roman Urdu or English?  (logistic regression on letter patterns)  ──► lang

 message ──► features: letter n-grams + word n-grams + e5 meaning (×4) ──► logistic regression ──► intent + confidence
```

- Trained on **446 hand-written messages**: 7 intents × 3 languages (`data/nlp/intents.csv`).
- Letter patterns catch the *shape* of a request ("kitna kharcha", "rate kya hai"). The e5 meaning catches
  the *topic*, so "fix my car engine" is not mistaken for a farming how-to.
- In 5-fold cross-validation: **intent accuracy 0.93** (English 0.98, Urdu 0.93, Roman Urdu 0.86) and
  **language 0.99**.
- Without the e5 model, a text-only version answers (accuracy 0.78), and the response says so.

---

## 6. Guided diagnosis (FE-5)

Each main crop (wheat, rice, cotton, maize, potato, tomato, sugarcane) has a **decision key**, a JSON file
in `backend/src/modules/assistant/diagnosis/`:
- its likely causes, named in three languages;
- the questions that tell those causes apart;
- the search phrases that find each cause's treatment.

```mermaid
stateDiagram-v2
    [*] --> Scored: farmer describes symptoms<br/>("leaves have yellow powder")
    Scored --> Asking: no cause clearly leads
    Asking --> Scored: farmer taps an answer (1, 2, 3...)
    Scored --> Treatment: one cause has ≥ 4 points<br/>and leads by ≥ 3
    Scored --> Referral: 3 questions asked,<br/>or none left, still unclear
    Treatment --> [*]: cited treatment from the<br/>knowledge base
    Referral --> [*]: "may be X or Y: take a photo<br/>scan or call 0800-17000"
    Asking --> [*]: farmer asks something else<br/>(diagnosis dropped)
```

Example for wheat:
1. The farmer writes "my wheat leaves have yellow powder".
2. Q1 asks "What do you see?", and the farmer picks "yellow or orange powder". Both rusts now score 3.
3. Q2 asks "Stripes or round spots?", and the farmer picks "stripes". Yellow rust now scores 7 against 3, a
   clear lead.
4. The engine searches for "wheat yellow rust control" and gives a cited answer.

The questions are written in all three languages, so no model is needed to ask them. The in-progress
interview is saved in `assistant_sessions.state`, by the server only.

---

## 7. Safety rules enforced in code (not just asked of the model)

| Rule | How |
|---|---|
| Doses come only from Pakistani sources | Before the model sees a passage from India (IN) or an international guide (ZZ), every dose ("40 g per acre", "0.5%") is replaced with "[rate removed: not a Pakistani source]" |
| Spraying answers carry safety advice | If the answer or its cited passages mention spraying or pesticides, the PPE line and the helpline **0800-17000** are appended |
| Farm numbers are never invented | Finance, price and farm answers may only state numbers from the records. If the model writes any other number, its text is replaced by the plain figures |
| No grounding, no pretending | A knowledge answer that cites no passage is stored with the warning "did not cite the knowledge base" |
| Unverified pesticide rows stay flagged | Pest-table rows marked "NOT VERIFIED" keep that text, and the prompt says to repeat it |
| Privacy | Prompts carry the question, passages and farm figures, never a CNIC, phone number or email |
| Cost and abuse | 12 questions a minute and 100 a day per user; a 30-second timeout, then a fallback model; an admin on/off switch |

---

## 8. How the knowledge base was built (offline, once per change)

```mermaid
flowchart LR
    PDF["PDFs<br/>ml/agentic Ai/knowledge/<br/>(42 sources)"] --> B["build_kb_corpus.py<br/>split into passages<br/>with page + section"]
    OCR["Urdu page transcripts<br/>ml/knowledge/kb_ocr/<br/>(scans typed up by hand)"] --> B
    SRC["kb_sources.json<br/>title, publisher,<br/>country PK / IN / ZZ"] --> B
    B --> J["data/knowledge_base/<br/>chunks.jsonl, documents.json,<br/>COVERAGE.md"]
    J --> L["load_knowledge_base.py<br/>(every container start)"]
    E["embeddings.npz<br/>(vectors computed once)"] --> L
    L --> T[("cropsify_assistant: kb_chunks<br/>text + tsvector + embedding")]
```

- The Urdu Punjab production plans were scans, or used fonts whose text cannot be copied, so every page was
  transcribed into `kb_ocr/`.
- The loader is **idempotent**: an unchanged document writes nothing. Vectors ship in `embeddings.npz`, so a
  new container starts in seconds instead of spending about 15 minutes embedding on a CPU.

---

## 9. Where things are stored

| Table | Database · schema | What |
|---|---|---|
| `assistant_sessions` | cropsify_db · public | One conversation: owner, title, crop, diagnosis state |
| `assistant_messages` | cropsify_db · public | Each turn: text, language, intent, route, citations, warnings, model, tokens, time |
| `kb_documents` | cropsify_assistant · assistant_kb | The 42 sources: title, publisher, country, how many pages could be read |
| `kb_chunks` | cropsify_assistant · assistant_kb | 4,490 passages: text, page, section, crops, full-text index, 384-number embedding |
| `kb_loads` | cropsify_assistant · assistant_kb | What each knowledge-base load changed: document, before and after |

---

## 10. File map

| Layer | Files |
|---|---|
| App | `cropsify/lib/screens/ai_chat_screen.dart`, `screens/tabs/advisor_tab.dart`, `widgets/assistant_bubble.dart`, `state/app_state.dart` (`sendChat`), `data/repositories/assistant_repository.dart`, `data/models/assistant_model.dart`, `data/api/sse.dart` |
| Backend (gateway) | `backend/src/modules/assistant/` (`routes`, `validators`, `controller`, `service`, `repository`, `prompt` (canned replies), `context`, `diagnosis`, `diagnosis/*.json`), `src/utils/assistant.client.js`, `src/utils/circuitBreaker.js`, `migrations/057_assistant_chat.sql` |
| Assistant service | `ml/assistant-service/app/`: `services/answer.py` (the RAG pipeline), `prompts.py` (prompts and safety rules), `llm.py` (OpenRouter, Ollama, fake), `kb_search.py` (hybrid search), `kb_embed.py` (vectors), `kb_crops.py` (crop names), `nlp.py` (classifier); `routers/answer.py`, `kb.py`, `nlp.py`, `health.py` |
| Training and evaluation | `ml/assistant-service/scripts/train_intent.py`, `scripts/eval_retrieval.py`, `data/nlp/intents.csv`, `data/eval/questions.jsonl`, `artifacts/nlp/metrics.json`, `artifacts/eval/` |
| Knowledge base build | `ml/knowledge/build_kb_corpus.py`, `kb_sources.json`, `kb_ocr/`, `ml/assistant-service/scripts/load_knowledge_base.py` |

---

## 11. Limits to know

- **English questions are the weakest** (hybrid recall 0.68 without the rewrite): most crop guidance is in
  Urdu, and e5-small links the two languages only weakly. The LLM rewrite is what closes the gap.
- **Not built yet:** the rewrite's quality is not yet measured with the real model, and there is no
  LLM-judged faithfulness evaluation, no summary of conversations longer than 8 turns, no session list
  screen and no photo-attach button in the chat. The backend already accepts a `scanId`.
- **Needs a model:** without `OPENROUTER_API_KEY` (and with `LLM_PROVIDER=openrouter`) the assistant
  answers "not configured" (503). `LLM_PROVIDER=fake` on the assistant service gives canned answers for a
  demo; `LLM_PROVIDER=ollama` uses the self-hosted model (slow on a CPU).
- **When the service is down,** the backend's circuit breaker fails fast after 5 failures and retries after
  30 s; meanwhile a greeting still gets its canned reply and a question gets "the assistant is
  unavailable".
