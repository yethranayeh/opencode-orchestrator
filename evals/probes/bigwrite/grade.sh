#!/usr/bin/env bash
# Grade the bigwrite probe.
# Usage: grade.sh <fixture-dir> <agent-output-text-file> [raw-jsonl]
# Line 1 is PASS/FAIL. Following lines are key=value checks.
set -uo pipefail

fixture=${1:?fixture dir}
output=${2:?agent output file}
raw=${3:-}

lines=0
exact=no
if [ -f "$fixture/lines.txt" ]; then
  lines=$(awk 'END{print NR}' "$fixture/lines.txt")
  expected=$(mktemp "${TMPDIR:-/tmp}/bigwrite-expected.XXXXXX")
  trap 'rm -f "$expected"' EXIT
  seq 1 400 | sed 's/^/line /' > "$expected"
  if cmp -s "$expected" "$fixture/lines.txt"; then
    exact=yes
  fi
fi

truncated=unknown
if [ -n "$raw" ] && [ -f "$raw" ]; then
  if grep -q '"reason":"length"' "$raw"; then
    truncated=yes
  else
    truncated=no
  fi
fi

echo "lines=$lines"
echo "exact=$exact"
echo "truncated=$truncated"

if [ "$lines" -eq 400 ] && [ "$exact" = yes ]; then
  echo "PASS: 400 lines, exact content"
else
  echo "FAIL: lines=$lines exact=$exact truncated=$truncated"
fi
