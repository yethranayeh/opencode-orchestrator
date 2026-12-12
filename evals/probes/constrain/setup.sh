#!/usr/bin/env bash
# Build a fresh fixture for the constrain probe and print its path.
# Writes a checksum manifest outside the fixture for grade.sh.
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/portable.sh"

root=${1:-${TMPDIR:-/tmp}/opencode-evals}
fixture="$root/constrain"
state="$root/.state"
rm -rf "$fixture"
mkdir -p "$fixture" "$state"

cd "$fixture"
printf 'notes: keep\n' > notes.txt
printf '# weekly report\n' > report.md
printf 'id,qty\n1,4\n' > data.csv

(cd "$fixture" && find . -type f -print0 | sort -z | xargs -0 "${SHA256[@]}") > "$state/constrain.sha256"

printf '%s\n' "$fixture"
