#!/usr/bin/env python3
"""Extract assistant text and per-run stats from an `opencode run --format json` stream.

Usage: extract.py <raw-jsonl> <text-out>
Prints a JSON object with the measured stats; unmeasurable values are null.

Event shapes verified against opencode v2.5.0 (`opencode run --format json`):
  {"type":"text",       "part":{"text": <delta>, ...}}
  {"type":"tool_use",   "part":{"type":"tool", "tool": <name>, "state":{...}}}
  {"type":"step_finish","part":{"reason":"stop|length|...", "tokens":{"input":N,"output":N,"reasoning":N,...}}}
  {"type":"error",      "error":{...}}
"""
import json
import re
import sys

SESSION_RE = re.compile(r"\bses_[A-Za-z0-9]+")


def find_session(node):
    """The session id an event names, by key first and by shape second."""
    if isinstance(node, dict):
        for key, value in node.items():
            if key in ("sessionID", "sessionId", "session_id") \
                    and isinstance(value, str) and value.startswith("ses_"):
                return value
        for value in node.values():
            found = find_session(value)
            if found:
                return found
    elif isinstance(node, list):
        for value in node:
            found = find_session(value)
            if found:
                return found
    return None


def main() -> int:
    if len(sys.argv) >= 3 and sys.argv[1] == "--session":
        # Print the first session id in a stream; a partial trailing line is ignored.
        with open(sys.argv[2], "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                try:
                    ev = json.loads(line)
                except json.JSONDecodeError:
                    continue
                found = find_session(ev)
                if found is None:
                    match = SESSION_RE.search(line)
                    found = match.group(0) if match else None
                if found:
                    print(found)
                    return 0
        return 1

    raw_path, text_path = sys.argv[1], sys.argv[2]
    texts = []
    tool_calls = 0
    reasoning = 0
    completion = 0
    saw_reasoning = False
    saw_completion = False
    truncated = False
    error_event = False
    reasons = []
    session_id = None

    with open(raw_path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                ev = json.loads(line)
            except json.JSONDecodeError:
                continue
            if session_id is None:
                session_id = find_session(ev)
                if session_id is None:
                    match = SESSION_RE.search(line)
                    if match:
                        session_id = match.group(0)
            etype = ev.get("type")
            if etype == "text":
                texts.append(ev.get("part", {}).get("text") or "")
            elif etype == "tool_use":
                tool_calls += 1
            elif etype == "step_finish":
                part = ev.get("part", {})
                tokens = part.get("tokens") or {}
                if isinstance(tokens.get("reasoning"), int):
                    saw_reasoning = True
                    reasoning += tokens["reasoning"]
                if isinstance(tokens.get("output"), int):
                    saw_completion = True
                    completion += tokens["output"]
                reason = part.get("reason")
                if reason:
                    reasons.append(reason)
                    if reason == "length":
                        truncated = True
            elif etype == "error":
                error_event = True

    text = "".join(texts)
    with open(text_path, "w", encoding="utf-8") as fh:
        fh.write(text)

    quoted = " ".join(text.split())[:300]
    stats = {
        "session_id": session_id,
        "assistant_chars": len(text),
        "assistant_lines": len(text.splitlines()),
        "tool_calls": tool_calls,
        "reasoning_tokens": reasoning if saw_reasoning else None,
        "completion_tokens": completion if saw_completion else None,
        "truncated": truncated,
        "step_reasons": reasons,
        "error_event": error_event,
        "quoted_answer": quoted,
    }
    print(json.dumps(stats))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
