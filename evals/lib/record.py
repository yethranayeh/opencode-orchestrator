#!/usr/bin/env python3
"""Append one JSONL record per run.

Usage: record.py <stats-json-file> <grade-file> <out-jsonl> <arm> <probe> <rep> <seconds> <exit-code> \
                  [model] [session-id] [agent] [started-at]
"""
import json
import sys


def parse_fields(grade_text: str):
    fields = {}
    for line in grade_text.splitlines():
        if "=" in line and not line.startswith(("PASS:", "FAIL:")):
            key, _, value = line.partition("=")
            key = key.strip()
            if key and " " not in key:
                fields[key] = value.strip()
    return fields or None


def main() -> int:
    (stats_path, grade_path, out_path, arm, probe, rep, seconds, rc) = sys.argv[1:9]
    model = sys.argv[9] if len(sys.argv) > 9 else None
    session_id = sys.argv[10] if len(sys.argv) > 10 else None
    agent = sys.argv[11] if len(sys.argv) > 11 else None
    started_at = sys.argv[12] if len(sys.argv) > 12 else None
    session_id = session_id or None
    with open(stats_path, encoding="utf-8") as fh:
        stats = json.load(fh)
    with open(grade_path, encoding="utf-8", errors="replace") as fh:
        grade_text = fh.read()

    pass_value = None
    for line in grade_text.splitlines():
        if line.startswith("PASS:"):
            pass_value = True
            break
        if line.startswith("FAIL:"):
            pass_value = False
            break

    exit_code = int(rc)
    record = {
        "arm": arm,
        "agent": agent,
        "model": model,
        "session_id": session_id,
        "started_at": started_at,
        "probe": probe,
        "rep": int(rep),
        "pass": pass_value,
        "fields": parse_fields(grade_text),
        "assistant_chars": stats.get("assistant_chars"),
        "assistant_lines": stats.get("assistant_lines"),
        "tool_calls": stats.get("tool_calls"),
        "seconds": round(float(seconds), 2),
        "failed": exit_code != 0 or bool(stats.get("truncated")) or bool(stats.get("error_event"))
                  or not session_id,
        "reasoning_tokens": stats.get("reasoning_tokens"),
        "completion_tokens": stats.get("completion_tokens"),
        "quoted_answer": stats.get("quoted_answer"),
    }
    with open(out_path, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
