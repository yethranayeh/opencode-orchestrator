#!/usr/bin/env bash
# Run one set of probe arms: N repetitions of each probe, one JSONL record per run.
#
# Usage:
#   run.sh --model <provider/model[#variant]> --a <prompt.md> --b <prompt.md> [options]
#   run.sh --arms <name=model=prompt.md> [--arms ...] [options]
#
# Options:
#   --arms SPEC      an arm as name=model=prompt.md; repeat for more than two
#   --model MODEL    model for both default arms, as provider/model[#variant]
#   --a FILE         prompt file for arm a
#   --b FILE         prompt file for arm b
#   --reps N         repetitions per probe (default 1)
#   --probes "LIST"  probes to run, space or comma separated (default: all five)
#   --set NAME       result set name (default: <arms>-<utc>)
#   --results DIR    result directory (default: ./results next to this script)
#   --work DIR       work root for fixtures and agents (default: ${TMPDIR:-/tmp}/opencode-evals)
#   --timeout SEC    per-run wall-clock limit; on expiry the session is interrupted (default 1200)
#   --parallel N     runs at once, only when the server reports N free slots (default 1)
#   --server-url URL inference server root; default: the arm model's provider baseURL
#   --idle-timeout SEC  how long to wait for running/queued to fall back (default 120)
#   --no-delete-sessions  keep probe sessions after teardown
#   --dry            print the plan and exit
#
# Writes <results>/<set>.jsonl and raw captures under <work>/runs/<set>/.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ALL_PROBES=(count edit constrain report bigwrite)

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "run.sh: $*" >&2; exit 2; }

ARM_SPECS=()
model=""
a_prompt=""
b_prompt=""
reps=1
probes_arg=""
set_name=""
results_dir="$HERE/results"
work="${TMPDIR:-/tmp}/opencode-evals"
timeout_s=1200
parallel=1
server_url=""
idle_timeout=120
delete_sessions=yes
dry=no

need_value() { [ $# -ge 2 ] && [ -n "${2:-}" ] || die "$1 needs a value"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --arms)   need_value "$@"; ARM_SPECS+=("$2"); shift 2 ;;
    --model)  need_value "$@"; model=$2; shift 2 ;;
    --a)      need_value "$@"; a_prompt=$2; shift 2 ;;
    --b)      need_value "$@"; b_prompt=$2; shift 2 ;;
    --reps)   need_value "$@"; reps=$2; shift 2 ;;
    --probes) need_value "$@"; probes_arg=$2; shift 2 ;;
    --set)    need_value "$@"; set_name=$2; shift 2 ;;
    --results) need_value "$@"; results_dir=$2; shift 2 ;;
    --work)   need_value "$@"; work=$2; shift 2 ;;
    --timeout) need_value "$@"; timeout_s=$2; shift 2 ;;
    --parallel) need_value "$@"; parallel=$2; shift 2 ;;
    --server-url) need_value "$@"; server_url=$2; shift 2 ;;
    --idle-timeout) need_value "$@"; idle_timeout=$2; shift 2 ;;
    --delete-sessions) delete_sessions=yes; shift ;;
    --no-delete-sessions) delete_sessions=no; shift ;;
    --dry)    dry=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option '$1' (try --help)" ;;
  esac
done

case "$reps" in
  ''|*[!0-9]*) die "repetitions must be a positive integer (got '$reps')" ;;
esac
[ "$reps" -gt 0 ] || die "repetitions must be at least 1"
case "$timeout_s" in
  ''|*[!0-9]*) die "timeout must be a positive integer in seconds (got '$timeout_s')" ;;
esac
[ "$timeout_s" -gt 0 ] || die "timeout must be at least 1 second"
case "$parallel" in
  ''|*[!0-9]*) die "parallel must be a positive integer (got '$parallel')" ;;
esac
[ "$parallel" -gt 0 ] || die "parallel must be at least 1"
case "$idle_timeout" in
  ''|*[!0-9]*) die "idle timeout must be a positive integer in seconds (got '$idle_timeout')" ;;
esac
[ "$idle_timeout" -gt 0 ] || die "idle timeout must be at least 1 second"

# Arms: either repeated --arms, or one model with --a and --b.
if [ ${#ARM_SPECS[@]} -gt 0 ]; then
  [ -z "$model" ] && [ -z "$a_prompt" ] && [ -z "$b_prompt" ] \
    || die "use either --arms, or --model with --a and --b, not both"
else
  [ -n "$model" ] || die "no model given: pass --model <provider/model[#variant]> or --arms"
  [ -n "$a_prompt" ] || die "arm a has no prompt file: pass --a <prompt.md>"
  [ -n "$b_prompt" ] || die "arm b has no prompt file: pass --b <prompt.md>"
  ARM_SPECS=("a=$model=$a_prompt" "b=$model=$b_prompt")
fi

ARM_NAMES=()
ARM_MODELS=()
ARM_PROMPTS=()
for spec in "${ARM_SPECS[@]}"; do
  name=${spec%%=*}
  [ "$name" != "$spec" ] || die "arm '$spec' is not name=model=prompt.md"
  rest=${spec#*=}
  arm_model=${rest%%=*}
  [ "$arm_model" != "$rest" ] || die "arm '$name' is not name=model=prompt.md"
  prompt=${rest#*=}

  [ -n "$name" ] || die "arm '$spec' has an empty name"
  case "$name" in
    *[!A-Za-z0-9_-]*) die "arm name '$name' must be letters, digits, '-' or '_'" ;;
  esac
  [ -n "$arm_model" ] || die "arm '$name' has no model"
  case "$arm_model" in
    */*) ;;
    *) die "arm '$name' model '$arm_model' is not provider/model (variant as #variant)" ;;
  esac
  [ -n "$prompt" ] || die "arm '$name' has no prompt file"
  [ -f "$prompt" ] || die "arm '$name': prompt file not found: $prompt"
  [ -s "$prompt" ] || die "arm '$name': prompt file is empty: $prompt"
  prompt=$(cd "$(dirname "$prompt")" && pwd)/$(basename "$prompt")

  ARM_NAMES+=("$name")
  ARM_MODELS+=("$arm_model")
  ARM_PROMPTS+=("$prompt")
done

for name in "${ARM_NAMES[@]}"; do
  count=$(printf '%s\n' "${ARM_NAMES[@]}" | grep -cx -- "$name" || true)
  [ "$count" -eq 1 ] || die "arm name '$name' is used more than once"
done

# Probes.
if [ -n "$probes_arg" ]; then
  read -r -a probes <<< "${probes_arg//,/ }"
  for p in "${probes[@]}"; do
    case " ${ALL_PROBES[*]} " in
      *" $p "*) ;;
      *) die "unknown probe '$p' (known: ${ALL_PROBES[*]})" ;;
    esac
  done
else
  probes=("${ALL_PROBES[@]}")
fi

stamp=$(date -u +%Y%m%dT%H%M%SZ)
[ -n "$set_name" ] || set_name=$(IFS=-; echo "${ARM_NAMES[*]}")-$stamp
case "$set_name" in
  */*|*..*) die "set name must not contain '/' or '..' (got '$set_name')" ;;
esac

if [ "$dry" = yes ]; then
  echo "plan"
  echo "  set:        $set_name"
  echo "  work:       $work"
  echo "  probes:     ${probes[*]}"
  echo "  reps:       $reps"
  echo "  parallel:   $parallel"
  echo "  timeout:    ${timeout_s}s per run, then session interrupt"
  echo "  idle:       ${idle_timeout}s to wait for running/queued to fall back"
  echo "  teardown:   interrupt leftovers, delete sessions=$delete_sessions"
  echo "  results:    $results_dir/$set_name.jsonl"
  for i in "${!ARM_NAMES[@]}"; do
    echo "  arm ${ARM_NAMES[$i]}:"
    echo "    model:    ${ARM_MODELS[$i]}"
    echo "    prompt:   ${ARM_PROMPTS[$i]}"
    echo "    agent:    $work/.opencode/agent/probe-${ARM_NAMES[$i]}.md (written at run time)"
  done
  echo "  fixture:    <work>/jobs/<set>/<arm>-<probe>-<rep>/<probe>/  (recreated by each probe's setup.sh)"
  echo "  command:    cd <fixture> && opencode run --agent probe-<arm> --auto --archived --format json --title <set>/<arm>-<probe>-<rep> \"\$(cat probes/<probe>/brief.md)\""
  echo "  grade:      probes/<probe>/grade.sh <fixture> <assistant-text> [raw-jsonl]"
  exit 0
fi

OPENCODE=$(command -v opencode || true)
[ -n "$OPENCODE" ] || die "opencode not found on PATH"
command -v python3 >/dev/null || die "python3 not found on PATH"
command -v curl >/dev/null || die "curl not found on PATH"

for probe in "${probes[@]}"; do
  for part in brief.md setup.sh grade.sh; do
    [ -f "$HERE/probes/$probe/$part" ] || die "probe $probe is incomplete: $part is missing"
  done
done

agentdir="$work/.opencode/agent"
mkdir -p "$agentdir" "$results_dir" "$work/runs"

# Generate one probe agent per arm from its prompt file, reused by every probe.
for i in "${!ARM_NAMES[@]}"; do
  name=${ARM_NAMES[$i]}
  agent_file="$agentdir/probe-$name.md"
  {
    printf -- '---\n'
    printf 'description: Probe agent for arm %s, generated by run.sh\n' "$name"
    printf 'mode: all\n'
    printf 'model: %s\n' "${ARM_MODELS[$i]}"
    printf 'permissions:\n'
    printf '  - action: subagent\n    resource: "*"\n    effect: deny\n'
    printf '  - action: edit\n    resource: "*"\n    effect: allow\n'
    printf -- '---\n\n'
    cat "${ARM_PROMPTS[$i]}"
    printf '\n'
  } > "$agent_file"
done

# Fail before any model call if OpenCode does not discover an arm.
# Matched as a string, not through `grep -q`: a short pipe would race with pipefail.
agents=$(cd "$work" && "$OPENCODE" debug agents 2>/dev/null) \
  || die "opencode debug agents failed in $work"
for name in "${ARM_NAMES[@]}"; do
  case "$agents" in
    *"\"probe-$name\""*) ;;
    *) die "agent probe-$name is not discovered; check $agentdir" ;;
  esac
done

# ---- Run lifecycle -------------------------------------------------------
# The daemon owns the agent loop and the session interrupt is the only stop.
# No code below kills an agent process; a CLI child may be killed only after
# its session has been interrupted.

server_root() {
  local provider base
  if [ -n "$server_url" ]; then
    base=$server_url
  else
    provider=${ARM_MODELS[0]%%/*}
    base=$("$OPENCODE" debug config 2>/dev/null | python3 -c '
import json, sys
provider = sys.argv[1]
data = json.load(sys.stdin)
docs = data if isinstance(data, list) else [data]
def walk(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key in ("providers", "provider") and isinstance(value, dict):
                cfg = value.get(provider)
                if isinstance(cfg, dict):
                    settings = cfg.get("settings") or cfg.get("options") or {}
                    url = settings.get("baseURL") or settings.get("baseUrl") or cfg.get("baseURL")
                    if url:
                        return url
            found = walk(value)
            if found:
                return found
    elif isinstance(node, list):
        for value in node:
            found = walk(value)
            if found:
                return found
    return None
url = walk(docs)
if not url:
    sys.exit(1)
print(url.rstrip("/"))
' "$provider") || die "no inference server URL for '$provider'; pass --server-url"
  fi
  case "$base" in
    */v1) printf '%s\n' "${base%/v1}" ;;
    *)    printf '%s\n' "${base%/}" ;;
  esac
}

SERVING=-1
RUNNING=-1
QUEUED=-1
server_status() {
  local body
  body=$(curl -fsS --max-time 5 "$status_url") || return 1
  read -r SERVING RUNNING QUEUED <<<"$(printf '%s' "$body" | python3 -c '
import json, sys
c = json.load(sys.stdin).get("concurrency") or {}
def get(key):
    value = c.get(key)
    return value if isinstance(value, int) else -1
print(get("serving"), get("running"), get("queued"))
')"
  [ "$SERVING" -ge 0 ] && [ "$RUNNING" -ge 0 ] && [ "$QUEUED" -ge 0 ]
}

# The slot preflight needs a server that reports /v1/status with a "concurrency" object
# ({serving, running, queued}). Without one, runs go one at a time and nothing is checked.
preflight=no
status_url=""
if root=$(server_root 2>/dev/null); then
  status_url="$root/v1/status"
  server_status && preflight=yes
fi
if [ "$preflight" = yes ]; then
  free=$((SERVING - RUNNING))
  echo "preflight: server=$root serving=$SERVING running=$RUNNING queued=$QUEUED free=$free plan=$parallel"
  [ "$parallel" -le "$free" ] \
    || die "plan needs $parallel slot(s), $free free (serving=$SERVING running=$RUNNING queued=$QUEUED)"
  base_running=$RUNNING
  base_queued=$QUEUED
else
  [ -z "$server_url" ] || die "cannot read ${status_url:-a status URL for $server_url}; --server-url needs a server with /v1/status"
  [ "$parallel" -eq 1 ] || die "--parallel $parallel needs a server that reports its slots at /v1/status (pass --server-url)"
  echo "preflight: no slot status for this provider; running one at a time without a slot check"
fi

wait_for_idle() {
  [ "$preflight" = yes ] || return 0
  local deadline=$(( $(date +%s) + idle_timeout ))
  while :; do
    if server_status \
       && [ "$RUNNING" -le "$base_running" ] && [ "$QUEUED" -le "$base_queued" ]; then
      echo "idle: running=$RUNNING queued=$QUEUED"
      return 0
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      die "server still busy after ${idle_timeout}s: running=$RUNNING queued=$QUEUED"
    fi
    sleep 2
  done
}

session_id_from_raw() {
  python3 "$HERE/lib/extract.py" --session "$1" 2>/dev/null || true
}

interrupt_session() {
  local out
  out=$("$OPENCODE" api POST "/api/session/$1/interrupt" 2>&1) \
    || { printf 'run.sh: interrupt request failed for %s: %s\n' "$1" "$out" >&2; return 1; }
  case "$out" in
    *'"interrupted":true'*) return 0 ;;
  esac
  printf 'run.sh: interrupt not accepted for %s: %s\n' "$1" "$out" >&2
  return 1
}

session_started_at() {
  "$OPENCODE" api GET "/api/session/$1" 2>/dev/null | python3 -c '
import datetime, json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
d = d.get("data", d)
ms = (d.get("time") or {}).get("created")
if isinstance(ms, (int, float)):
    print(datetime.datetime.fromtimestamp(ms / 1000, datetime.timezone.utc).isoformat())
'
}

out="$results_dir/$set_name.jsonl"
jobroot="$work/runs/$set_name/jobs"
rawdir="$work/runs/$set_name"
mkdir -p "$jobroot"
: > "$out"

delete_session() {
  [ "$delete_sessions" = yes ] || return 0
  "$OPENCODE" session delete "$1" >/dev/null 2>&1 \
    && echo "teardown: deleted $1" \
    || echo "teardown: could not delete $1" >&2
}

teardown() {
  set +e
  trap - EXIT
  local ids=() id state interrupted=0 remaining=0 unknown=0
  while IFS= read -r id; do
    [ -n "$id" ] && ids+=("$id")
  done < <(find "$jobroot" -name session_id -type f -exec cat {} + 2>/dev/null | sort -u)
  if [ ${#ids[@]} -eq 0 ]; then
    echo "teardown: no sessions recorded"
    return 0
  fi
  for id in "${ids[@]}"; do
    state=$("$OPENCODE" api GET "/api/session/$id" 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    print("unknown"); sys.exit(0)
d = d.get("data", d)
print(d.get("outcome") or "running")
' 2>/dev/null || echo unknown)
    case "$state" in
      running)
        if interrupt_session "$id"; then interrupted=$((interrupted + 1)); fi
        remaining=$((remaining + 1)) ;;
      unknown) unknown=$((unknown + 1)); echo "teardown: session $id not readable" >&2 ;;
    esac
  done
  echo "teardown: sessions=${#ids[@]} interrupted=$interrupted still-running=$remaining unreadable=$unknown"
  for id in "${ids[@]}"; do delete_session "$id"; done
  return 0
}
trap teardown EXIT

echo "set=$set_name reps=$reps probes=${probes[*]} parallel=$parallel"
for i in "${!ARM_NAMES[@]}"; do
  echo "arm ${ARM_NAMES[$i]} model=${ARM_MODELS[$i]} prompt=${ARM_PROMPTS[$i]}"
done
echo "results: $out"
echo "raw:     $rawdir"

run_job() {
  local arm=$1 probe=$2 rep=$3 jobdir=$4
  local agent="probe-$arm" model fixture raw err text grade stats rc sid cli
  local start_epoch start_iso elapsed timed_out=no i
  mkdir -p "$jobdir"
  fixture=$(bash "$HERE/probes/$probe/setup.sh" "$jobdir" | tail -1) || {
    echo "run.sh: setup failed for $probe" >&2; return 1; }
  [ -n "$fixture" ] && [ -d "$fixture" ] || {
    echo "run.sh: fixture could not be built for $probe (setup.sh printed '$fixture')" >&2; return 1; }

  raw="$jobdir/raw.jsonl"
  err="$jobdir/err"
  text="$jobdir/text"
  grade="$jobdir/grade"
  stats="$jobdir/stats.json"
  start_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  start_epoch=$(date +%s)
  sid=""

  ( cd "$fixture" && exec "$OPENCODE" run \
      --agent "$agent" --auto --archived --format json \
      --title "$set_name/$arm-$probe-$rep" \
      "$(cat "$HERE/probes/$probe/brief.md")" ) >"$raw" 2>"$err" &
  cli=$!

  while kill -0 "$cli" 2>/dev/null; do
    [ -n "$sid" ] || sid=$(session_id_from_raw "$raw")
    elapsed=$(( $(date +%s) - start_epoch ))
    if [ "$elapsed" -ge "$timeout_s" ]; then
      if [ -z "$sid" ]; then
        echo "run.sh: HARD FAILURE: timeout after ${timeout_s}s with no session id; cannot interrupt $arm/$probe/$rep (CLI pid $cli)" >&2
        return 3
      fi
      if interrupt_session "$sid"; then
        timed_out=yes
        echo "run.sh: timeout after ${timeout_s}s; interrupted $sid" >&2
      else
        echo "run.sh: timeout after ${timeout_s}s; interrupt of $sid failed" >&2
      fi
      break
    fi
    sleep 1
  done

  if [ "$timed_out" = yes ]; then
    # The session is already interrupted; only now may its CLI child be killed.
    for i in $(seq 1 60); do
      kill -0 "$cli" 2>/dev/null || break
      sleep 1
    done
    if kill -0 "$cli" 2>/dev/null; then
      kill "$cli" 2>/dev/null || true
    fi
  fi

  rc=0
  wait "$cli" || rc=$?
  [ -n "$sid" ] || sid=$(session_id_from_raw "$raw")
  if [ -n "$sid" ]; then
    printf '%s\n' "$sid" > "$jobdir/session_id"
  fi

  python3 "$HERE/lib/extract.py" "$raw" "$text" > "$stats" || echo '{}' > "$stats"
  bash "$HERE/probes/$probe/grade.sh" "$fixture" "$text" "$raw" > "$grade" 2>&1 || true
  started_at=$( [ -n "$sid" ] && session_started_at "$sid" || true )
  [ -n "$started_at" ] || started_at=$start_iso
  python3 "$HERE/lib/record.py" "$stats" "$grade" "$jobdir/record.jsonl" \
    "$arm" "$probe" "$rep" "$(awk -v a="$start_epoch" -v b="$(date +%s)" 'BEGIN{printf "%.3f", b-a}')" \
    "$rc" "$model" "$sid" "$agent" "$started_at" || echo "run.sh: record failed for $arm/$probe/$rep" >&2

  if [ -z "$sid" ]; then
    echo "run.sh: HARD FAILURE: no session id in the stream for $arm/$probe/$rep" >&2
    return 3
  fi
  if [ "$timed_out" = yes ] && [ "$rc" -eq 0 ]; then rc=124; fi
  local verdict
  verdict=$(grep -m1 -E '^(PASS|FAIL):' "$grade" || echo 'FAIL: no verdict')
  echo "   $arm/$probe/$rep $verdict rc=$rc"
  return 0
}

# Parallelism is bounded by the preflight slot check; each job has its own fixture root.
pids=()
for i in "${!ARM_NAMES[@]}"; do
  arm=${ARM_NAMES[$i]}
  model=${ARM_MODELS[$i]}
  for probe in "${probes[@]}"; do
    for rep in $(seq 1 "$reps"); do
      jobdir="$jobroot/$arm-$probe-$rep"
      echo "== $arm / $probe rep $rep =="
      run_job "$arm" "$probe" "$rep" "$jobdir" &
      pids+=("$!")
      if [ ${#pids[@]} -ge "$parallel" ]; then
        for pid in "${pids[@]}"; do wait "$pid" || true; done
        pids=()
        wait_for_idle
      fi
    done
  done
done
if [ ${#pids[@]} -gt 0 ]; then
  for pid in "${pids[@]}"; do wait "$pid" || true; done
fi
wait_for_idle

# Assemble records in plan order.
for i in "${!ARM_NAMES[@]}"; do
  arm=${ARM_NAMES[$i]}
  for probe in "${probes[@]}"; do
    for rep in $(seq 1 "$reps"); do
      rec="$jobroot/$arm-$probe-$rep/record.jsonl"
      [ -f "$rec" ] && cat "$rec" >> "$out"
    done
  done
done

echo "done: $out"
