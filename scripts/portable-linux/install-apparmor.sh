#!/bin/sh
# install-apparmor.sh — let cobalt-sandbox create user namespaces on a distribution whose kernel
# restricts them through AppArmor (Ubuntu 24.04 and later).
#
# It installs ONE small AppArmor profile, attached to the exact bubblewrap binary that cobalt-sandbox
# runs: the one in /nix/store, not the distribution's /usr/bin/bwrap. Nothing else on the system is
# changed; kernel.apparmor_restrict_unprivileged_userns stays as it is.
#
# This changes host security policy and needs root. Read it before running it.
# The profile names one store path. After the package is updated that path is a different one: run
# this script again (the copy that came with the new version). uninstall-apparmor.sh removes it.
set -eu

# Filled in when the package is built. The copy in the source repository still has the placeholder.
BWRAP_STORE='@bwrap@'

case "$BWRAP_STORE" in
  /nix/store/*/bin/bwrap) ;;
  *)
    echo "This is the template from the source tree. Run the copy installed with the package:" >&2
    echo "  sudo sh \"\$(dirname \"\$(readlink -f \"\$(command -v cobalt-sandbox)\")\")/../share/cobalt-sandbox/install-apparmor.sh\"" >&2
    exit 1
    ;;
esac

[ "$(id -u)" = 0 ] || { echo "Run as root: sudo sh $0" >&2; exit 1; }

if ! command -v apparmor_parser >/dev/null 2>&1; then
  echo "apparmor_parser not found: this system does not use AppArmor. Nothing to do."
  exit 0
fi
if [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || echo 0)" != 1 ]; then
  echo "User namespaces are not restricted through AppArmor on this system. Nothing to do."
  exit 0
fi
[ -x "$BWRAP_STORE" ] || { echo "Not found: $BWRAP_STORE (is the package still installed?)" >&2; exit 1; }

PROFILE_DST=/etc/apparmor.d/cobalt-bwrap
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

cat > "$TMP" <<EOF
abi <abi/4.0>,
include <tunables/global>

# Written by cobalt-sandbox's install-apparmor.sh. Remove with uninstall-apparmor.sh.
profile cobalt-bwrap "$BWRAP_STORE" flags=(unconfined) {
  userns,
}
EOF

# Check that this AppArmor version accepts the profile before anything is put in /etc.
if ! apparmor_parser --skip-kernel-load --skip-cache "$TMP" >/dev/null 2>&1; then
  echo "This AppArmor version does not accept the profile (it needs ABI 4.0). Nothing was installed." >&2
  exit 1
fi

install -m 0644 "$TMP" "$PROFILE_DST"
apparmor_parser -r "$PROFILE_DST"
echo "Installed $PROFILE_DST for $BWRAP_STORE"
echo "The system-wide restriction on user namespaces is unchanged."
