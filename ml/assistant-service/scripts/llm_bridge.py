"""Answer the bridge model's requests by hand (or as a Claude Code subagent): LLM_PROVIDER=bridge.

The service writes each model request to LLM_BRIDGE_DIR as req-<id>.json and waits for
res-<id>.json (app/services/llm.py, the bridge). This script is the other side:

    python scripts/llm_bridge.py next --dir DIR [--wait 600]
        Waits for the oldest unanswered request and prints it compactly: the system rules and
        the tool list only when they differ from the last ones printed, the facts and trigger
        at the start of each run, and after that only what is new in the conversation (the
        tool results of the calls last made).
    python scripts/llm_bridge.py reply ID --dir DIR < reply.json
        Answers request ID. The JSON is {"tool_calls": [{"name": ..., "arguments": {...}}]}
        to call tools, or {"text": "..."} to finish (the summary), or {"error": "..."}.
    python scripts/llm_bridge.py status --dir DIR
        How many requests were answered and which wait.

Nothing here calls a model or reads a key: what answers is whoever runs this script.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
import time
import uuid
from pathlib import Path

FACTS = "\n\n## Facts\n\n"
FINAL_LINE = "This is the last round: no tools are available now. Write the summary."
STATE = ".shown.json"


def _hash(value) -> str:
    return hashlib.sha1(json.dumps(value, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()[:12]


def pending(folder: Path) -> list[Path]:
    return sorted(p for p in folder.glob("req-*.json") if not (folder / ("res-" + p.name[4:])).exists())


def _state(folder: Path) -> dict:
    path = folder / STATE
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}


def _save_state(folder: Path, state: dict) -> None:
    (folder / STATE).write_text(json.dumps(state), encoding="utf-8")


def tool_line(tool: dict) -> str:
    fn = tool.get("function", tool)
    params = fn.get("parameters") or {}
    required = set(params.get("required") or [])
    parts = []
    for name, spec in (params.get("properties") or {}).items():
        kind = spec.get("type", "any")
        if isinstance(kind, list):
            kind = "|".join(kind)
        if spec.get("enum"):
            kind = "|".join(map(str, spec["enum"]))
        parts.append(f"{name}{'' if name in required else '?'}: {kind}")
    return f"- {fn.get('name')}({', '.join(parts)}): {fn.get('description', '')}"


def show(request: dict, state: dict) -> str:
    """The request as text, leaving out what this reader was already shown."""
    messages = request["messages"]
    system = next((m["content"] for m in messages if m["role"] == "system"), "")
    rules, _, facts = system.partition(FACTS)
    final = FINAL_LINE in rules
    rules = rules.replace("\n" + FINAL_LINE, "")
    rest = [m for m in messages if m["role"] != "system"]
    run_key = _hash([facts, rest[0]["content"] if rest else ""])
    out = [f"=== REQUEST {request['id']}  purpose={request['purpose']}"
           + ("  FINAL ROUND: no tools now, reply with {\"text\": summary}" if final else "")]

    if _hash(rules) != state.get("rules"):
        out += ["--- SYSTEM RULES (unchanged until printed again) ---", rules.strip()]
        state["rules"] = _hash(rules)
    tools = request.get("tools") or []
    if tools and _hash(tools) != state.get("tools"):
        out += ["--- TOOLS (unchanged until printed again) ---", *(tool_line(t) for t in tools)]
        state["tools"] = _hash(tools)

    # A new run: other facts or trigger, or a conversation that starts again (only the trigger, or
    # shorter than what was shown) - two runs of one farm on one day have the same facts.
    if run_key != state.get("run") or len(rest) <= 1 or len(rest) < state.get("seen", 0):
        state["run"], state["seen"] = run_key, 0
        out += ["--- NEW RUN: FACTS ---", facts.strip()]
    seen = state.get("seen", 0)
    # The reply last written (an assistant turn right after what was shown) is not repeated; a
    # correction from the service (a user turn there instead) is shown.
    skip = seen + 1 if seen and len(rest) > seen and rest[seen]["role"] == "assistant" else seen
    new = rest[skip:]
    if seen:
        out.append(f"--- CONVERSATION (new since your last reply; {seen} earlier messages not repeated) ---")
    else:
        out.append("--- CONVERSATION ---")
    for m in new:
        if m["role"] == "assistant":
            calls = [f"{c['function']['name']}({c['function'].get('arguments', '')})" for c in m.get("tool_calls") or []]
            out.append(f"[assistant] {m.get('content') or ''} {'; '.join(calls)}".strip())
        elif m["role"] == "tool":
            out.append(f"[tool result {m.get('tool_call_id', '')}] {m['content']}")
        else:
            out.append(f"[{m['role']}] {m['content']}")
    state["seen"] = len(rest)
    return "\n".join(out)


def cmd_next(folder: Path, wait: float) -> int:
    folder.mkdir(parents=True, exist_ok=True)
    deadline = time.monotonic() + wait
    while True:
        waiting = pending(folder)
        if waiting:
            break
        if time.monotonic() > deadline:
            print(f"NO REQUEST after {wait:.0f} s")
            return 3
        time.sleep(0.5)
    request = json.loads(waiting[0].read_text(encoding="utf-8"))
    state = _state(folder)
    text = show(request, state)
    _save_state(folder, state)
    sys.stdout.reconfigure(encoding="utf-8")
    print(text)
    return 0


def cmd_reply(folder: Path, rid: str, raw: str) -> int:
    if not (folder / f"req-{rid}.json").exists():
        print(f"no request {rid}", file=sys.stderr)
        return 2
    reply = json.loads(raw)
    if not isinstance(reply, dict) or not ({"tool_calls", "text", "error"} & set(reply)):
        print('reply must be {"tool_calls": [...]}, {"text": "..."} or {"error": "..."}', file=sys.stderr)
        return 2
    for call in reply.get("tool_calls") or []:
        if not isinstance(call.get("arguments", {}), dict) or not call.get("name"):
            print("each tool call needs a name and an arguments object", file=sys.stderr)
            return 2
        call.setdefault("id", f"call_{uuid.uuid4().hex[:8]}")
    tmp = folder / f".res-{rid}.tmp"
    tmp.write_text(json.dumps(reply, ensure_ascii=False), encoding="utf-8")
    tmp.replace(folder / f"res-{rid}.json")
    print(f"answered {rid}")
    return 0


def cmd_status(folder: Path) -> int:
    asked = sorted(folder.glob("req-*.json"))
    waiting = pending(folder)
    print(f"{len(asked) - len(waiting)} answered, {len(waiting)} waiting: {', '.join(p.stem[4:] for p in waiting)}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    for name in ("next", "reply", "status"):
        p = sub.add_parser(name)
        p.add_argument("--dir", type=Path, required=True)
        if name == "next":
            p.add_argument("--wait", type=float, default=600)
        if name == "reply":
            p.add_argument("id")
    args = parser.parse_args(argv)
    if args.cmd == "next":
        return cmd_next(args.dir, args.wait)
    if args.cmd == "reply":
        # Bytes, decoded as UTF-8: Windows would read stdin in its ANSI code page and fail on Urdu.
        return cmd_reply(args.dir, args.id, sys.stdin.buffer.read().decode("utf-8-sig"))
    return cmd_status(args.dir)


if __name__ == "__main__":
    sys.exit(main())
