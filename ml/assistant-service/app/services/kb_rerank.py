"""The second stage of search: a cross-encoder reads the question and each candidate passage
together and scores how well the passage answers it (ASSISTANT_USE_RERANK).

Fusion (RRF) ranks by positions in lists made from the question's words and its meaning,
never by reading question and passage side by side, and its scores cannot say "not
relevant". The reranker can: kb_search takes RERANK_POOL fused candidates, this scores them,
and only those at or above RERANK_MIN_SCORE reach the model (at least RERANK_MIN_KEEP, at most
the search's limit), best first.

The model, BAAI/bge-reranker-v2-m3 by default (KB_RERANK_MODEL), is multilingual; it is
given the English side of each twin group and the English query, which every question has
after rewrite v2. Scores are the model's raw logit put through a sigmoid here, not by the
library, so a threshold means the same under every sentence-transformers version.

Loaded like the embedding model (kb_embed): on first use or at startup, once; a failed load
is not retried for five minutes, and meanwhile search keeps the fused order - reranking is
an improvement, never a dependency.
"""
from __future__ import annotations

import logging
import math
import threading
import time
from dataclasses import dataclass
from typing import Callable, Sequence

from app import config

log = logging.getLogger(__name__)

RETRY_AFTER_FAILURE_SECONDS = 300
MAX_LENGTH = 512       # tokens of question + passage the model reads
BATCH_SIZE = 16


class RerankUnavailable(RuntimeError):
    """The reranking model cannot be loaded."""


@dataclass(frozen=True)
class Reranker:
    name: str
    score: Callable[[str, Sequence[str]], list[float]]   # query, passages -> 0..1, one each
    device: str = "cpu"                                   # "cpu", "cuda" or "cuda fp16"


_lock = threading.Lock()
_reranker: Reranker | None = None
_failed_at: float | None = None
_failure: str = ""


def sigmoid(x: float) -> float:
    return 1.0 / (1.0 + math.exp(-x)) if x >= 0 else math.exp(x) / (1.0 + math.exp(x))


def pick_device(requested: str, cuda_available: bool) -> str:
    """KB_RERANK_DEVICE -> "cpu" or "cuda". cuda without a visible GPU falls back to cpu:
    reranking slowly still beats not reranking, and the warning says why it is slow."""
    if requested in ("cuda", "gpu", "auto"):
        if cuda_available:
            return "cuda"
        if requested != "auto":
            log.warning("KB_RERANK_DEVICE=%s but torch sees no CUDA GPU (CPU-only torch, or no "
                        "driver): reranking on the CPU", requested)
        return "cpu"
    if requested not in ("cpu", ""):
        log.warning("KB_RERANK_DEVICE=%r is not cpu, cuda or auto: reranking on the CPU", requested)
    return "cpu"


def use_fp16(setting: str, capability: tuple[int, int], name: str = "") -> bool:
    """KB_RERANK_FP16 on a GPU of the given compute capability and name. auto: only on cards
    with tensor cores, i.e. 7.0+ and not a GTX. GTX 16xx shares 7.5 with RTX 20xx but has no
    tensor cores: a GTX 1650 measured 9.5 s per search in fp16 against 2.3 s in fp32. Consumer
    Pascal cards (6.x, GTX 10xx) are slow in fp16 too."""
    if setting in ("1", "true", "yes", "on"):
        return True
    if setting in ("0", "false", "no", "off"):
        return False
    return capability >= (7, 0) and "GTX" not in name.upper()


def _load_model(name: str) -> Reranker:
    import torch  # heavy: imported on first use
    from sentence_transformers import CrossEncoder

    device = pick_device(config.KB_RERANK_DEVICE, torch.cuda.is_available())
    model = CrossEncoder(name, device=device, max_length=MAX_LENGTH)
    label = device
    if device == "cuda":
        capability = torch.cuda.get_device_capability(0)
        if use_fp16(config.KB_RERANK_FP16, capability, torch.cuda.get_device_name(0)):
            model.model.half()                 # same weights, half the memory, ~2x faster
            label = "cuda fp16"
        log.info("reranking on %s (compute capability %d.%d, %s)", torch.cuda.get_device_name(0),
                 *capability, label)
    identity = torch.nn.Identity()

    def logits(pairs: list[list[str]]):
        try:                                   # sentence-transformers 4 and later
            return model.predict(pairs, batch_size=BATCH_SIZE, activation_fn=identity,
                                 convert_to_numpy=True, show_progress_bar=False)
        except TypeError:                      # 3.x
            return model.predict(pairs, batch_size=BATCH_SIZE, activation_fct=identity,
                                 convert_to_numpy=True, show_progress_bar=False)

    def score(query: str, passages: Sequence[str]) -> list[float]:
        if not passages:
            return []
        return [sigmoid(float(x)) for x in logits([[query, p] for p in passages])]

    if device == "cuda":
        score("warm-up", ["warm-up"])          # CUDA's first call sets up kernels: not on a farmer's question
    return Reranker(name=name, score=score, device=label)


def reranker() -> Reranker:
    """The configured model, loaded once. A failed load is not retried for five minutes."""
    global _reranker, _failed_at, _failure
    if _reranker is not None:
        return _reranker
    with _lock:
        if _reranker is not None:
            return _reranker
        if _failed_at is not None and time.monotonic() - _failed_at < RETRY_AFTER_FAILURE_SECONDS:
            raise RerankUnavailable(_failure)
        try:
            if not config.KB_RERANK_MODEL:
                raise RuntimeError("KB_RERANK_MODEL is empty: no reranking model in this image")
            started = time.monotonic()
            _reranker = _load_model(config.KB_RERANK_MODEL)
            log.info("reranking model %s loaded on %s in %.1fs", config.KB_RERANK_MODEL,
                     _reranker.device, time.monotonic() - started)
        except Exception as exc:  # ImportError, missing files, no network: all mean "keep the fused order"
            _failed_at, _failure = time.monotonic(), f"{config.KB_RERANK_MODEL}: {exc}"
            log.warning("reranking model unavailable, search keeps the fused order: %s", _failure)
            raise RerankUnavailable(_failure) from exc
        return _reranker


def use_reranker(r: Reranker | None) -> None:
    """Replace the model (tests: a deterministic stand-in; None: the configured one again)."""
    global _reranker, _failed_at, _failure
    with _lock:
        _reranker, _failed_at, _failure = r, None, ""


def status() -> dict:
    """For /health: whether reranking is ready, without loading the model."""
    if _reranker is not None:
        return {"model": _reranker.name, "state": "loaded", "device": _reranker.device}
    if _failed_at is not None:
        return {"model": config.KB_RERANK_MODEL, "state": "unavailable", "device": config.KB_RERANK_DEVICE}
    return {"model": config.KB_RERANK_MODEL, "state": "not loaded", "device": config.KB_RERANK_DEVICE}


def select(scored: Sequence[tuple[str, float]], *, threshold: float | None, min_keep: int,
           max_keep: int) -> list[tuple[str, float]]:
    """The ids worth sending, best first: those scoring at least `threshold`, but never fewer
    than `min_keep` (the best of what there is) nor more than `max_keep`. No threshold: the
    best `max_keep`. Ties keep their fused order."""
    order = sorted(scored, key=lambda item: -item[1])        # stable: fused order breaks ties
    if threshold is None:
        return order[:max_keep]
    passing = [item for item in order if item[1] >= threshold]
    return order[:max(min(len(passing), max_keep), min(min_keep, max_keep))]
