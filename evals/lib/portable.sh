# Sourced by the eval scripts: the few tools that differ between GNU and BSD/macOS.

# sha256 lines in "<hash>  <path>" form, from sha256sum or shasum. SHA256 is for xargs.
if command -v sha256sum >/dev/null 2>&1; then SHA256=(sha256sum); else SHA256=(shasum -a 256); fi
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# Run a command with a time limit; exits 124 when the limit is reached, like GNU timeout.
with_timeout() {
  local secs=$1; shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$secs" "$@"
  else
    perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$@"
    local rc=$?
    [ "$rc" -eq 142 ] && return 124
    return "$rc"
  fi
}
