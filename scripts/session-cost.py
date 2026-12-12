#!/usr/bin/env python3
"""Per-session token and cost readout, read straight from OpenCode's own store.

Answers two questions the prompts cannot: what a fresh dispatch costs before it
does any work (the *cold start* — the first assistant turn's prompt, which is the
system prompt, the project instructions and the brief), and how the context grows
per turn inside one session.

    python3 scripts/session-cost.py --last 5
    python3 scripts/session-cost.py --session ses_…

Read-only: the database is opened with `mode=ro`, so this writes nothing.

The same figures are in the session's own message records; nothing is estimated.
`prompt` is `input + cache.read` — the whole context the model saw on that turn.
Older sessions live in the `message` table, newer ones in `session_message`; both
carry `tokens` and `cost` in their JSON.
"""
import argparse
import json
import os
import sqlite3
import sys
from pathlib import Path

DEFAULT_DB = Path(
    os.environ.get(
        'OPENCODE_DB',
        Path.home() / '.local/share/opencode/opencode.db',
    )
)


def connect(path):
    if not Path(path).exists():
        raise SystemExit(f'no database at {path} (set OPENCODE_DB)')
    uri = f'file:{path}?mode=ro'
    return sqlite3.connect(uri, uri=True)


def rows_for(con, session_id):
    """Assistant messages for one session, oldest first, from whichever table holds them."""
    for table, cols, order in (
        ('session_message', 'type, data', 'seq'),
        ('message', 'null, data', 'time_created, id'),
    ):
        try:
            rows = con.execute(
                f"select {cols} from {table} where session_id = ? order by {order}",
                (session_id,),
            ).fetchall()
        except sqlite3.OperationalError:
            continue
        turns = []
        for kind, raw in rows:
            try:
                d = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if kind is not None:
                if kind != 'assistant':
                    continue
            elif d.get('role') != 'assistant':
                continue
            turns.append(d)
        if turns:
            return turns
    return []


def turn_row(d):
    t = d.get('tokens') or {}
    cache = t.get('cache') or {}
    inp = int(t.get('input') or 0)
    cached = int(cache.get('read') or 0)
    model = d.get('model') or {}
    return {
        'at': ((d.get('time') or {}).get('created') or 0) / 1000,
        'agent': d.get('agent') or '?',
        'model': model.get('id') or d.get('modelID') or '?',
        'variant': model.get('variant') or d.get('variant') or '',
        'input': inp,
        'cached': cached,
        'prompt': inp + cached,
        'output': int(t.get('output') or 0),
        'reasoning': int(t.get('reasoning') or 0),
        'cost': float(d.get('cost') or 0),
    }


def summarize(turns):
    if not turns:
        return None
    first, last = turns[0], turns[-1]
    return {
        'turns': len(turns),
        'cold_start': first['prompt'],
        'max_prompt': max(t['prompt'] for t in turns),
        'output': sum(t['output'] for t in turns),
        'reasoning': sum(t['reasoning'] for t in turns),
        'cost': sum(t['cost'] for t in turns),
        'seconds': round(last['at'] - first['at'], 1) if first['at'] else None,
    }


def session_title(con, session_id):
    for table, col in (('session_v2', 'id'), ('session', 'id')):
        try:
            row = con.execute(f'select title from {table} where {col} = ?', (session_id,)).fetchone()
        except sqlite3.OperationalError:
            continue
        if row:
            return row[0]
    return ''


def recent_sessions(con, limit):
    seen = []
    for table, col in (('session_v2', 'id'), ('session', 'id')):
        try:
            ids = [r[0] for r in con.execute(f'select {col} from {table} order by time_created desc limit 200')]
        except sqlite3.OperationalError:
            continue
        for sid in ids:
            turns = rows_for(con, sid)
            if turns:
                seen.append((sid, session_title(con, sid), summarize([turn_row(d) for d in turns])))
        if seen:
            break
    return seen[:limit]


def print_session(con, session_id):
    turns = [turn_row(d) for d in rows_for(con, session_id)]
    if not turns:
        print(f'{session_id}: no assistant turns found', file=sys.stderr)
        return 1
    title = session_title(con, session_id)
    print(f'{session_id}  {title}')
    print(f"{'#':>3} {'agent':<12} {'model':<26} {'var':<6} {'prompt':>9} {'out':>7} {'think':>7} {'cost':>9}")
    for i, t in enumerate(turns, 1):
        print(
            f"{i:>3} {t['agent']:<12} {t['model'][:26]:<26} {t['variant'][:6]:<6} "
            f"{t['prompt']:>9} {t['output']:>7} {t['reasoning']:>7} {t['cost']:>9.5f}"
        )
    s = summarize(turns)
    print(
        f"\ncold start {s['cold_start']} prompt tokens; max prompt {s['max_prompt']}; "
        f"{s['turns']} turns; out {s['output']}, think {s['reasoning']}, cost {s['cost']:.5f}, "
        f"{s['seconds']}s"
    )
    return 0


def main():
    ap = argparse.ArgumentParser(description='Per-session token and cost readout (read-only).')
    ap.add_argument('--session', help='session id')
    ap.add_argument('--last', type=int, default=0, metavar='N', help='summarise the N most recent sessions')
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--db', default=str(DEFAULT_DB))
    args = ap.parse_args()

    con = connect(args.db)
    if args.session:
        turns = [turn_row(d) for d in rows_for(con, args.session)]
        if args.json:
            print(json.dumps({'session': args.session, 'summary': summarize(turns)}, indent=1))
            return 0 if turns else 1
        return print_session(con, args.session)

    if not args.last:
        ap.error('give --session or --last N')
    data = [
        {'session': sid, 'title': title, **summary}
        for sid, title, summary in recent_sessions(con, args.last)
    ]
    if args.json:
        print(json.dumps(data, indent=1))
        return 0
    print(f"{'session':<34} {'turns':>5} {'cold':>7} {'maxprompt':>9} {'out':>7} {'cost':>9}  title")
    for d in data:
        print(
            f"{d['session']:<34} {d['turns']:>5} {d['cold_start']:>7} {d['max_prompt']:>9} "
            f"{d['output']:>7} {d['cost']:>9.5f}  {d['title'][:40]}"
        )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
