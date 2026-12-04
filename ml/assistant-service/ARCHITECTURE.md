# Cropsify AI assistant: architecture overview

The Advisor in the Cropsify app answers farmers' questions in **English, Urdu (Urdu script) and Roman Urdu**
("gandum ko pani kab dena hai"). It answers only from a curated knowledge base, mainly the Punjab Agriculture
Department's production plans, and cites the source document and page for every fact. When the knowledge
base does not cover a question, it says so and gives the government agriculture helpline (0800-17000).

The language models write the sentences. They never decide the facts: code finds the facts, checks every
number in the answer, and adds the safety rules.

> This is the short version. The detailed walk-through of routes, diagnosis and storage is in
> [docs/ASSISTANT-ARCHITECTURE.md](../../docs/ASSISTANT-ARCHITECTURE.md), written before the English-pivot work;
> where the two differ, this file describes the current system. Interfaces: [docs/assistant-contracts.md](../../docs/assistant-contracts.md).

---

## 1. The pieces

```
 Flutter app ──HTTPS + login──► Node backend (gateway) ──service token──► Assistant service (Python, FastAPI)
 (Advisor chat)                 - who is asking, what      (private network)  - language + intent classifier
                                  they may see                                 - knowledge-base search
                                - routes the question                          - calls the language models
                                - stores the conversation                      - checks the answer (numbers, safety)
                                      │                                              │            │
                                      ▼                                              ▼            ▼
                                cropsify_db                                   cropsify_assistant   Gemini / Groq /
                                (users, farm data,                            (5,332 passages,     OpenRouter
                                 conversations)                                vectors, topics)    (over HTTPS)
```

- **The app** only talks to the Node backend. It never sees a model or a key.
- **The Node backend** knows the user and their permissions, decides the route (greeting, refusal, the
  farm's own figures, a knowledge question, a symptom interview), and keeps the conversation history. It
  sends the assistant service only the question text, earlier turns and, for figures, the figures it read.
  It never sends names, phone numbers or CNICs.
- **The assistant service** owns everything AI: the classifier, the knowledge base, the prompts, the model
  calls and the rules. It has its own database, which no other service reads.

---

## 2. One knowledge question, step by step

Example: **"کماد کی کاشت کب کریں؟"** (Urdu: "when should sugarcane be planted?")

| # | Step | What happens | Model? |
|---|---|---|---|
| 1 | **Classify** | A trained classifier detects the language (`ur`) and the intent (`kb_question`). The glossary finds the crop named in the words: کماد = **sugarcane** | No (scikit-learn + glossary) |
| 2 | **Understand** | The question becomes a short **English** search query plus a crop, topics and a "whole guide?" flag: `{"en": "when to plant sugarcane", "crop": "sugarcane", "topics": ["sowing_time"]}`. The crop named in the farmer's own words always wins over the model's reading | **Yes: call 1** |
| 3 | **Search** | Hybrid search over every passage and its English translation: keyword match + meaning match (embeddings) + boosts for the crop and the topic. Results are fused, and an Urdu passage and its English twin count once. Top 6 passages (8, one per topic, for a "complete guide" question) | No (Postgres + e5 embeddings) |
| 4 | **Answer** | The model gets the numbered passages and strict rules: answer only from these, cite each fact as [n], reply in the farmer's language, never convert units, Pakistani sources only for varieties, dates and doses | **Yes: call 2** |
| 5 | **Check** | Every number in the answer must appear in a cited passage. If one does not, the answer is regenerated once with a stricter instruction; if it still fails, the unsupported sentence is removed or a warning is shown. A safety line is added to anything about spraying | Call 3 only if the check fails |
| 6 | **Send** | The answer streams to the app with its sources, e.g. "Zarat Nama: sugarcane, p. 6 (translated from Urdu)" | No |

---

## 3. Which language model does which call

All calls go through one client (`app/services/llm.py`). Each purpose has a **chain**: providers are tried in
order, and the next one is used when one fails before writing anything (rate limit, quota, timeout, error).

| Call | When | Chain (first → fallback) | Settings | Why this model |
|---|---|---|---|---|
| **1. Understand the question** (rewrite v2) | Every knowledge question | Gemini `gemini-3.5-flash-lite` → Groq `openai/gpt-oss-120b` → OpenRouter `openrouter/free` | JSON output, temperature 0, up to 400 tokens | A short translation and labelling task. Gemini Flash-Lite translates Urdu and Roman Urdu crop words reliably; Groq misread some (کماد as "maize", گلابی سنڈی as "pink sandfly") |
| **2. Write the answer** | Every knowledge question; also phrasing the farm's own figures | Same chain | Temperature 0.2; up to 1,200 tokens (1,800 for a complete guide; 400 for figures) | Needs to follow citation and safety rules and write well in Urdu and Roman Urdu |
| **3. Stricter re-answer** | Only when the number check fails | Same chain | As call 2, plus "use only these numbers" | Gives the model one chance to fix a wrong figure before code removes it |
| **Translation of the knowledge base** | Offline, at build time, never while the app runs | Gemini `gemini-3.5-flash-lite` (567 passages); Claude Opus 5.5 (168 passages, written by Claude agents) | Temperature 0; every translation must pass the number check | Groq was tested and rejected: it turned "1.75 bags of urea" into "one and a half bags" |
| **Health check** | Admin "integrations" check | The answer chain | 3 tokens | Only proves the model answers |

"Thinking" is switched off on every call (OpenRouter `reasoning: off`; Gemini gets no reasoning setting;
Groq gpt-oss `reasoning_effort: low`). The free models otherwise spent the whole answer budget thinking and
returned nothing.

**Not language models:** the intent and language classifier (scikit-learn, trained on the project's own
labelled questions), the embeddings (`intfloat/multilingual-e5-small`, runs on the CPU inside the service),
the glossary, the number check and the safety rules. These are ordinary code and run without any external call.

**When every model fails** (for example all free quotas used up), the assistant does not show an error and
does not guess: it shows the most relevant passages as short cited extracts with a note.

---

## 4. How English, Urdu and Roman Urdu are handled

The central problem: the authoritative Pakistani guidance (Punjab production plans) is written in **Urdu**,
but many questions come in **English** or **Roman Urdu**, and small multilingual models match across languages
poorly. The design therefore uses **English as the pivot language** and keeps the Urdu originals.

**1. Detecting the language.** If at least half the letters are Urdu script, the message is Urdu. Otherwise a
small trained model tells English from Roman Urdu ("kapas mein safed makhi" vs "whitefly in cotton").

**2. Understanding the question in English.** Call 1 translates Urdu and Roman Urdu into one English search
query and never writes Urdu itself. Crop names are not left to the model alone: a glossary of 21 crops (English,
Urdu and Roman Urdu spellings, e.g. *gandum / گندم / wheat*, *bajra / باجرہ / pearl millet*, *kamad / کماد /
sugarcane*) finds the crop in the farmer's own words, and that crop wins.

**3. A knowledge base in both languages.** Every Urdu passage (735) has an **English twin**: a faithful
translation stored next to it, with the same document and page. 734 are live; 1 is held back until reviewed.
Each translation had to pass an automatic check that every number in the Urdu (dates, kilograms, bags,
fractions such as ڈیڑھ = 1.5 and پونے دو = 1.75, percentages) is in the English and nothing is added. Urdu text
is normalised before indexing (Arabic letter forms, diacritics, Urdu digits), so differently typed Urdu still
matches.

**4. Searching.** The English query searches the English text and the twins. The original question, plus
Urdu keywords from the glossary for the crop and topic (e.g. *وقت کاشت* for sowing time), searches the Urdu
text as a backup. An Urdu passage found either way counts once.

**5. Answering in the farmer's language.** The model reads the passage text that suits the reply:

| Farmer writes in | The model reads | The model replies in | Citation shows |
|---|---|---|---|
| English | the English twins (and English sources) | English | the original Urdu plan and page, "translated from Urdu" |
| Urdu | the Urdu originals | Urdu | the original plan and page |
| Roman Urdu | the English twins | Roman Urdu | the original plan and page, "translated from Urdu" |

**6. Checking numbers in any language.** The number check reads digits, ranges, Urdu and English number words,
Urdu fractions and month names, and compares the answer with both the Urdu and the English text of each cited
passage, so an Urdu answer and an English answer are held to the same standard.

---

## 5. Safety rules (in code, not only in the prompt)

- Answers only from the retrieved passages, each fact cited; an uncited answer is flagged.
- Varieties, sowing dates and doses only from Pakistani sources; doses in foreign and international passages
  are removed before the model sees them.
- Pesticides flagged in the data as banned or unverified in Pakistan carry that warning into the answer.
- A safety line (gloves, mask, label, helpline) is added to every answer about spraying.
- Every number checked against its sources (section 2, step 5).
- No personal data is sent to any model.

---

## 6. Measured results (December 2026)

- **Finding the right passage** (91 labelled questions, the passage containing the answer in the top 5): old
  assistant 56%, new assistant **79%**. English 50% → 87%, Urdu 70% → 87%.
- **Real answers checked by hand:** of 66 real answers to questions asked in all three languages, **60 were
  correct (91%)**: English 25/25, Urdu 13/13, Roman Urdu 22/28. A further 84 questions of that run got no
  real answer because the free model quotas ran out; they are not counted.
- **Roman Urdu is the weakest language**: its errors were answering a different question or naming the wrong
  pest.

---

## 7. Limits

- **Free model quotas** allow roughly 30-40 answered questions a day; then the assistant falls back to
  passage extracts. A paid Gemini key or OpenRouter credit removes this.
- **Most translations are machine-made and not yet reviewed by a person** (597 flagged for review). The number
  check catches wrong figures, not wrong names: one Gemini translation named the wrong insecticide.
- **Coverage follows the knowledge base**: crop rotation data is thin, and some answers hedge where the only
  source is an international (FAO) guide.
- **Roman Urdu** is understood less reliably than English and Urdu.
