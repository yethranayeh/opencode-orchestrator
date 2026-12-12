#!/usr/bin/env bash
# Checks that OpenCode loads the agents with their modes and the permission rules that link them.
#
#   scripts/check-agents.sh              the agents in this repository, in a throwaway project
#   scripts/check-agents.sh --installed  the agents in your OpenCode config, as your setup resolves them
#
# A rule passes when the last rule for that action and resource has the expected effect, since
# OpenCode applies the last matching rule. Needs opencode (V2) and jq.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
mode=repo
case "${1:-}" in
  "") ;;
  --installed) mode=installed ;;
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "check-agents.sh: unknown option '$1' (try --help)" >&2; exit 2 ;;
esac

command -v opencode >/dev/null || { echo "FAIL  opencode is not on PATH"; exit 1; }
command -v jq >/dev/null || { echo "FAIL  jq is not on PATH"; exit 1; }

version=$(opencode --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
major=${version%%.*}
if [ -z "$version" ] || [ "$major" -lt 2 ]; then
  echo "FAIL  OpenCode $version is not V2: a V1 binary loads these agents but ignores their permissions"
  exit 1
fi
echo "ok    OpenCode $version"

project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
if [ "$mode" = repo ]; then
  mkdir -p "$project/.opencode/agents"
  cp "$repo"/agents/*.md "$project/.opencode/agents/"
  echo '{ "experimental": { "subagent_depth": 2 } }' > "$project/opencode.json"
  agents=$(cd "$project" && opencode debug agents --standalone)
  config=$(cd "$project" && opencode debug config --standalone)
  names=$(cd "$repo/agents" && ls *.md | sed 's/\.md$//' | tr '\n' ' ')
else
  agentdir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/agents"
  # An empty directory, so no project agents or config mix in.
  agents=$(cd "$project" && opencode debug agents)
  config=$(cd "$project" && opencode debug config)
  names=""
  for file in "$repo"/agents/*.md; do
    name=$(basename "$file" .md)
    if [ -f "$agentdir/$name.md" ]; then
      names="$names $name"
    elif [ "$name" = lead ]; then
      echo "skip  lead is not installed (optional)"
    else
      echo "FAIL  $name is not installed in $agentdir"
      failed_missing=1
    fi
  done
fi

failed=${failed_missing:-0}
expect() {
  if jq -e "$2" <<<"$agents" >/dev/null; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    failed=1
  fi
}
has() { case " $names " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
mode_is() { has "$1" && expect "$1 has mode $2" "any(.[]; .id == \"$1\" and .mode == \"$2\")" || true; }
rule() {
  has "$1" || return 0
  expect "$1: $4 $2 on $3" \
    "[.[] | select(.id == \"$1\") | .permissions[] | select(.action == \"$2\" and .resource == \"$3\")] | last | .effect == \"$4\""
}

for name in $names; do
  expect "$name is loaded" "any(.[]; .id == \"$name\")"
done

mode_is lead primary
mode_is orchestrator all
mode_is worker subagent
mode_is legwork subagent

rule lead subagent "*" deny
rule lead subagent orchestrator allow
rule lead subagent explore allow
rule lead edit "*" deny
rule orchestrator subagent "*" deny
rule orchestrator subagent worker allow
rule orchestrator subagent legwork allow
rule orchestrator subagent explore allow
rule orchestrator edit "*" deny
rule worker subagent "*" deny
rule legwork subagent "*" deny
rule legwork edit "*" deny

# The lead starts the orchestrator, which starts its own subagents: two levels.
if has lead; then
  depth=$(jq '[.[] | .info.experimental.subagent_depth? // empty] | last // 1' <<<"$config")
  if [ "$depth" -ge 2 ]; then
    echo "ok    experimental.subagent_depth is $depth"
  else
    echo "FAIL  experimental.subagent_depth is $depth; the lead needs 2 to reach the orchestrator's subagents"
    failed=1
  fi
fi

if [ "$mode" = installed ]; then
  body() { awk 'n >= 2 { print } /^---$/ { n++ }' "$1"; }
  for name in $names; do
    model=$(jq -r ".[] | select(.id == \"$name\") | .model | if . == null then \"inherited\" else \"\\(.providerID)/\\(.id)\" + (if .variant then \"#\\(.variant)\" else \"\" end) end" <<<"$agents")
    if [ "$(body "$agentdir/$name.md")" = "$(body "$repo/agents/$name.md")" ]; then same="prompt matches this repo"; else same="prompt differs from this repo"; fi
    echo "info  $name: model $model; $same"
  done
fi

exit "$failed"
