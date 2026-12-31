#!/bin/bash
# Interactive transfers only. Never prompt from the background receiver.
set -eu
case ${1:-} in
  cp|get) ;;
  *) exit 2 ;;
esac

# A denied get can also print "moved 0/0 files". Discard that stale summary
# before retrying so the island only reports the successful attempt.
if output=$(tailscale file "$@" 2>&1); then
  printf '%s\n' "$output"
  exit 0
else
  status=$?
fi
case $'\n'$output$'\n' in
  *$'\nAccess denied: file access denied\n'*|*": Access denied: file access denied"$'\n'*) ;;
  *) printf '%s\n' "$output" >&2; exit "$status" ;;
esac

# Only the operator change needs root. Retry as the original user, once.
if ! sudo /usr/bin/tailscale set --operator="$(id -un)"; then
  echo "Taildrop authorization cancelled or denied." >&2
  exit 1
fi
exec tailscale file "$@"
