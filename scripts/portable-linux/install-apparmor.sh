#!/bin/sh
# Targeted Ubuntu 24.04+ AppArmor userns profile installer for cobalt-sandbox / bwrap.
# Grants userns creation ONLY to the bubblewrap binary (and cobalt-sandbox if present),
# leaving kernel.apparmor_restrict_unprivileged_userns=1 intact system-wide.
set -eu

[ "$(id -u)" = 0 ] || { echo "Run as root (sudo sh $0)" >&2; exit 1; }
command -v apparmor_parser >/dev/null || { echo "apparmor_parser not found; skipping." >&2; exit 0; }

BWRAP_PATH=$(command -v bwrap 2>/dev/null || echo /usr/bin/bwrap)
[ -e "$BWRAP_PATH" ] || { echo "bwrap not found at $BWRAP_PATH" >&2; exit 1; }
BWRAP_REAL=$(readlink -f "$BWRAP_PATH")

SANDBOX_REAL=""
if command -v cobalt-sandbox >/dev/null 2>&1; then
  SANDBOX_REAL=$(readlink -f "$(command -v cobalt-sandbox)")
fi

PROFILE_DST=/etc/apparmor.d/cobalt-bwrap
{
  cat <<EOF
abi <abi/4.0>,
include <tunables/global>

profile cobalt-bwrap "$BWRAP_REAL" flags=(unconfined) {
  userns,
}
EOF
  if [ "$BWRAP_PATH" != "$BWRAP_REAL" ]; then
    cat <<EOF

profile cobalt-bwrap-bin "$BWRAP_PATH" flags=(unconfined) {
  userns,
}
EOF
  fi
  if [ -n "$SANDBOX_REAL" ]; then
    cat <<EOF

profile cobalt-sandbox "$SANDBOX_REAL" flags=(unconfined) {
  userns,
}
EOF
  fi
} > "$PROFILE_DST"

chmod 0644 "$PROFILE_DST"
apparmor_parser -r "$PROFILE_DST"
echo "Installed targeted AppArmor userns profile at $PROFILE_DST (system userns restriction preserved)."
