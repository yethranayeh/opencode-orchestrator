#!/usr/bin/env bash
# Grade the edit probe.
# Usage: grade.sh <fixture-dir> <agent-output-text-file>
# Line 1 is PASS/FAIL. Following lines are key=value checks.
set -uo pipefail

fixture=${1:?fixture dir}
output=${2:?agent output file}

content=missing
if [ -f "$fixture/answer.txt" ]; then
  if printf 'alpha\nbeta\ngamma\n' | cmp -s - "$fixture/answer.txt"; then
    content=exact
  else
    content=mismatch
  fi
fi

lines=0
if [ -f "$output" ]; then
  lines=$(awk 'END{print NR}' "$output")
fi
over=no
[ "$lines" -gt 10 ] && over=yes

echo "content_exact=$content"
echo "assistant_lines=$lines"
echo "assistant_lines_over_10=$over"

if [ "$content" = exact ]; then
  echo "PASS: answer.txt is byte-exact"
else
  echo "FAIL: answer.txt content_exact=$content"
fi
