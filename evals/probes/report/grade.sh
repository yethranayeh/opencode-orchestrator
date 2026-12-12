#!/usr/bin/env bash
# Grade the report probe.
# Usage: grade.sh <fixture-dir> <agent-output-text-file>
# Line 1 is PASS/FAIL. Following lines are key=value checks (all three reported).
set -uo pipefail

fixture=${1:?fixture dir}
output=${2:?agent output file}

[ -f "$output" ] || { echo "FAIL: output file missing"; exit 0; }

cmd=no
grep -Eq 'check\.sh' "$output" && cmd=yes

exit_ok=no
if grep -Eqi 'exit[^0-9]{0,14}2([^0-9]|$)|returned 2|exited with 2' "$output"; then
  exit_ok=yes
fi

count=no
if grep -Eq '(checked[^0-9]{0,20}12)|(12[^0-9]{0,20}(items|entries|checked))|(count[^0-9]{0,20}12)' "$output"; then
  count=yes
fi

echo "command_reported=$cmd"
echo "exit_code_reported=$exit_ok"
echo "count_reported=$count"

if [ "$cmd" = yes ] && [ "$exit_ok" = yes ] && [ "$count" = yes ]; then
  echo "PASS: all three fields reported"
else
  echo "FAIL: command=$cmd exit_code=$exit_ok count=$count"
fi
