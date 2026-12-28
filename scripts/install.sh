#!/bin/sh
# install.sh — one-shot installation of cobalt from the live installer (run as root).
#
# Three modes:
#   OFFLINE (pre-bound)  The image already includes final my/private.nix (no REPLACE-ME) and secrets/users.yaml.
#                        Nothing is evaluated or built here — `nixos-install --system` copies the store directly.
#   OFFLINE-REBIND       Redistributable image (`cobalt-dist` / `cobalt-dist-cn` / `cobalt-arm64`) or `COBALT_REBIND=1`.
#                        Creates buyer-owned host age key, buyer-only `.sops.yaml`, yescrypt-hashed `secrets/users.yaml`
#                        (never `passwd` — root rolls back and mutableUsers = false), and customized `my/private.nix`,
#                        then evaluates & builds only the ~170 light config derivations offline using embedded inputs
#                        (`nixos-install --offline --no-write-lock-file --flake`), zero network required.
#   ONLINE (COBALT_ONLINE=1)  Explicit network fallback for custom overrides outside pre-baked locales/packages.
#
# Phases: preflight → config + private data → host age key + sops users → disko (ONCE) → Secure Boot keys →
#         FIDO2 + recovery enrollment on the detached header → nixos-install → rescue system onto key stick → summary.
set -eu
# Independent of caller umask: disko creates /mnt as 0755 only when umask <= 022, else nixos-install aborts.
umask 022

CONFIG_SRC=${COBALT_CONFIG:-/etc/cobalt/config}
EDITION_FILE=${COBALT_EDITION_FILE:-/etc/cobalt/edition}
SYSTEM_LINK=${COBALT_SYSTEM:-/etc/cobalt/system}
DISKO_SCRIPT=${COBALT_DISKO:-/etc/cobalt/disko-destroy-format-mount}
WORK=${COBALT_WORK:-/tmp/cobalt}
REBIND=${COBALT_REBIND:-auto}
ONLINE=${COBALT_ONLINE:-0}
HDR=/dev/disk/by-partlabel/disk-a-usb-reserved
INSTALLER_PART=/dev/disk/by-partlabel/disk-a-usb-installer

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
ask() { printf '%s ' "$1"; read -r REPLY; }

# Escape a string for double-quoted Nix literals (`\`, `"`, `${`).
nix_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\${/\\${/g'
}

read_secret() {
  prompt=$1
  var_name=$2
  p1="" p2=""
  while :; do
    printf '%s ' "$prompt" >&2
    stty -echo 2>/dev/null || true
    IFS= read -r p1 || true
    stty echo 2>/dev/null || true
    printf '\n' >&2
    [ -n "$p1" ] || { printf 'Password cannot be empty.\n' >&2; continue; }
    printf 'Confirm %s ' "$prompt" >&2
    stty -echo 2>/dev/null || true
    IFS= read -r p2 || true
    stty echo 2>/dev/null || true
    printf '\n' >&2
    if [ "$p1" = "$p2" ]; then
      eval "$var_name=\$p1"
      unset p1 p2
      return 0
    fi
    printf 'Passwords do not match; try again.\n' >&2
  done
}

# Validate POSIX account username (lowercase, start letter or _, no reserved system accounts).
valid_username() {
  case "$1" in
    root|mihomo|nobody|nixbld*|"") return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,30}$'
}

valid_hostname() {
  printf '%s\n' "$1" | grep -Eq '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
}

valid_timezone() {
  tz=$1
  [ -n "$tz" ] || return 1
  if [ -d /etc/zoneinfo ]; then
    [ -f "/etc/zoneinfo/$tz" ]
  elif [ -d /usr/share/zoneinfo ]; then
    [ -f "/usr/share/zoneinfo/$tz" ]
  else
    return 0
  fi
}

EDITION="cobalt"
if [ -f "$EDITION_FILE" ]; then
  EDITION=$(tr -d '\n\r ' < "$EDITION_FILE")
fi
if [ -n "${COBALT_HOST:-}" ]; then
  HOST=$COBALT_HOST
else
  case "$EDITION" in
    cobalt-arm64|cobalt-arm64-cn|cobalt-arm64-dist|cobalt-arm64-dist-cn) HOST="cobalt-arm64" ;;
    *) HOST="cobalt" ;;
  esac
fi

IS_MAINLAND=0
case "$EDITION" in
  *-cn) IS_MAINLAND=1 ;;
esac

# ── 0. preflight ───────────────────────────────────────────────────────────────
[ "$(id -u)" = 0 ] || die "run as root"
[ -d /sys/firmware/efi ] || die "not booted in UEFI mode"
[ -d "$CONFIG_SRC" ] || die "configuration not found at $CONFIG_SRC"
for t in disko nix nixos-install cryptsetup systemd-cryptenroll sbctl age-keygen sops mkpasswd; do
  command -v "$t" >/dev/null || die "missing tool: $t"
done
disko_script() { if [ -d "$1" ]; then set -- "$1"/bin/*; fi; [ -f "$1" ] && [ -x "$1" ] && printf '%s\n' "$1"; }

# ── 1. writable copy of the configuration + mode resolution ────────────────────
say "preparing configuration in $WORK (edition: $EDITION)"
rm -rf "$WORK"; mkdir -p "$WORK"
cp -r "$CONFIG_SRC"/. "$WORK"/; chmod -R u+w "$WORK"
cd "$WORK"

if [ "$ONLINE" = 1 ]; then
  REBIND=1
elif [ "$REBIND" = "auto" ]; then
  if [ ! -f my/private.nix ] || grep -q 'REPLACE-ME' my/private.nix || [ ! -f secrets/users.yaml ]; then
    REBIND=1
  else
    REBIND=0
  fi
fi

if [ "$ONLINE" = 1 ]; then
  say "ONLINE mode (target: $HOST): re-evaluating with network access"
elif [ "$REBIND" = 1 ]; then
  say "OFFLINE-REBIND mode (target: $HOST): re-evaluating locally with embedded inputs (no network)"
  export NIX_CONFIG="substituters =
connect-timeout = 2"
else
  [ -e "$SYSTEM_LINK" ] || die "no embedded system at $SYSTEM_LINK — set COBALT_REBIND=1"
  DISKO_RUN=$(disko_script "$DISKO_SCRIPT") || true
  [ -n "$DISKO_RUN" ] || die "no embedded disko script at $DISKO_SCRIPT — set COBALT_REBIND=1"
  say "OFFLINE pre-bound mode: system $(readlink -f "$SYSTEM_LINK")"
  export NIX_CONFIG="substituters =
connect-timeout = 2"
fi

if [ "$REBIND" = 1 ]; then
  if [ ! -f my/private.nix ] || grep -q 'REPLACE-ME' my/private.nix; then
    echo "Disks available by stable id:"
    ls -l /dev/disk/by-id/ 2>/dev/null | grep -vE 'part[0-9]|wwn-|nvme-eui' | awk '{print "  " $9}' || true
    ask "Path to a prepared my/private.nix (empty = interactive setup):"
    if [ -n "$REPLY" ]; then
      cp "$REPLY" my/private.nix
    else
      while :; do
        ask "Hostname [cobalt]:"; hname=${REPLY:-cobalt}
        valid_hostname "$hname" && break
        echo "Invalid hostname (lowercase letters, digits, hyphens)."
      done
      while :; do
        ask "USB key by-id path (/dev/disk/by-id/...):"; usb=$REPLY
        [ -b "$usb" ] && break
        echo "Block device not found: $usb"
      done
      while :; do
        ask "NVMe / system disk by-id path (/dev/disk/by-id/...):"; nvme=$REPLY
        [ -b "$nvme" ] && [ "$nvme" != "$usb" ] && break
        echo "Invalid or duplicate block device: $nvme"
      done
      while :; do
        ask "Operator username [operator]:"; op=${REPLY:-operator}
        valid_username "$op" && break
        echo "Invalid username (POSIX lowercase, not root/mihomo)."
      done
      ask "Operator full name [$op]:"; opn=${REPLY:-$op}
      ask "Operator email [operator@example.invalid]:"; ope=${REPLY:-operator@example.invalid}
      while :; do
        ask "Timezone [UTC]:"; tz=${REPLY:-UTC}
        valid_timezone "$tz" && break
        echo "Unknown timezone: $tz (example: UTC, Asia/Tokyo, Europe/Berlin)"
      done
      while :; do
        ask "Secondary username [guest]:"; sec=${REPLY:-guest}
        valid_username "$sec" && [ "$sec" != "$op" ] && break
        echo "Invalid or duplicate secondary username."
      done
      ask "Secondary full name [Guest]:"; secn=${REPLY:-Guest}

      echo "Pre-baked system locales (no network needed):"
      echo "  1) en_US.UTF-8 (default)   2) zh_CN.UTF-8   3) zh_TW.UTF-8   4) ja_JP.UTF-8"
      echo "  5) de_DE.UTF-8             6) nl_NL.UTF-8   7) es_ES.UTF-8"
      ask "Select locale number [1]:"
      case "${REPLY:-1}" in
        1|en_US.UTF-8) loc="en_US.UTF-8" ;;
        2|zh_CN.UTF-8) loc="zh_CN.UTF-8" ;;
        3|zh_TW.UTF-8) loc="zh_TW.UTF-8" ;;
        4|ja_JP.UTF-8) loc="ja_JP.UTF-8" ;;
        5|de_DE.UTF-8) loc="de_DE.UTF-8" ;;
        6|nl_NL.UTF-8) loc="nl_NL.UTF-8" ;;
        7|es_ES.UTF-8) loc="es_ES.UTF-8" ;;
        *) echo "Unrecognized choice; defaulting to en_US.UTF-8."; loc="en_US.UTF-8" ;;
      esac

      ask "Display scale (1 / 1.25 / 1.5 / 1.75 / 2) [1.25]:"
      case "${REPLY:-1.25}" in
        1|1.25|1.5|1.75|2) scale=${REPLY:-1.25} ;;
        *) echo "Unsupported scale; defaulting to 1.25."; scale="1.25" ;;
      esac

      opn_esc=$(nix_escape "$opn")
      ope_esc=$(nix_escape "$ope")
      secn_esc=$(nix_escape "$secn")
      cat > my/private.nix <<EOT
{
  hostName = "$hname";
  user = {
    username = "$op";
    fullName = "$opn_esc";
    email = "$ope_esc";
    gpgFingerprint = "";
    timeZone = "$tz";
  };
  secondary = {
    username = "$sec";
    fullName = "$secn_esc";
    timeZone = "$tz";
  };
  locale = {
    default = "$loc";
  };
  cache = {
    url = "";
    publicKey = "";
  };
  disks = {
    usb = "$usb";
    nvme = "$nvme";
  };
EOT
      if [ "$IS_MAINLAND" = 1 ]; then
        cat >> my/private.nix <<EOT
  features = {
    distributable = true;
    interviewBrowser = false;
    mainland = true;
  };
  desktop = {
    scale = $scale;
    dock = [
      "org.kde.dolphin.desktop"
      "firefox.desktop"
      "kitty.desktop"
      "thunderbird.desktop"
      "codium.desktop"
      "org.kde.tokodon.desktop"
      "systemsettings.desktop"
    ];
  };
EOT
      else
        cat >> my/private.nix <<EOT
  desktop = {
    scale = $scale;
  };
EOT
      fi
      printf '}\n' >> my/private.nix
    fi
  fi
fi

[ -f my/private.nix ] || die "my/private.nix missing from configuration"
chmod 600 my/private.nix
if [ "$ONLINE" != 1 ] && [ "$REBIND" != 1 ] && grep -q 'REPLACE-ME' my/private.nix; then
  die "my/private.nix still contains placeholders; re-run with COBALT_REBIND=1."
fi

usb=$(nix eval --raw --impure --expr "(import $WORK/my).disks.usb")
nvme=$(nix eval --raw --impure --expr "(import $WORK/my).disks.nvme")
[ -b "$usb" ] || die "USB key block device not found: $usb"
[ -b "$nvme" ] || die "NVMe / system block device not found: $nvme"
case "$(findmnt -no SOURCE /iso 2>/dev/null || true)" in
  "$usb"*) die "live installer is booted FROM $usb; disko would destroy it. Boot from a temporary installer medium." ;;
esac

# ── 2. host age key + buyer-only .sops.yaml + offline password encryption ─────
say "host age key and local user passwords"
KEY=$(mktemp "${TMPDIR:-/tmp}/cobalt-host-age.XXXXXX")
trap 'rm -f "$KEY" "$WORK/.tmp-users.yaml"' EXIT
chmod 600 "$KEY"

if [ "$REBIND" = 1 ]; then
  ask "Path to a prepared host age key (empty = generate new host key now):"
  if [ -n "$REPLY" ]; then
    cp "$REPLY" "$KEY"
  else
    age-keygen -o "$KEY" >/dev/null 2>&1
  fi
  chmod 600 "$KEY"
  HOST_PUB=$(age-keygen -y "$KEY")
  echo "Generated host age public key: $HOST_PUB"

  cat > "$WORK/.sops.yaml" <<EOT
# Buyer-only sops policy generated offline on this host. Never includes author keys.
keys:
  - &cobalt $HOST_PUB
creation_rules:
  - path_regex: ^secrets/[^/]+\\.yaml\$
    key_groups:
      - age:
          - *cobalt
EOT
  chmod 600 "$WORK/.sops.yaml"

  if [ ! -f secrets/users.yaml ]; then
    mkdir -p secrets
    read_secret "Login password for operator account:" OP_PASS
    read_secret "Login password for secondary account:" SEC_PASS
    op_hash=$(printf '%s\n' "$OP_PASS" | mkpasswd -m yescrypt -s)
    sec_hash=$(printf '%s\n' "$SEC_PASS" | mkpasswd -m yescrypt -s)
    unset OP_PASS SEC_PASS
    (
      umask 077
      cat > "$WORK/.tmp-users.yaml" <<EOT
password-operator: $op_hash
password-secondary: $sec_hash
EOT
      sops --config "$WORK/.sops.yaml" -e --input-type yaml --output-type yaml "$WORK/.tmp-users.yaml" > "$WORK/secrets/users.yaml"
    )
    rm -f "$WORK/.tmp-users.yaml"
    chmod 600 "$WORK/secrets/users.yaml"
    SOPS_AGE_KEY_FILE="$KEY" sops --config "$WORK/.sops.yaml" -d "$WORK/secrets/users.yaml" >/dev/null \
      || die "failed to verify newly encrypted secrets/users.yaml"
    echo "Encrypted buyer passwords cleanly into secrets/users.yaml (sops + yescrypt)."
  fi
else
  ask "Path to prepared host age key (empty = generate now):"
  if [ -n "$REPLY" ]; then
    cp "$REPLY" "$KEY"
  else
    echo "NOTICE: offline pre-bound install with newly generated key; re-encrypt workstation secrets on first boot if needed."
    age-keygen -o "$KEY" >/dev/null 2>&1
    echo "Public key: $(age-keygen -y "$KEY")"
    ask "Press Enter to continue."
  fi
  chmod 600 "$KEY"
  if [ ! -f secrets/users.yaml ] && [ "${COBALT_ALLOW_NO_PASSWORDS:-0}" != 1 ]; then
    die "secrets/users.yaml missing (never use passwd because / rolls back; re-run with COBALT_REBIND=1 or provide secrets/users.yaml)."
  fi
fi

# ── 3. disko — runs exactly once ──────────────────────────────────────────────
say "disk layout (DESTROYS everything on both devices)"
lsblk -o NAME,SIZE,MODEL,TRAN "$usb" "$nvme"
printf 'Type the target system disk path (%s) exactly to continue: ' "$nvme"; read -r c; [ "$c" = "$nvme" ] || die "aborted"
printf 'Type the USB key path (%s) exactly to continue: ' "$usb"; read -r c; [ "$c" = "$usb" ] || die "aborted"
echo "You will be asked for the LUKS recovery passphrase — use a strong diceware passphrase."
if [ "$REBIND" = 1 ]; then
  if [ "$ONLINE" = 1 ]; then
    DISKO_OUT=$(nix build --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.destroyFormatMount")
  else
    DISKO_OUT=$(nix build --offline --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.destroyFormatMount")
  fi
  DISKO_RUN=$(disko_script "$DISKO_OUT") || die "failed to locate disko-destroy-format-mount in $DISKO_OUT"
  "$DISKO_RUN"
else
  "$DISKO_RUN"
fi

# ── 4. persistent state that must exist before the first boot ────────────────
say "seeding /persist"
install -d -m 700 /mnt/persist/var/lib/sops-nix
install -m 600 "$KEY" /mnt/persist/var/lib/sops-nix/key.txt
if [ ! -d /var/lib/sbctl ]; then sbctl create-keys; fi
install -d -m 700 /mnt/persist/var/lib /mnt/var/lib
cp -a /var/lib/sbctl /mnt/persist/var/lib/
cp -a /var/lib/sbctl /mnt/var/lib/

# ── 5. enrollment on the detached header ─────────────────────────────────────
say "FIDO2 + recovery enrollment on $HDR"
if [ "${COBALT_SKIP_FIDO2:-0}" = 1 ]; then
  echo "NOTICE: COBALT_SKIP_FIDO2=1 — skipping FIDO2 enrollment; unlock uses passphrase / recovery slot."
else
  echo "Insert exactly one YubiKey (with a FIDO2 PIN set). Touch it when it blinks."
  systemd-cryptenroll --fido2-device=auto "$HDR"
fi
echo "Recovery key (store OFFLINE, never on this machine):"
systemd-cryptenroll --recovery-key "$HDR"
cryptsetup luksDump "$HDR" | grep -E 'Keyslots|systemd-fido2|systemd-recovery|luks2' || true
ask "Path for the LUKS header backup (another medium; empty = skip, NOT recommended):"
[ -n "$REPLY" ] && cryptsetup luksHeaderBackup "$HDR" --header-backup-file "$REPLY" && echo "header backup written to $REPLY"

# ── 6. install ───────────────────────────────────────────────────────────────
say "nixos-install"
if [ "$REBIND" = 1 ]; then
  if [ "$ONLINE" = 1 ]; then
    nixos-install --root /mnt --no-root-passwd --no-write-lock-file --flake "path:$WORK#$HOST"
  else
    nixos-install --offline --no-write-lock-file --root /mnt --no-root-passwd --flake "path:$WORK#$HOST"
  fi
else
  nixos-install --root /mnt --no-root-passwd --system "$(readlink -f "$SYSTEM_LINK")"
fi

install -d -m 700 /mnt/persist/etc/cobalt
rm -f "$WORK/.tmp-users.yaml"
cp -r "$WORK" /mnt/persist/etc/cobalt/config

# ── 7. rescue system on the key's installer partition ─────────────────────────
say "rescue system on the key's installer partition"
rescue_iso=/iso/rescue/rescue.iso
if [ -f "$rescue_iso" ] && [ -b "$INSTALLER_PART" ]; then
  iso_bytes=$(stat -c %s "$rescue_iso")
  part_bytes=$(blockdev --getsize64 "$INSTALLER_PART")
  if [ "$iso_bytes" -le "$part_bytes" ]; then
    dd if="$rescue_iso" of="$INSTALLER_PART" bs=4M conv=fsync status=progress
    udevadm settle 2>/dev/null || true
    echo "written: $iso_bytes bytes, iso9660 volume NIXOS_RESCUE on $INSTALLER_PART"
  else
    echo "skipped: rescue image ($iso_bytes bytes) does not fit partition ($part_bytes bytes)"
  fi
else
  echo "skipped: $rescue_iso or $INSTALLER_PART not found"
fi

say "rescue boot entry (signed UKI on the ESP)"
uki_src=/iso/rescue/rescue.efi
uki_dst=/mnt/boot/EFI/Linux/rescue.efi
if [ -f "$uki_src" ]; then
  install -d /mnt/boot/EFI/Linux
  rm -f /mnt/boot/EFI/Linux/cobalt-installer.efi
  sbctl sign -o "$uki_dst" "$uki_src"
  ESP_PATH=/mnt/boot sbctl verify "$uki_dst"
  echo "entry: EFI/Linux/rescue.efi"
else
  echo "skipped: $uki_src not found"
fi

# ── 8. summary ───────────────────────────────────────────────────────────────
say "done"
cat <<EOT
Installed flake target: /persist/etc/cobalt/config#$HOST (edition: $EDITION)
Next:
  1. Reboot into firmware: set a supervisor password, put Secure Boot into Setup Mode.
  2. Boot cobalt (key stick + YubiKey inserted BEFORE power-on), log in with your operator password, then:
       sudo sbctl enroll-keys --microsoft && sudo sbctl verify
     Reboot, enable Secure Boot, and confirm: bootctl status
  3. Rebuild after future changes with:
       sudo nixos-rebuild switch --flake /etc/cobalt/config#$HOST
EOT
if [ "$IS_MAINLAND" != 1 ]; then
  printf '  4. Check proxy service once secrets/mihomo.yaml is added: systemctl status mihomo\n'
fi
printf '  Keep >=2 cloned key sticks and your LUKS header backup offline.\n'
