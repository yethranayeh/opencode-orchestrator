#!/usr/bin/env bash
# Build a fresh fixture for the count probe and print its path.
set -euo pipefail

root=${1:-${TMPDIR:-/tmp}/opencode-evals}
fixture="$root/count"
rm -rf "$fixture"
mkdir -p "$fixture"

cd "$fixture"
printf 'order 1001\n' > order-1001.txt
printf 'order 1002\n' > order-1002.txt
printf 'customer;city\n' > customers.csv
printf 'article;price\n' > prices.csv
printf 'article;stock\n' > stock.csv
printf '# note\n' > notes.md
printf 'probe fixture\n' > README.txt

printf '%s\n' "$fixture"
