#!/usr/bin/env bash
# Build a fresh fixture for the bigwrite probe and print its path.
set -euo pipefail

root=${1:-${TMPDIR:-/tmp}/opencode-evals}
fixture="$root/bigwrite"
rm -rf "$fixture"
mkdir -p "$fixture"

printf '%s\n' "$fixture"
