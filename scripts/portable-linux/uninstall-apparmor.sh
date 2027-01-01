#!/bin/sh
# uninstall-apparmor.sh — unload and remove the profile install-apparmor.sh installed.
set -eu

[ "$(id -u)" = 0 ] || { echo "Run as root: sudo sh $0" >&2; exit 1; }

PROFILE_DST=/etc/apparmor.d/cobalt-bwrap
if [ -f "$PROFILE_DST" ]; then
  if command -v apparmor_parser >/dev/null 2>&1; then
    apparmor_parser -R "$PROFILE_DST" 2>/dev/null || true
  fi
  rm -f "$PROFILE_DST"
  echo "Removed $PROFILE_DST."
else
  echo "No profile at $PROFILE_DST."
fi
