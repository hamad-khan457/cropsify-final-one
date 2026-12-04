"""The number check (ASSISTANT_NUMBER_CHECK, contracts section 12): every number an answer
states must be in the passages it cites.

A farmer acts on a dose, a seed rate or a date, so a number the model made up, converted or
mis-copied is the most harmful mistake it can make. The check reads every quantity of the
answer (text_tools.extract_numbers: digits, ranges, Urdu and English number words, Urdu
fractions, dates) and looks for it in the cited passages - both the Urdu and the English
text of each cited twin group. Citation markers [n], list numbering and the helpline are
not numbers. Pure: no I/O, no model call (answer.py regenerates and decides).
"""
from __future__ import annotations

import re
from dataclasses import dataclass

from app.text_tools import numbers_match
from app.services import prompts

_CITATION = re.compile(r"\[[0-9]{1,2}(?:\s*[,،]\s*[0-9]{1,2})*\]")
_LIST_MARKER = re.compile(r"^(\s*(?:[0-9]{1,2}[.)]|[-*•])\s+)")
_SENTENCE_END = re.compile(r"(?<=[.!?۔؟])\s+")


@dataclass(frozen=True)
class Unsupported:
    sentence: str            # as written in the answer
    numbers: tuple[str, ...]  # the numbers no cited passage has, as text_tools describes them


def source_text(hits: list[dict]) -> str:
    """Everything the cited passages say, in both languages: the text the model was shown
    (doses removed from non-Pakistani sources), the group's other-language text, and the
    source's label - its edition ("2023-24") and page may be named in the answer."""
    parts = []
    for hit in hits:
        parts.append(prompts.citation_label(hit))
        texts = {hit.get("content") or "", hit.get("urdu_text") or "", hit.get("english_text") or ""}
        if hit["citation"]["country"] != "PK":
            texts = {prompts.redact_doses(t) for t in texts}
        parts.extend(t for t in texts if t)
    return "\n\n".join(parts)


def _claims(sentence: str) -> str:
    """The sentence with what is not a claim taken out: citation markers and the helpline."""
    return prompts.HELPLINE_PATTERN.sub(" ", _CITATION.sub(" ", sentence))


def _segments(answer: str) -> list[tuple[str, str, list[str]]]:
    """(line, list marker, sentences) for every line of the answer."""
    out = []
    for line in answer.split("\n"):
        m = _LIST_MARKER.match(line)
        marker = m.group(1) if m else ""
        body = line[len(marker):]
        out.append((line, marker, [s for s in _SENTENCE_END.split(body) if s.strip()]))
    return out


def unsupported(answer: str, source: str) -> list[Unsupported]:
    """The sentences of `answer` that state a number `source` does not contain. Number
    words, fractions and months count ("one and a half bags", "in November"), so every
    sentence is read, not only those with digits."""
    sentences = [s for _, _, line in _segments(answer) for s in line if _claims(s).strip()]
    # One pass over the whole answer first: reading the passages is the slow part, and most
    # answers pass. Only a failing answer is read again sentence by sentence.
    _, details = numbers_match(source, "\n".join(_claims(s) for s in sentences))
    if not details["extra"]:
        return []
    bad = []
    for sentence in sentences:
        _, details = numbers_match(source, _claims(sentence))
        if details["extra"]:
            bad.append(Unsupported(sentence, tuple(details["extra"])))
    return bad


def has_words(text: str) -> bool:
    """Is anything left of an answer once its citation markers are taken out?"""
    return bool(re.search(r"\w", _CITATION.sub("", text)))


def drop(answer: str, bad: list[Unsupported]) -> str:
    """The answer without the unsupported sentences; a line left empty goes with its list
    marker. Blank lines between paragraphs are kept, never more than one in a row."""
    remove = {u.sentence for u in bad}
    lines = []
    for line, marker, sentences in _segments(answer):
        if not sentences:
            if lines and lines[-1].strip():
                lines.append("")                 # a paragraph break, once
            continue
        kept = [s for s in sentences if s not in remove]
        if not kept:
            continue
        lines.append(line if len(kept) == len(sentences) else marker + " ".join(kept))
    return "\n".join(lines).strip()
