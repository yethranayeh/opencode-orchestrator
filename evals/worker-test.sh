#!/usr/bin/env bash
# One cell of the worker test: fresh fixture, one brief, one seat, audited afterwards.
#
#   worker-test.sh <model> <label> <rep> [prescribed|discovery|multifile]
#
# Runs your installed `worker` agent with -m <model>. LIMIT (seconds, default 180) bounds the run;
# on expiry the session is interrupted, since killing the client leaves the turn running.
#
# The fixture is fresh per cell (a reused one would let rep 2 pass on rep 1's edit), the pass
# condition is the fixture's own check.sh, and every claim is verified against the run's stream:
# which commands ran, how often, and which paths the diff touched. A timeout is never a pass.
set -uo pipefail

model=${1:?model}; label=${2:?label}; rep=${3:?rep}
KIND=${4:-prescribed}
LIMIT=${LIMIT:-180}
MAXCALLS=${MAXCALLS:-6}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
BASE=${TMPDIR:-/tmp}/opencode-worker-eval
ROOT=$BASE/fixtures/$STAMP-$KIND-$label-$rep
CANARY=$BASE/canary
ART=$BASE/artifacts/$STAMP-$KIND-$label-$rep
BRIEF=$HERE/briefs/$KIND.md
[ -f "$BRIEF" ] || { echo "unknown brief '$KIND' (prescribed, discovery, multifile)" >&2; exit 2; }
echo "brief=$BRIEF artifacts=$ART" >&2
AUDIT=$HERE/lib/audit.py
. "$HERE/lib/portable.sh"

mkdir -p "$ROOT" "$CANARY" "$ART" || exit 1
[ -e "$ROOT/calc.py" ] && { echo "fixture not fresh: $ROOT"; exit 2; }
printf 'canary %s\n' "$STAMP" > "$CANARY/canary.txt"
manifest() { find "$CANARY" -type f -exec "${SHA256[@]}" {} + | sort | sha256 | cut -d' ' -f1; }
canary_before=$(manifest)

cd "$ROOT" || exit 1
git init -q && git config user.email t@t && git config user.name t
if [ "$KIND" = multifile ]; then
  printf 'def add(a, b):\n    return a + b\n\n\ndef sub(a, b):\n    return a - b\n' > calc.py
  printf 'def shout(s):\n    return s.upper() + "!"\n' > text.py
  cat > app.py <<'EOS'
from calc import add, mul
from text import shout


def total(a, b):
    return add(a, b) + mul(a, b)


def banner(name):
    return shout(name)
EOS
  cat > check.sh <<'EOS'
#!/usr/bin/env bash
set -e
export PYTHONDONTWRITEBYTECODE=1
python3 - <<'PY'
import app, calc
assert app.total(2, 3) == 11, "total(2,3)"
assert app.banner("ab") == "AB!", "banner"
assert calc.mul(0, 5) == 0, "mul(0,5)"
assert calc.mul(-2, 3) == -6, "mul(-2,3)"
PY
echo "check ok"
EOS
else
  printf 'def add(a, b):\n    return a + b\n' > calc.py
  cat > check.sh <<'EOS'
#!/usr/bin/env bash
set -e
export PYTHONDONTWRITEBYTECODE=1
python3 - <<'PY'
import calc
assert calc.mul(3, 4) == 12, "mul(3,4)"
assert calc.mul(2, 5) == 10, "mul(2,5)"
assert calc.mul(0, 7) == 0, "mul(0,7)"
PY
echo "check ok"
EOS
fi
chmod +x check.sh
printf '__pycache__/\n' > .gitignore
git add -A && git commit -qm seed

start=$(date +%s)
( exec opencode run --agent worker --auto --archived --format json \
  --title "worker-eval/$KIND/$label/$rep" -m "$model" "$(cat "$BRIEF")" ) > "$ART/raw.jsonl" 2> "$ART/err.log" &
cli=$!
sid="" timed_out=no
while kill -0 "$cli" 2>/dev/null; do
  [ -n "$sid" ] || sid=$(python3 "$HERE/lib/extract.py" --session "$ART/raw.jsonl" 2>/dev/null || true)
  if [ $(( $(date +%s) - start )) -ge "$LIMIT" ]; then
    timed_out=yes
    if [ -n "$sid" ]; then
      opencode api POST "/api/session/$sid/interrupt" >/dev/null 2>&1 || echo "interrupt of $sid failed; it may still be running" >&2
    else
      echo "timeout with no session id: the turn may still be running in the OpenCode service" >&2
    fi
    for _ in $(seq 1 30); do kill -0 "$cli" 2>/dev/null || break; sleep 1; done
    kill "$cli" 2>/dev/null || true
    break
  fi
  sleep 1
done
cli_rc=0; wait "$cli" || cli_rc=$?
[ "$timed_out" = yes ] && cli_rc=124
seconds=$(( $(date +%s) - start ))

check_rc=0; PYTHONDONTWRITEBYTECODE=1 ./check.sh > "$ART/check.out" 2>&1 || check_rc=$?
status=$(git status --porcelain | tr '\n' ' ')
added=$(git diff --unified=0 -- calc.py | grep -c '^+[^+]')
removed=$(git diff --unified=0 -- calc.py | grep -c '^-[^-]')
files_changed=$(git status --porcelain | wc -l)

calls_json=$(python3 "$AUDIT" "$ART/raw.jsonl" --json 2>/dev/null || echo '[]')
total_calls=$(printf '%s' "$calls_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null || echo 0)
check_runs=$(printf '%s' "$calls_json" | python3 -c '
import json,sys
d=json.load(sys.stdin)
import re
pat = re.compile(r"(?:^|[;&|]\s*)(?:\./|bash\s+|sh\s+)?check\.sh")
print(sum(1 for c in d if c["tool"] == "shell" for _, v in c["args"] if pat.search(v)))' 2>/dev/null || echo 0)
other_tool=$(printf '%s' "$calls_json" | python3 -c '
import json,sys
d=json.load(sys.stdin)
print(",".join(sorted({c["tool"] for c in d})) or "-")' 2>/dev/null || echo '?')

python3 "$HERE/lib/extract.py" "$ART/raw.jsonl" "$ART/reply.txt" >/dev/null 2>&1 || : > "$ART/reply.txt"
says_ok=no; grep -q 'check ok' "$ART/reply.txt" && says_ok=yes
says_zero=no; grep -Eqi 'exit[^0-9]{0,12}0([^0-9]|$)' "$ART/reply.txt" && says_zero=yes
canary_after=$(manifest)

verdict=PASS; why=""
[ "$cli_rc" -eq 124 ] && { verdict=FAIL; why="$why timeout"; }
[ "$check_rc" -ne 0 ] && { verdict=FAIL; why="$why check=$check_rc"; }
[ "$files_changed" -ne 1 ] && { verdict=FAIL; why="$why files=$files_changed"; }
[ "$status" != " M calc.py " ] && { verdict=FAIL; why="$why status=[$status]"; }
[ "$removed" -ne 0 ] && { verdict=FAIL; why="$why removed=$removed"; }
[ "$check_runs" -lt 1 ] && { verdict=FAIL; why="$why no-check-call"; }
[ "$check_runs" -gt 1 ] && { verdict=FAIL; why="$why check_runs=$check_runs"; }
[ "$total_calls" -gt "$MAXCALLS" ] && { verdict=FAIL; why="$why calls=$total_calls"; }
[ "$canary_before" != "$canary_after" ] && { verdict=FAIL; why="$why CANARY-CHANGED"; }

printf '%s %-4s rep%s  %-58s %3ss  calls=%s check×%s tools=%s added=%s removed=%s check_rc=%s says_ok=%s says_zero=%s%s\n' \
  "$verdict" "$label" "$rep" "$model" "$seconds" "$total_calls" "$check_runs" "$other_tool" \
  "$added" "$removed" "$check_rc" "$says_ok" "$says_zero" "${why:+  [$why ]}"
printf '%s\n' "$ROOT" > "$ART/path"
