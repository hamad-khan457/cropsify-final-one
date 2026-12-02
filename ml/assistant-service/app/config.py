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

# ── The language model ──────────────────────────────────────────────────────────
#   openrouter  a cloud model through OpenRouter (default)
#   ollama      a self-hosted model in the `ollama` container (compose profile `llm`),
#               falling back to OpenRouter when it fails and a key is set
#   fake        deterministic answers, no network (tests, demos without a key)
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
