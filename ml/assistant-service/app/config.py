"""Configuration, read from the environment only."""
from __future__ import annotations

import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent

SERVICE_NAME = "cropsify-assistant-service"
SERVICE_VERSION = "1.0.0"
API_PREFIX = "/api/v1"

# Shared secret the Node API sends as X-Service-Token on every /api/v1 call. Empty
# disables the API - it never means "accept anything". Answers cost language-model
# calls, so nothing here is open.
SERVICE_TOKEN = os.getenv("ASSISTANT_SERVICE_TOKEN", "")

# This service's own database (cropsify_assistant) and schema. It holds the knowledge
# base only; no other service reads it, and this service reads no one else's.
DATABASE_URL = os.getenv("DATABASE_URL", "")
DATABASE_SCHEMA = os.getenv("DATABASE_SCHEMA", "assistant_kb")

# ── Knowledge base: the multilingual embedding model behind meaning-based search ──
# Changing it re-embeds every passage on the next load.
KB_EMBED_MODEL = os.getenv("KB_EMBED_MODEL", "intfloat/multilingual-e5-small")
# A passage less similar than this is not a vector match at all. Empty: the model's
# own calibrated default (kb_embed.MIN_SIMILARITY).
KB_VECTOR_MIN_SIMILARITY = os.getenv("KB_VECTOR_MIN_SIMILARITY", "")
# Load the model at startup rather than on the first question. Off in tests.
KB_EMBED_WARMUP = os.getenv("KB_EMBED_WARMUP", "1") == "1"

# ── Knowledge base: the cross-encoder that reranks fused candidates (ASSISTANT_USE_RERANK) ──
# Baked into the Docker image only when the build argument KB_RERANK_MODEL is set.
KB_RERANK_MODEL = os.getenv("KB_RERANK_MODEL", "BAAI/bge-reranker-v2-m3")
# Where it runs: cpu (default; about 30 s a search with 10 candidates), cuda (an NVIDIA GPU,
# falling back to cpu with a warning when torch sees none) or auto (cuda when present).
# A GPU needs the CUDA build of torch: docker-compose.gpu.yml, or docs/GPU-SETUP.md for a venv.
KB_RERANK_DEVICE = os.getenv("KB_RERANK_DEVICE", "cpu").strip().lower()
# Half precision on the GPU: auto = only on cards with tensor cores (compute capability 7.0+ and
# not a GTX: a GTX 1650 took 9.5 s a search in fp16, 2.3 s in fp32), 1 = always, 0 = never.
# Ignored on cpu. bge-reranker-v2-m3 needs about 1.2 GB of GPU memory in fp16, 2.3 GB in fp32.
KB_RERANK_FP16 = os.getenv("KB_RERANK_FP16", "auto").strip().lower()

# ── The language model ──────────────────────────────────────────────────────────
#   openrouter  a cloud model through OpenRouter (default)
#   ollama      a self-hosted model in the `ollama` container (compose profile `llm`),
#               falling back to OpenRouter when it fails and a key is set
#   fake        deterministic answers, no network (tests, demos without a key)
#   bridge      no network, no key: each request is written to LLM_BRIDGE_DIR and the reply is
#               read back from a file (scripts/llm_bridge.py; a person or a Claude Code subagent
#               plays the model). Testing the farm agent without API credits; never production.
LLM_PROVIDER = os.getenv("LLM_PROVIDER", "openrouter").strip().lower()
OPENROUTER_API_KEY = os.getenv("OPENROUTER_API_KEY", "")
OPENROUTER_BASE_URL = os.getenv("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1").rstrip("/")
ASSISTANT_MODEL = os.getenv("ASSISTANT_MODEL", "openrouter/auto")
ASSISTANT_FALLBACK_MODEL = os.getenv("ASSISTANT_FALLBACK_MODEL", "")
ASSISTANT_REWRITE_MODEL = os.getenv("ASSISTANT_REWRITE_MODEL", "")
# Reasoning ("thinking") models spend the answer's token budget before writing a word, and
# the free OpenRouter models are mostly reasoning models: off unless set to 1.
ASSISTANT_REASONING = os.getenv("ASSISTANT_REASONING", "0") == "1"
OLLAMA_URL = os.getenv("OLLAMA_URL", "http://ollama:11434").rstrip("/")
OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "qwen2.5:7b")
LLM_TIMEOUT_S = float(os.getenv("LLM_TIMEOUT_S", "30"))

# ── Provider chains (contracts section 8) ───────────────────────────────────────
# Per purpose, comma-separated `provider:model` links tried in order while no text has
# been written: gemini, groq, openrouter (or ollama). A link whose provider has no key is
# skipped. A purpose with no chain keeps the settings above (ASSISTANT_MODEL ... on
# OpenRouter, or Ollama). LLM_PROVIDER=fake still wins over any chain.
#   ASSISTANT_ANSWER_CHAIN=gemini:gemini-3.5-flash-lite,groq:openai/gpt-oss-120b,openrouter:openrouter/free
ASSISTANT_REWRITE_CHAIN = os.getenv("ASSISTANT_REWRITE_CHAIN", "")
ASSISTANT_ANSWER_CHAIN = os.getenv("ASSISTANT_ANSWER_CHAIN", "")
ASSISTANT_TRANSLATE_CHAIN = os.getenv("ASSISTANT_TRANSLATE_CHAIN", "")
# The autonomous farm agent's tool-calling step (POST /agent/step, docs/AGENT-IMPLEMENTATION.md).
ASSISTANT_AGENT_CHAIN = os.getenv("ASSISTANT_AGENT_CHAIN", "")
GEMINI_API_KEY = os.getenv("GEMINI_API_KEY", "")
GEMINI_BASE_URL = os.getenv("GEMINI_BASE_URL",
                            "https://generativelanguage.googleapis.com/v1beta/openai").rstrip("/")
GROQ_API_KEY = os.getenv("GROQ_API_KEY", "")
GROQ_BASE_URL = os.getenv("GROQ_BASE_URL", "https://api.groq.com/openai/v1").rstrip("/")

# ── The rewrite ("understand the question", contracts section 5) ─────────────────
# 1: one English query + the crop id + topic ids (rewrite v2). 0: the older English and
# Urdu keyword queries, kept for comparison in the evaluation.
ASSISTANT_REWRITE_V2 = os.getenv("ASSISTANT_REWRITE_V2", "0") == "1"

# ── Feature flags read on every call (contracts section 9), so an evaluation can switch
# them: ASSISTANT_NUMBER_CHECK (C4), ASSISTANT_USE_HYDE (B7: the rewrite's hypothetical
# passage goes to the search), ASSISTANT_USE_TWINS / ASSISTANT_USE_DECOMPOSITION (search).
def flag(name: str) -> bool:
    return os.getenv(name, "0").strip() == "1"
