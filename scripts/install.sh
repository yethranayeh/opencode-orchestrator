#!/usr/bin/env bash
# Installs the agents into your OpenCode config. Without --yes it only prints what it would do.
#
#   scripts/install.sh [--with-lead] [--dir DIR] [--force] [--yes]
#
#   --with-lead  install lead.md too (the optional agent above the orchestrator)
#   --dir DIR    agents directory (default: ${XDG_CONFIG_HOME:-~/.config}/opencode/agents)
#   --force      replace agent files that differ; the old ones are copied to an
#                agent-backups/<time>/ directory beside DIR first, and a model line you set is kept
#   --yes        do it
#
# It never edits opencode.json and never chooses a model: it tells you what is left to set.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/agents"
with_lead=no force=no yes=no
while [ $# -gt 0 ]; do
  case "$1" in
    --with-lead) with_lead=yes; shift ;;
    --dir) [ -n "${2:-}" ] || { echo "install.sh: --dir needs a value" >&2; exit 2; }; dir=$2; shift 2 ;;
    --force) force=yes; shift ;;
    --yes) yes=yes; shift ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option '$1' (try --help)" >&2; exit 2 ;;
  esac
done

names="orchestrator worker legwork"
[ "$with_lead" = yes ] && names="lead $names"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
backup="$(dirname "$dir")/agent-backups/$stamp"

# The repository's file, with the model line from the installed file carried over when it has one.
merged() {
  local new=$1 old=$2 model=""
  [ -f "$old" ] && model=$(grep -m1 -E '^model:' "$old" || true)
  if [ -n "$model" ]; then
    awk -v m="$model" '{ print } /^# model:/ && !done { print m; done = 1 }' "$new"
  else
    cat "$new"
  fi
}

plan=() blocked=no
for name in $names; do
  src="$repo/agents/$name.md" dst="$dir/$name.md"
  if [ ! -e "$dst" ]; then
    plan+=("add      $dst")
  elif [ "$(merged "$src" "$dst")" = "$(cat "$dst")" ]; then
    plan+=("same     $dst")
  elif [ "$force" = yes ]; then
    plan+=("replace  $dst  (old copy to $backup/, model line kept)")
  else
    plan+=("differs  $dst  (left alone; --force replaces it)")
    blocked=yes
  fi
done

printf '%s\n' "${plan[@]}"
if [ "$yes" != yes ]; then
  echo
  echo "Nothing written. Run again with --yes to do the above."
  exit 0
fi

mkdir -p "$dir"
for name in $names; do
  src="$repo/agents/$name.md" dst="$dir/$name.md"
  if [ ! -e "$dst" ]; then
    cp "$src" "$dst"
  elif [ "$(merged "$src" "$dst")" != "$(cat "$dst")" ] && [ "$force" = yes ]; then
    mkdir -p "$backup"
    cp -p "$dst" "$backup/$name.md"
    tmp=$(mktemp "$dir/.$name.XXXXXX")
    merged "$src" "$dst" > "$tmp"
    mv "$tmp" "$dst"
  fi
done

echo
echo "Left for you to decide:"
echo "- Models. Each agent file has a commented 'model:' line; an agent without one uses your default model."
echo "  Give each seat a variant with the reasoning effort it needs (see README, 'Choose models')."
if [ "$with_lead" = yes ]; then
  echo "- experimental.subagent_depth must be 2 in opencode.json for the lead to reach the orchestrator's subagents."
fi
echo "- Permissions. Unattended runs need edits allowed for the worker, and your tracker's command allowed in bash."
echo
if [ "$dir" = "${XDG_CONFIG_HOME:-$HOME/.config}/opencode/agents" ]; then
  "$repo/scripts/check-agents.sh" --installed || true
else
  echo "Not checked: OpenCode loads agents from its own config directory, not $dir."
fi
[ "$blocked" = no ] || echo "Some files differ from this repository and were left alone; --force replaces them."
