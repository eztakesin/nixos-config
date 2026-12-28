#!/bin/sh
# Unload and remove the targeted cobalt-bwrap AppArmor profile cleanly.
set -eu

[ "$(id -u)" = 0 ] || { echo "Run as root (sudo sh $0)" >&2; exit 1; }

PROFILE_DST=/etc/apparmor.d/cobalt-bwrap
if [ -f "$PROFILE_DST" ]; then
  if command -v apparmor_parser >/dev/null; then
    apparmor_parser -R "$PROFILE_DST" 2>/dev/null || true
  fi
  rm -f "$PROFILE_DST"
  echo "Removed $PROFILE_DST and unloaded targeted bwrap userns profile."
else
  echo "No profile found at $PROFILE_DST."
fi
