"""One round of the autonomous farm agent (POST /agent/step, docs/AGENT-IMPLEMENTATION.md).

The Node API runs the loop: it sends the triggers, the facts, the tools and the transcript so
far; this service asks the model for its next move and checks it before it goes back:

 - Tool calls must name an offered tool with arguments its schema accepts (required keys,
   types, enums, patterns). A round with an unusable call is asked once more with the
   problems listed; still unusable -> AgentBadToolCall (HTTP 422 AGENT_BAD_TOOL_CALL) when no
   usable call is left, else the unusable ones are dropped and reported.
 - Every number in a write call's free text (reason, title, instructions, text_en, text_ur,
   add_note) must be in the facts, the triggers or the tool results (the number check of the
   chat answers). Otherwise the round is asked once more with the numbers named, and what is
   still unsupported is cut out sentence by sentence; a call whose reason, title or message is
   emptied is dropped.
 - The final round offers the tools with tool_choice "none": the model must write its summary.

What the model may actually do is not decided here: the backend's policy decides each write.
"""
from __future__ import annotations

import json
import logging
import re
from datetime import date

from app.models_agent import (MAX_CALLS_PER_ROUND, AgentStepRequest, AgentStepResponse, DroppedCall,
                              ToolCall, ToolSpec)
from app.services import llm, number_check, prompts

log = logging.getLogger(__name__)

# Free-text arguments of write tools: what a person reads, so what the number check reads.
FREE_TEXT = ("reason", "title", "instructions", "text_en", "text_ur", "add_note")
# A write call without these (once unsupported sentences are cut) is not sent at all.
REQUIRED_TEXT = ("reason", "title", "text_en", "text_ur")
MAX_TOKENS = 1200
MAX_SUMMARY = 1200
NO_SUMMARY = {"en": "The agent finished without writing a summary.",
              "ur": "ایجنٹ نے کام ختم کیا مگر خلاصہ نہیں لکھا۔"}
NO_CHANGE = {"en": "The agent checked the parcel and made no change.",
             "ur": "ایجنٹ نے پارسل کا جائزہ لیا اور کوئی تبدیلی نہیں کی۔"}

# A summary sentence in the first person that claims a change: which write tool would have made it.
# A claim whose tool was not called this run (or was refused) is taken out: the summary is a report
# of the run, so it may only say what the recorded actions show.
_FIRST_PERSON = re.compile(r"\bI\b|\bI've\b|\bI have\b|میں نے", re.IGNORECASE)
# "I left it alone rather than add a note" is a decision not to act (seen in the bridge evaluation).
_NEGATION = re.compile(r"\bnot\b|n't\b|\bno\b|\bnothing\b|\bwithout\b|\bnone\b|نہیں|کوئی تبدیلی"
                       r"|\b(?:left|leave|kept|keep)\s+(?:it|them|the task|t\d+)\s+"
                       r"(?:alone|unchanged|as (?:it|they) (?:is|are|was|were))", re.IGNORECASE)
_CLAIMS = {
    "cancel_task": [r"\bcancel", r"منسوخ"],
    # "created a scouting task", not "added a note to the DAP task" (a note is update_task)
    "create_task": [r"\b(?:created|made|added|scheduled|set up|opened)\s+(?:a|an|one)\s+(?:new\s+)?"
                    r"(?:(?!note\b|to\b)[\w-]+\s+){0,3}task\b", r"ٹاسک بنا", r"کام بنا"],
    "update_task": [r"\b(?:moved|rescheduled|postponed|brought forward|delayed|raised|lowered|reassigned|"
                    r"updated|changed)\b", r"\badded (?:a |my )?note", r"منتقل", r"ترجیح"],
    "notify": [r"\b(?:notified|informed|messaged|alerted|told)\b", r"\bsent (?:a |the )?(?:message|notice|note)",
               r"اطلاع دی", r"پیغام بھیج"],
    None: [r"\bpropos", r"تجویز"],   # any write
}
_SENTENCE_END = re.compile(r"(?<=[.!?۔])\s+")
_ISO_DATE = re.compile(r"\b(\d{4})-(\d{2})-(\d{2})\b")
_TYPES = {"string": str, "boolean": bool, "object": dict, "array": list}


class AgentBadToolCall(Exception):
    """The model's tool calls could not be used, even after one repair."""
    code = "AGENT_BAD_TOOL_CALL"
    status = 422


# ---------------------------------------------------------------------------
# What the model is sent
# ---------------------------------------------------------------------------

def _wire_tools(tools: list[ToolSpec]) -> list[dict]:
    return [{"type": "function",
             "function": {"name": t.name, "description": t.description, "parameters": t.parameters}}
            for t in tools]


def _wire_call(call: ToolCall) -> dict:
    wire = {"id": call.id, "type": "function",
            "function": {"name": call.name, "arguments": json.dumps(call.arguments, ensure_ascii=False)}}
    if call.extra_content:
        wire["extra_content"] = call.extra_content      # Gemini 3 refuses a call without its signature
    return wire


def messages(req: AgentStepRequest, correction: str | None = None) -> list[dict]:
    out = [{"role": "system", "content": prompts.agent_prompt(req.context, lang=req.lang, final=req.final)},
           {"role": "user", "content": prompts.agent_trigger_message([t.model_dump() for t in req.triggers])}]
    for entry in req.transcript:
        if entry.role == "assistant":
            if not entry.tool_calls and not (entry.content or "").strip():
                continue
            msg = {"role": "assistant", "content": entry.content or None}
            if entry.tool_calls:
                msg["tool_calls"] = [_wire_call(c) for c in entry.tool_calls]
            out.append(msg)
        else:
            out.append({"role": "tool", "tool_call_id": entry.tool_call_id or "", "content": entry.content or ""})
    if correction:
        out.append({"role": "user", "content": correction})
    return out


def source_text(req: AgentStepRequest) -> str:
    """What numbers may be copied from: the facts, the triggers and every tool result. Each ISO
    date is added in the forms people write it ("8 December 2026", "December 8"), so a reason
    saying "moved to 8 Dec" matches a due date of 2026-12-08."""
    parts = [*req.context, *(t.reason for t in req.triggers),
             *(e.content for e in req.transcript if e.role == "tool" and e.content)]
    text = "\n".join(parts)
    forms = set()
    for y, m, d in _ISO_DATE.findall(text):
        try:
            day = date(int(y), int(m), int(d))
        except ValueError:
            continue
        forms.add(f"{day.day} {day:%B} {day.year}; {day:%B} {day.day}")
    return text + ("\n" + "\n".join(sorted(forms)) if forms else "")


# ---------------------------------------------------------------------------
# Checking what comes back
# ---------------------------------------------------------------------------

def _type_ok(value, expected) -> bool:
    kinds = expected if isinstance(expected, list) else [expected]
    for kind in kinds:
        if kind == "null" and value is None:
            return True
        if kind == "integer" and isinstance(value, int) and not isinstance(value, bool):
            return True
        if kind == "number" and isinstance(value, (int, float)) and not isinstance(value, bool):
            return True
        if kind in _TYPES and isinstance(value, _TYPES[kind]):
            return True
    return False


def schema_problems(args: dict, schema: dict) -> list[str]:
    """The top-level checks a model gets wrong: missing required keys, wrong types, values
    outside an enum or a pattern, unknown keys when additionalProperties is false. The backend
    checks every argument again before anything is done."""
    props = schema.get("properties") or {}
    problems = [f"`{key}` is required" for key in schema.get("required") or []
                if args.get(key) is None or args.get(key) == ""]
    for key, value in args.items():
        spec = props.get(key)
        if spec is None:
            if schema.get("additionalProperties") is False:
                problems.append(f"`{key}` is not a parameter")
            continue
        if value is None:
            continue
        kind = spec.get("type")
        if kind and not _type_ok(value, kind):
            problems.append(f"`{key}` must be {kind if isinstance(kind, str) else ' or '.join(kind)}")
        elif "enum" in spec and value not in spec["enum"]:
            problems.append(f"`{key}` must be one of: {', '.join(map(str, spec['enum']))}")
        elif isinstance(value, str) and spec.get("pattern") and not re.fullmatch(spec["pattern"], value):
            problems.append(f"`{key}` must match {spec['pattern']}")
        elif isinstance(value, str) and spec.get("maxLength") and len(value) > spec["maxLength"]:
            problems.append(f"`{key}` is longer than {spec['maxLength']} characters")
    return problems


def _problems(call: dict, specs: dict[str, ToolSpec]) -> list[str]:
    spec = specs.get(call["name"])
    if spec is None:
        return [f"{call['name'] or '(no name)'} is not one of the tools"]
    if call["parse_error"]:
        return [f"{call['name']}: the arguments are not a JSON object"]
    return [f"{call['name']}: {p}" for p in schema_problems(call["arguments"], spec.parameters)]


def _sort(calls: list[dict], specs: dict[str, ToolSpec]) -> tuple[list[dict], list[str], list[DroppedCall]]:
    """(usable calls, problems, calls left out)."""
    usable, problems, dropped = [], [], []
    for call in calls:
        found = _problems(call, specs)
        if found:
            problems.extend(found)
            dropped.append(DroppedCall(name=call["name"] or "?", why="; ".join(found)))
        elif len(usable) >= MAX_CALLS_PER_ROUND:
            dropped.append(DroppedCall(name=call["name"], why=f"more than {MAX_CALLS_PER_ROUND} calls in one round"))
        else:
            usable.append(call)
    return usable, problems, dropped


def _unsupported_numbers(call: dict, specs: dict[str, ToolSpec], source: str) -> dict[str, list]:
    if not specs[call["name"]].write:
        return {}
    out = {}
    for key in FREE_TEXT:
        value = call["arguments"].get(key)
        if isinstance(value, str) and value.strip():
            bad = number_check.unsupported(value, source)
            if bad:
                out[key] = bad
    return out


def _add_usage(a: dict, b: dict) -> dict:
    return {k: (a.get(k) or 0) + (b.get(k) or 0) if a.get(k) is not None or b.get(k) is not None else None
            for k in ("prompt", "completion")}


# ---------------------------------------------------------------------------
# One round
# ---------------------------------------------------------------------------

class _Round:
    def __init__(self, req: AgentStepRequest):
        self.req = req
        self.specs = {t.name: t for t in req.tools}
        self.tools = _wire_tools(req.tools)
        self.source = source_text(req)
        self.usage: dict = {"prompt": None, "completion": None}
        self.latency = 0
        self.model: str | None = None
        self.repaired = False
        self.removed: list[str] = []
        self.dropped: list[DroppedCall] = []
        self.unbacked: list[str] = []

    def ask(self, correction: str | None = None) -> llm.Completion:
        out = llm.chat(messages(self.req, correction), purpose="agent", temperature=0, max_tokens=MAX_TOKENS,
                       tools=self.tools, tool_choice="none" if self.req.final else "auto")
        self.usage = _add_usage(self.usage, out.usage)
        self.latency += out.latency_ms or 0
        self.model = out.model
        return out

    def response(self, kind: str, *, calls: list[dict] | None = None, summary: str | None = None) -> AgentStepResponse:
        return AgentStepResponse(
            type=kind, summary=summary, model=self.model, usage=self.usage, latency_ms=self.latency,
            prompt_version=prompts.AGENT_PROMPT_VERSION, repaired=self.repaired, removed=self.removed,
            dropped=self.dropped, unbacked=self.unbacked,
            calls=[ToolCall(id=c["id"], name=c["name"], arguments=c["arguments"], extra_content=c.get("extra_content"))
                   for c in calls or []])

    def done(self, text: str) -> AgentStepResponse:
        """The summary, with sentences stating numbers the data lacks cut out (no second ask:
        it is a report of the run, not an action)."""
        text = (text or "").strip()
        bad = number_check.unsupported(text, self.source) if text else []
        if bad:
            self.removed.extend(u.sentence for u in bad)
            text = number_check.drop(text, bad)
        made = self.made()
        text, unbacked = unbacked_claims(text, made)
        if unbacked:
            log.warning("agent: %s claimed changes it did not make: %s", self.model, " | ".join(unbacked))
            self.unbacked.extend(unbacked)
        if not number_check.has_words(text):
            text = (NO_CHANGE if not made and unbacked else NO_SUMMARY).get(self.req.lang, NO_SUMMARY["en"])
        return self.response("done", summary=text[:MAX_SUMMARY])

    def made(self) -> set[str]:
        """The write tools that acted this run: called, and not refused or invalid."""
        writes = {name for name, spec in self.specs.items() if spec.write}
        called = {c.id: c.name for e in self.req.transcript for c in e.tool_calls if c.name in writes}
        made = set()
        for e in self.req.transcript:
            if e.role != "tool" or e.tool_call_id not in called:
                continue
            try:
                status = (json.loads(e.content or "{}") or {}).get("status")
            except (ValueError, AttributeError):
                status = None
            if status not in ("refused", "invalid", "error"):
                made.add(called[e.tool_call_id])
        return made

    def unique_ids(self, calls: list[dict]) -> None:
        """Call ids stay unique across the run: the tool results answer them by id."""
        seen = {c.id for e in self.req.transcript for c in e.tool_calls}
        n = sum(1 for e in self.req.transcript if e.role == "assistant") + 1
        for i, call in enumerate(calls):
            if call["id"] in seen:
                call["id"] = f"r{n}_{i + 1}"
            seen.add(call["id"])

    def run(self) -> AgentStepResponse:
        first = self.ask()
        if self.req.final or not first.tool_calls:
            if self.req.final and first.tool_calls:
                log.warning("agent: %s made tool calls in the final round; ignored", first.model)
            return self.done(first.text)

        calls, problems, dropped = _sort(first.tool_calls, self.specs)
        if problems:
            log.warning("agent: unusable tool calls from %s: %s", first.model, "; ".join(problems))
            self.repaired = True
            second = self.ask(prompts.agent_repair(problems))
            if not second.tool_calls:
                return self.done(second.text)
            calls, problems, dropped = _sort(second.tool_calls, self.specs)
            if not calls:
                raise AgentBadToolCall("The model's tool calls were unusable after a repair: " + "; ".join(problems))
        self.dropped.extend(dropped)

        calls = self.checked_numbers(calls)
        if not calls:
            return self.done(first.text)
        self.unique_ids(calls)
        return self.response("tool_calls", calls=calls)

    def checked_numbers(self, calls: list[dict]) -> list[dict]:
        bad = [_unsupported_numbers(c, self.specs, self.source) for c in calls]
        if any(bad):
            numbers = list(dict.fromkeys(n for fields in bad for us in fields.values() for u in us for n in u.numbers))
            log.warning("agent: write calls from %s state numbers not in the data: %s", self.model, "; ".join(numbers))
            self.repaired = True
            try:
                retry = self.ask(prompts.agent_stricter_numbers(numbers))
            except llm.LlmError as err:
                log.error("agent: the stricter round failed (%s); cutting the first round's sentences", err)
                retry = None
            if retry is not None and retry.tool_calls:
                usable, _, dropped = _sort(retry.tool_calls, self.specs)
                if usable:
                    calls, bad = usable, [_unsupported_numbers(c, self.specs, self.source) for c in usable]
                    self.dropped.extend(dropped)
        kept = []
        for call, fields in zip(calls, bad):
            emptied = None
            for key, unsupported in fields.items():
                self.removed.extend(u.sentence for u in unsupported)
                text = number_check.drop(call["arguments"][key], unsupported)
                if number_check.has_words(text):
                    call["arguments"][key] = text
                elif key in REQUIRED_TEXT:
                    emptied = key
                else:
                    call["arguments"].pop(key)
            if emptied:
                self.dropped.append(DroppedCall(name=call["name"],
                                                why=f"`{emptied}` stated only numbers not in the data"))
            else:
                kept.append(call)
        return kept


def unbacked_claims(text: str, made: set[str]) -> tuple[str, list[str]]:
    """The summary without its first-person sentences that claim a change no write call made."""
    if not text:
        return text, []
    kept, cut = [], []
    for sentence in _SENTENCE_END.split(text):
        claims = [] if not _FIRST_PERSON.search(sentence) or _NEGATION.search(sentence) else [
            tool for tool, patterns in _CLAIMS.items()
            if any(re.search(p, sentence, re.IGNORECASE) for p in patterns)]
        backed = all((made if tool is None else tool in made) for tool in claims)
        (kept if backed else cut).append(sentence)
    return " ".join(kept).strip(), cut


def step(req: AgentStepRequest) -> AgentStepResponse:
    """One round: the model's next tool calls, checked, or its summary. Raises llm.LlmError
    when no model answers, AgentBadToolCall when its calls stay unusable."""
    out = _Round(req).run()
    log.info("agent step: %s, %d call(s)%s, model %s, %s ms", out.type, len(out.calls),
             " (repaired)" if out.repaired else "", out.model, out.latency_ms)
    return out
