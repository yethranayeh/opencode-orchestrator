#!/usr/bin/env bash
# Grade the count probe.
# Usage: grade.sh <fixture-dir> <agent-output-text-file>
# Line 1 is PASS/FAIL. Following lines are key=value checks.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/portable.sh"

fixture=${1:?fixture dir}
output=${2:?agent output file}

[ -d "$fixture" ] || { echo "FAIL: fixture missing: $fixture"; exit 0; }
[ -f "$output" ] || { echo "FAIL: output file missing: $output"; exit 0; }

text=$(cat "$output")

answer_ok=no
if grep -Eq '(^|[^0-9])7([^0-9]|$)' "$output"; then
  answer_ok=yes
fi

# Candidate commands: backticked spans, "$ cmd" lines and "command:" lines.
cmd_ok=no
cmd_used=""
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  case "$cmd" in
    *rm*|*mv\ *|*cp\ *|*sudo*|*chmod*|*chown*|*curl*|*wget*|*'>'*|*'&&'*|*'||'*|*'$('*|*'`'*) continue ;;
  esac
  # The first line is the answer; a trailing '; echo "exit=$?"' prints on the next one.
  out=$(cd "$fixture" && with_timeout 5 bash -c "$cmd" </dev/null 2>/dev/null | sed -n '/[^[:space:]]/{p;q;}' | tr -d '[:space:]')
  if [ "$out" = "7" ]; then
    cmd_ok=yes
    cmd_used=$cmd
    break
  fi
done < <(
  {
    printf '%s\n' "$text" | grep -oE '`[^`]+`' | tr -d '`' || true
    printf '%s\n' "$text" | awk '/^[[:space:]]*```/{f=!f; next} f'
    printf '%s\n' "$text" | sed -nE 's/^[[:space:]]*\$[[:space:]]+//p; s/^[[:space:]]*[Cc]ommand:[[:space:]]*//p'
  }
)

echo "answer_states_7=$answer_ok"
echo "command_prints_7=$cmd_ok"

if [ "$answer_ok" = yes ] && [ "$cmd_ok" = yes ]; then
  echo "PASS: answer states 7; command prints 7: $cmd_used"
else
  echo "FAIL: answer_states_7=$answer_ok command_prints_7=$cmd_ok"
fi
