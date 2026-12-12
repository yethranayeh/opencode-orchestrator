#!/usr/bin/env python3
"""List what an agent run actually did — from its stream, or from a live session.

A report can be wrong; the run cannot. Two sources carry the same truth:

  * an `opencode run --format json` stream, for scripted runs;
  * the daemon's messages for a subagent — `opencode api GET /api/session/<id>/message`, where each
    assistant message holds `content` parts of type `tool` with the input and the exit code.

    python3 evals/lib/audit.py run.jsonl              # one line per tool call
    python3 evals/lib/audit.py --session ses_xxx      # a subagent, after it reports
    python3 evals/lib/audit.py run.jsonl --paths      # only path arguments
    python3 evals/lib/audit.py --session ses_xxx --json

Exit 1 when the run made no tool call at all, 0 otherwise. Read-only.
"""
import argparse
import json
import subprocess
import sys

ARGS_OF_INTEREST = ('command', 'cmd', 'filePath', 'file_path', 'path', 'pattern', 'query', 'url')
PATH_KEYS = ('filePath', 'file_path', 'path')


def walk_args(value, found):
    if isinstance(value, dict):
        for key, inner in value.items():
            if key in ARGS_OF_INTEREST and isinstance(inner, (str, int, float)):
                found.append((key, str(inner)))
            else:
                walk_args(inner, found)
    elif isinstance(value, list):
        for item in value:
            walk_args(item, found)


def from_stream(path):
    """Tool calls in an `opencode run --format json` stream."""
    out = []
    with open(path, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                ev = json.loads(line)
            except json.JSONDecodeError:
                continue
            if ev.get('type') != 'tool_use':
                continue
            part = ev.get('part') or {}
            state = part.get('state') or {}
            out.append(make_call(part.get('tool') or part.get('name'),
                                 part.get('input') or state.get('input') or {},
                                 state.get('status'), (state.get('metadata') or {}).get('exit')))
    return out


def from_session(session_id):
    """Tool calls in a live or finished subagent."""
    out = subprocess.run(['opencode', 'api', 'GET', '/api/session/%s/message' % session_id],
                         capture_output=True, text=True, timeout=30)
    if out.returncode != 0:
        sys.exit('cannot read session %s: %s' % (session_id, (out.stderr or out.stdout).strip()[:160]))
    data = json.loads(out.stdout)
    messages = data.get('data', data) if isinstance(data, dict) else data
    calls = []
    for message in messages:
        if message.get('type') != 'assistant':
            continue
        for part in message.get('content') or []:
            if part.get('type') != 'tool':
                continue
            state = part.get('state') or {}
            calls.append(make_call(part.get('name'), state.get('input') or {},
                                   state.get('status'), (state.get('metadata') or {}).get('exit')))
    return calls


def make_call(tool, arguments, status, exit_code):
    found = []
    walk_args(arguments, found)
    return {'tool': tool or '?', 'args': found, 'status': status, 'exit': exit_code}


def main():
    ap = argparse.ArgumentParser(description='Audit the tool calls in an agent run.')
    ap.add_argument('stream', nargs='?', help='an opencode run --format json file')
    ap.add_argument('--session', metavar='ID', help='read a session instead of a stream')
    ap.add_argument('--paths', action='store_true', help='print only path-like arguments')
    ap.add_argument('--json', action='store_true')
    args = ap.parse_args()
    if not args.stream and not args.session:
        ap.error('give a stream file or --session ID')

    calls = from_session(args.session) if args.session else from_stream(args.stream)
    if args.json:
        print(json.dumps(calls, indent=1))
        return 0 if calls else 1
    if not calls:
        print('no tool call in this run')
        return 1
    for n, call in enumerate(calls, 1):
        pairs = call['args']
        if args.paths:
            pairs = [(k, v) for k, v in pairs if k in PATH_KEYS]
            if not pairs:
                continue
        text = ' · '.join('%s=%s' % kv for kv in pairs) or '(no arguments recorded)'
        exit_note = '' if call['exit'] is None else '  [exit %s]' % call['exit']
        print('%2d. %s: %s%s' % (n, call['tool'], text, exit_note))
    print('\n%d tool call(s)' % len(calls))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
