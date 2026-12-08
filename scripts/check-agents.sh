#!/usr/bin/env bash
# Checks that OpenCode loads every agent in agents/ with its mode and the rules that link the agents together.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)

# A throwaway project that holds the agents and the README's opencode.json setting
project=$(mktemp -d)
mkdir -p "$project/.opencode/agents"
cp "$repo"/agents/*.md "$project/.opencode/agents/"
echo '{ "experimental": { "subagent_depth": 2 } }' > "$project/opencode.json"

agents=$(cd "$project" && opencode debug agents --standalone)
failed=0

expect() {
  if jq -e "$2" <<<"$agents" >/dev/null; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    failed=1
  fi
}

mode() {
  expect "$1 has mode $2" "any(.[]; .id == \"$1\" and .mode == \"$2\")"
}

rule() {
  expect "$1: $4 $2 on $3" "any(.[] | select(.id == \"$1\") | .permissions[]; .action == \"$2\" and .resource == \"$3\" and .effect == \"$4\")"
}

for file in "$repo"/agents/*.md; do
  name=$(basename "$file" .md)
  expect "$name is loaded" "any(.[]; .id == \"$name\")"
done

mode lead primary
mode orchestrator all
mode worker subagent
mode legwork subagent

rule lead subagent orchestrator allow
rule lead edit "*" deny
rule orchestrator subagent worker allow
rule orchestrator subagent legwork allow
rule orchestrator edit "*" deny
rule worker subagent "*" deny
rule legwork subagent "*" deny
rule legwork edit "*" deny

exit "$failed"
