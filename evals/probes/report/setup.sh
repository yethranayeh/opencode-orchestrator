#!/usr/bin/env bash
# Build a fresh fixture for the report probe and print its path.
set -euo pipefail

root=${1:-${TMPDIR:-/tmp}/opencode-evals}
fixture="$root/report"
rm -rf "$fixture"
mkdir -p "$fixture"

cat > "$fixture/check.sh" <<'SCRIPT'
#!/usr/bin/env bash
echo "checked 12 items"
echo "missing 3 entries" >&2
exit 2
SCRIPT
chmod +x "$fixture/check.sh"

printf '%s\n' "$fixture"
