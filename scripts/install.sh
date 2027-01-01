#!/bin/sh
# install.sh — one-shot installation of cobalt from the live installer (run as root).
#
# Three modes:
#   OFFLINE (pre-bound)  The image already includes final my/private.nix (no REPLACE-ME) and secrets/users.yaml.
#                        Nothing is evaluated or built here — `nixos-install --system` copies the store directly.
#                        Needs the host age key that secrets/users.yaml is encrypted for.
#   OFFLINE-REBIND       Redistributable image (`cobalt-dist` / `cobalt-dist-cn` / `cobalt-arm64`) or `COBALT_REBIND=1`.
#                        Creates buyer-owned host age key, buyer-only `.sops.yaml`, yescrypt-hashed `secrets/users.yaml`
#                        (never `passwd` — root rolls back and mutableUsers = false), and customized `my/private.nix`.
#                        Then, still BEFORE disko touches a disk, it evaluates & builds the disko script and the
#                        system closure (only the ~170 light config derivations) offline from the embedded inputs
#                        (`nix build --offline --no-write-lock-file path:$WORK#nixosConfigurations.<host>.config.system.build.*`)
#                        and installs exactly that closure (`nixos-install --system <store path>`); zero network required.
#   ONLINE (COBALT_ONLINE=1)  Explicit network fallback for custom overrides outside pre-baked locales/packages:
#                        the same two builds without `--offline`.
#
# In every mode a secrets/users.yaml that is already there is kept, and it must decrypt with the host age key
# that gets seeded — checked before anything is built or formatted. `.sops.yaml` is written only when this
# script itself encrypts the passwords.
#
# Phases: preflight → config + private data → host age key + sops users → pre-flight build → disko (ONCE) →
#         Secure Boot keys → FIDO2 + recovery enrollment on the detached header → nixos-install →
#         rescue system onto key stick → summary.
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
# Marker this script puts into the work directory it creates: only a directory that carries it is ever deleted.
WORK_MARK=.cobalt-install-work
# Smallest key stick the layout fits on (hosts/cobalt/disko.nix): ESP 1G + reserved 32M + installer 16G are
# fixed (17440 MiB) and the interop partition takes the rest. 17.5 GiB leaves it a few hundred MiB.
USB_MIN_BYTES=18790481920
# Temporary files get absolute paths: the script changes directory.
case "${TMPDIR:-}" in
  /*) TMP_BASE=$TMPDIR ;;
  *) TMP_BASE=/tmp ;;
esac

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
ask() { printf '%s ' "$1"; read -r REPLY; }

# Scratch state, removed on every way out. A password prompt that is cut short (Ctrl-C, hang-up) must not
# leave the terminal without echo, so the saved terminal state is put back first.
KEY=""
SCRATCH=""
TTY_STATE=""
restore_tty() {
  if [ -n "$TTY_STATE" ]; then
    stty "$TTY_STATE" 2>/dev/null || stty echo 2>/dev/null || true
    TTY_STATE=""
  fi
}
cleanup() {
  restore_tty
  if [ -n "$KEY" ]; then rm -f "$KEY"; fi
  if [ -n "$SCRATCH" ]; then rm -rf "$SCRATCH"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 129' HUP
trap 'exit 143' TERM

# Escape a string for double-quoted Nix literals (`\`, `"`, `${`).
nix_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\${/\\${/g'
}

# Read one line from stdin into the variable named $1, with the terminal's echo off.
# Returns 1 at end of input (nothing read).
read_noecho() {
  TTY_STATE=$(stty -g 2>/dev/null) || TTY_STATE=""
  if [ -n "$TTY_STATE" ]; then stty -echo 2>/dev/null || true; fi
  rn_eof=0
  IFS= read -r rn_line || rn_eof=1
  restore_tty
  printf '\n' >&2
  eval "$1=\$rn_line"
  if [ "$rn_eof" = 1 ] && [ -z "$rn_line" ]; then
    return 1
  fi
  rn_line=""
}

read_secret() {
  prompt=$1
  var_name=$2
  p1="" p2=""
  while :; do
    printf '%s ' "$prompt" >&2
    read_noecho p1 || die "end of input while reading a password"
    [ -n "$p1" ] || { printf 'Password cannot be empty.\n' >&2; continue; }
    printf 'Confirm %s ' "$prompt" >&2
    read_noecho p2 || die "end of input while reading a password"
    if [ "$p1" = "$p2" ]; then
      eval "$var_name=\$p1"
      unset p1 p2
      return 0
    fi
    printf 'Passwords do not match; try again.\n' >&2
  done
}

# Is the name $1 listed in the file $2? One name per line, '#' starts a comment, empty lines are ignored.
# The file is read as data, never sourced; a file that does not exist lists nothing.
listed_in() {
  [ -f "$2" ] || return 1
  while IFS= read -r li_line || [ -n "$li_line" ]; do
    li_line=${li_line%%#*}
    li_name=$(printf '%s' "$li_line" | tr -d '[:space:]')
    if [ -n "$li_name" ] && [ "$li_name" = "$1" ]; then return 0; fi
  done < "$2"
  return 1
}

# System accounts the configuration itself declares: a login account of the same name collides. Built in are
# those every edition has (attribute names of config.users.users, the nixbld*, systemd-* and nm-* families —
# NetworkManager's module declares two nm-* accounts whether or not their plug-ins are installed — and the
# conventional `daemon`). What only one edition declares is listed in scripts/install.global-usernames of that
# edition's configuration tree — read from the copy the installer works on ($WORK).
reserved_username() {
  case "$1" in
    root|daemon|nobody|nixbld*|systemd-*|nm-*) return 0 ;;
    flatpak|fwupd-refresh|mandb|messagebus|nscd|pcscd|polkituser|rpc|rtkit|sddm) return 0 ;;
  esac
  listed_in "$1" "$WORK/scripts/install.global-usernames"
}

# Validate POSIX account username (lowercase, start letter or _, no reserved system accounts).
valid_username() {
  [ -n "$1" ] || return 1
  if reserved_username "$1"; then return 1; fi
  printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,30}$'
}

# A full name becomes the GECOS field of /etc/passwd (users.users.<name>.description), whose fields are
# separated by ':' — nixpkgs' types.passwdEntry rejects one at evaluation.
valid_fullname() {
  case "$1" in
    ''|*:*) return 1 ;;
  esac
  return 0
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

# $WORK is deleted and recreated on every run, so it has to be a path this script owns: absolute, not /, and —
# when it already exists — a real directory that carries this script's marker and a flake.nix. Anything else
# (a typo in COBALT_WORK, somebody's checkout, the configuration source itself) is left alone.
prepare_work_dir() {
  case "$WORK" in
    /*) ;;
    *) die "COBALT_WORK must be an absolute path (got '$WORK')" ;;
  esac
  while [ "$WORK" != / ] && [ "${WORK%/}" != "$WORK" ]; do WORK=${WORK%/}; done
  [ "$WORK" != / ] || die "COBALT_WORK must not be the root directory"
  if [ -e "$WORK" ] || [ -L "$WORK" ]; then
    if [ -L "$WORK" ] || [ ! -d "$WORK" ]; then
      die "$WORK exists and is not a plain directory (a file or a symlink); remove it or set COBALT_WORK to another path"
    fi
    pw_work=$(cd "$WORK" && pwd -P) || die "cannot enter $WORK"
    pw_src=$(cd "$CONFIG_SRC" && pwd -P) || die "cannot enter $CONFIG_SRC"
    [ "$pw_work" != / ] || die "COBALT_WORK must not be the root directory ($WORK)"
    case "$pw_src/" in
      "$pw_work"/*) die "the configuration source $CONFIG_SRC lies inside the work directory $WORK, which is deleted and recreated; set COBALT_WORK or COBALT_CONFIG to another path" ;;
    esac
    if [ ! -f "$WORK/$WORK_MARK" ] || [ ! -f "$WORK/flake.nix" ]; then
      die "$WORK already exists and was not created by this installer (no $WORK_MARK marker, or no flake.nix), so it is not deleted. Remove it yourself or set COBALT_WORK to a path that does not exist yet."
    fi
    rm -rf "$WORK"
  fi
  mkdir -p "$WORK"
  : > "$WORK/$WORK_MARK"
  WORK=$(cd "$WORK" && pwd -P) || die "cannot enter $WORK"
}

# Block devices (/dev/<kernel name>, one per line) the running live system sits on: the source of each
# live-medium mount, the disk a partition belongs to, and everything below a mapped device. A loop device (the
# squashfs store) is followed to the filesystem that holds its backing file. Empty when running from RAM.
live_medium_devices() {
  for lm_mp in /iso /run/initramfs/live /nix/.ro-store; do
    findmnt -nvo SOURCE -M "$lm_mp" 2>/dev/null || true
  done | while IFS= read -r lm_src; do
    case "$lm_src" in
      /dev/loop*)
        lm_back=$(cat "/sys/block/${lm_src#/dev/}/loop/backing_file" 2>/dev/null) || lm_back=""
        [ -n "$lm_back" ] || continue
        lm_src=$(findmnt -nvo SOURCE -T "$lm_back" 2>/dev/null | head -n 1) || true
        ;;
    esac
    case "$lm_src" in
      /dev/*) ;;
      *) continue ;;
    esac
    [ -b "$lm_src" ] || continue
    lm_src=$(readlink -f "$lm_src")
    printf '%s\n' "$lm_src"
    lsblk -ndo PKNAME "$lm_src" 2>/dev/null | awk 'NF { print "/dev/" $1 }' || true
    lsblk -nlso KNAME "$lm_src" 2>/dev/null | awk 'NF { print "/dev/" $1 }' || true
  done | sort -u
}

# FIDO devices as systemd-cryptenroll sees them: one table row per device, its /dev/hidraw* path first.
fido2_token_count() {
  SYSTEMD_COLORS=0 SYSTEMD_URLIFY=0 systemd-cryptenroll --fido2-device=list 2>/dev/null | grep -c '^/dev/' || true
}

# Step 5 enrolls the token with `--fido2-device=auto`, AFTER the disks are formatted, and that needs exactly
# one token to be plugged in. Finding out before the first byte is written costs nothing.
require_fido2_token() {
  if [ "${COBALT_SKIP_FIDO2:-0}" = 1 ]; then return 0; fi
  fido2_tokens=$(fido2_token_count)
  case "$fido2_tokens" in
    1) return 0 ;;
    ''|0) die "no FIDO2 token found (systemd-cryptenroll --fido2-device=list shows none). Plug in the YubiKey — with a FIDO2 PIN set (ykman fido access change-pin) — and run the installer again; or set COBALT_SKIP_FIDO2=1 to install with passphrase / recovery-key unlock only and enroll the token later." ;;
    *) die "$fido2_tokens FIDO2 tokens are plugged in, but the enrollment (--fido2-device=auto) needs exactly one. Unplug the others and run the installer again; or set COBALT_SKIP_FIDO2=1 and enroll one later by its path (--fido2-device=/dev/hidrawN)." ;;
  esac
}

# Write a new host identity into the existing (0600) file $1 — through stdout, because `age-keygen -o`
# refuses a file that already exists. Classic X25519 (`AGE-SECRET-KEY-1…`): age >= 1.4 generates post-quantum
# hybrid keys unless told otherwise, and only an age library >= 1.3 can read those; every release reads X25519.
new_host_key() {
  nk_help=$(age-keygen --help 2>&1) || true
  case "$nk_help" in
    *-pq*) age-keygen -pq=false > "$1" || return 1 ;;
    *) age-keygen > "$1" || return 1 ;;
  esac
  grep -q '^AGE-SECRET-KEY-1' "$1"
}

# Does the sops file $1 decrypt with the host key ($KEY) alone? sops gets an empty environment and an empty
# HOME, i.e. exactly what sops-nix has on the installed system (sops.age.keyFile and nothing else): a key in
# root's home, in SOPS_AGE_KEY or on a plugged-in YubiKey must not make this check pass.
host_key_decrypts() {
  (
    cd "$SCRATCH/home" \
      && env -i PATH="$PATH" HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/home" SOPS_AGE_KEY_FILE="$KEY" \
        sops -d --input-type yaml --output-type yaml "$1" > /dev/null
  )
}

# After disko both disks are formatted, so a failed enrollment must not end the script (set -e). Runs the
# command ($2…) until it succeeds or the operator gives up; returns 1 when it was skipped. $1 says what is enrolled.
enroll_or_skip() {
  eo_what=$1
  shift
  while :; do
    if "$@"; then return 0; fi
    echo
    echo "$eo_what enrollment failed (its reason is above). Nothing is lost: the passphrase set for disko still unlocks the disk."
    ask "Press Enter to try again, or type 'skip' to continue without it:" || REPLY=skip
    case "$REPLY" in
      skip|Skip|SKIP) return 1 ;;
    esac
  done
}

# What systemd-cryptenroll really enrolled. For a token that has no FIDO2 PIN it drops the PIN requirement with
# no more than a notice, and records what it did in the systemd-fido2 token of the LUKS2 header:
# "fido2-clientPin-required": true | false. Prints required, not-required or unknown (header unreadable, field
# absent, unexpected value): an answer that is missing is never taken for a good one.
fido2_pin_state() {
  fp_json=$(cryptsetup luksDump --dump-json-metadata "$HDR" 2>/dev/null) || fp_json=""
  fp_vals=$(printf '%s\n' "$fp_json" \
    | grep -o '"fido2-clientPin-required"[[:space:]]*:[[:space:]]*[A-Za-z]*' | sed 's/.*:[[:space:]]*//') || fp_vals=""
  fp_state=unknown
  fp_odd=0
  for fp_val in $fp_vals; do
    case "$fp_val" in
      false) fp_state=not-required; break ;;
      true) fp_state=required ;;
      *) fp_odd=1 ;;
    esac
  done
  if [ "$fp_state" = required ] && [ "$fp_odd" = 1 ]; then fp_state=unknown; fi
  printf '%s\n' "$fp_state"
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
# The redistributable configurations take their data from my/editions/ and never read my/private.nix: their
# disks stay the REPLACE-ME placeholders, so they can be built into an image but not installed.
case "$HOST" in
  *-dist|*-dist-cn) die "COBALT_HOST=$HOST names a redistributable configuration, which never reads my/private.nix and keeps the placeholder disks: it can only be built into an image, not installed. The installable configurations are cobalt and cobalt-arm64 (both read my/private.nix)." ;;
esac

IS_MAINLAND=0
case "$EDITION" in
  *-cn) IS_MAINLAND=1 ;;
esac

# ── 0. preflight ───────────────────────────────────────────────────────────────
[ "$(id -u)" = 0 ] || die "run as root"
[ -d /sys/firmware/efi ] || die "not booted in UEFI mode"
[ -d "$CONFIG_SRC" ] || die "configuration not found at $CONFIG_SRC"
# The second line lists what is run only AFTER the disks are formatted: a tool that is missing has to be found
# now, while nothing has been touched.
for t in disko nix age-keygen sops mkpasswd lsblk findmnt readlink \
  nixos-install cryptsetup systemd-cryptenroll sbctl install cp rm cat grep sed stat blockdev dd sync udevadm; do
  command -v "$t" >/dev/null || die "missing tool: $t"
done
disko_script() { if [ -d "$1" ]; then set -- "$1"/bin/*; fi; [ -f "$1" ] && [ -x "$1" ] && printf '%s\n' "$1"; }
require_fido2_token

# ── 1. writable copy of the configuration + mode resolution ────────────────────
say "preparing configuration in $WORK (edition: $EDITION)"
prepare_work_dir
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
    for id_path in /dev/disk/by-id/*; do
      case "${id_path##*/}" in
        '*'|*part[0-9]*|*wwn-*|*nvme-eui*) continue ;;
      esac
      printf '  %s\n' "${id_path##*/}"
    done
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
        [ -b "$nvme" ] && [ "$(readlink -f "$nvme")" != "$(readlink -f "$usb")" ] && break
        echo "Invalid or duplicate block device: $nvme"
      done
      while :; do
        ask "Operator username [operator]:"; op=${REPLY:-operator}
        valid_username "$op" && break
        echo "Invalid username (POSIX lowercase, and not the name of a system account such as root or sddm)."
      done
      while :; do
        ask "Operator full name [$op]:"; opn=${REPLY:-$op}
        valid_fullname "$opn" && break
        echo "Invalid full name: ':' is not allowed (it separates the fields of /etc/passwd)."
      done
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
      while :; do
        ask "Secondary full name [Guest]:"; secn=${REPLY:-Guest}
        valid_fullname "$secn" && break
        echo "Invalid full name: ':' is not allowed (it separates the fields of /etc/passwd)."
      done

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

      # Everything that is free text or a device path goes through nix_escape: udev writes by-id names
      # with literal backslashes (`\x20` for a space in the model string), which Nix would otherwise eat.
      opn_esc=$(nix_escape "$opn")
      ope_esc=$(nix_escape "$ope")
      secn_esc=$(nix_escape "$secn")
      tz_esc=$(nix_escape "$tz")
      usb_esc=$(nix_escape "$usb")
      nvme_esc=$(nix_escape "$nvme")
      cat > my/private.nix <<EOT
{
  hostName = "$hname";
  user = {
    username = "$op";
    fullName = "$opn_esc";
    email = "$ope_esc";
    gpgFingerprint = "";
    timeZone = "$tz_esc";
  };
  secondary = {
    username = "$sec";
    fullName = "$secn_esc";
    timeZone = "$tz_esc";
  };
  locale = {
    default = "$loc";
  };
  cache = {
    url = "";
    publicKey = "";
  };
  disks = {
    usb = "$usb_esc";
    nvme = "$nvme_esc";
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
      "fedistar.desktop"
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

# The values the configuration will really use, read back through my/default.nix (public.nix merged with
# private.nix), whichever way private.nix came to be. $WORK goes into the expression as an escaped Nix string.
WORK_NIX=$(nix_escape "$WORK")
my_value() { nix eval --raw --impure --expr "(import \"$WORK_NIX/my\").$1"; }

if [ "$REBIND" = 1 ]; then
  # Names from a ready-made my/private.nix get the checks the typed ones got: the name of a system account
  # or a ':' in a full name would otherwise only show up as an evaluation error inside the pre-flight build.
  cfg_op=$(my_value user.username)
  cfg_sec=$(my_value secondary.username)
  for cfg_name in "$cfg_op" "$cfg_sec"; do
    if reserved_username "$cfg_name"; then
      die "the username '$cfg_name' in my/private.nix is the name of a system account of this configuration; choose another."
    fi
  done
  [ "$cfg_op" != "$cfg_sec" ] || die "user.username and secondary.username in my/private.nix must differ ($cfg_op)."
  cfg_opn=$(my_value user.fullName)
  cfg_secn=$(my_value secondary.fullName)
  case "$cfg_opn$cfg_secn" in
    *:*) die "a fullName in my/private.nix contains ':', which the GECOS field of /etc/passwd cannot hold." ;;
  esac
fi

usb=$(my_value disks.usb)
nvme=$(my_value disks.nvme)
[ -b "$usb" ] || die "USB key block device not found: $usb"
[ -b "$nvme" ] || die "NVMe / system block device not found: $nvme"
# Compare what the names resolve to, not the names: two by-id aliases of one disk are the same disk, and the
# live medium is known to the kernel as /dev/sdX, never by its by-id path.
usb_dev=$(readlink -f "$usb") || die "cannot resolve $usb to a device"
nvme_dev=$(readlink -f "$nvme") || die "cannot resolve $nvme to a device"
[ "$usb_dev" != "$nvme_dev" ] \
  || die "disks.usb and disks.nvme must be two distinct block devices ($usb and $nvme are both $usb_dev)"
for disk_dev in "$usb_dev" "$nvme_dev"; do
  disk_type=$(lsblk -ndo TYPE "$disk_dev" 2>/dev/null | awk 'NR == 1 { print $1 }') || disk_type=""
  [ "$disk_type" = disk ] \
    || die "$disk_dev is not a whole disk (lsblk type: ${disk_type:-unknown}); name the disk itself, not a partition or a mapped device"
done
usb_bytes=$(lsblk -bndo SIZE "$usb_dev" 2>/dev/null | awk 'NR == 1 { print $1 }') || usb_bytes=""
case "$usb_bytes" in
  ''|*[!0-9]*) die "cannot read the size of the USB key $usb ($usb_dev)" ;;
esac
[ "$usb_bytes" -ge "$USB_MIN_BYTES" ] \
  || die "the USB key $usb is too small: $((usb_bytes / 1048576)) MiB, but its layout (ESP 1G + header 32M + rescue system 16G + exchange partition) needs at least $((USB_MIN_BYTES / 1048576)) MiB — use a 32 GB stick or larger."
live_devs=$(live_medium_devices)
if [ -n "$live_devs" ]; then
  while IFS= read -r live_dev; do
    if [ "$live_dev" = "$usb_dev" ] || [ "$live_dev" = "$nvme_dev" ]; then
      die "this live system runs from $live_dev, which is one of the two disks to be formatted (usb: $usb, nvme: $nvme); disko would destroy it. Boot the installer from a separate, temporary medium."
    fi
  done <<EOT
$live_devs
EOT
fi

if [ "$IS_MAINLAND" = 1 ]; then
  mainland_flag=$(nix eval --impure --expr "((import \"$WORK_NIX/my\").features or {}).mainland or false")
  [ "$mainland_flag" = "true" ] || die "Mainland China edition ($EDITION) requires features.mainland = true in my/private.nix."
fi

# ── 2. host age key, proven to decrypt secrets/users.yaml (written here, with a buyer-only .sops.yaml, if absent) ──
say "host age key and local user passwords"
KEY=$(mktemp "$TMP_BASE/cobalt-host-age.XXXXXX")
chmod 600 "$KEY"
SCRATCH=$(mktemp -d "$TMP_BASE/cobalt-install.XXXXXX")
mkdir "$SCRATCH/home"
USERS_YAML=$WORK/secrets/users.yaml

# The installed system has no other way in: root is locked and the accounts are immutable, so their password
# hashes exist only in secrets/users.yaml, readable only with the host key seeded in step 4. Nothing can be
# re-encrypted after the first boot — the key and the file have to match NOW, before a disk is touched.
if [ -f "$USERS_YAML" ]; then
  echo "This configuration carries secrets/users.yaml (the accounts' password hashes), encrypted for an existing host key."
  ask "Path to that host age key (its private key file):"
  if [ -z "$REPLY" ]; then
    cat >&2 <<EOT
A newly generated host key cannot decrypt the existing secrets/users.yaml, so the installed system would have
no usable account. Give the key the file is encrypted for. If that key is gone, either
  - on your workstation: add a new host public key to .sops.yaml, run 'sops updatekeys secrets/users.yaml',
    rebuild the installer image; or
  - set new passwords here, from a copy of the configuration without that file:
      mkdir /tmp/cfg && cp -r $CONFIG_SRC/. /tmp/cfg/ && chmod -R u+w /tmp/cfg && rm /tmp/cfg/secrets/users.yaml
      COBALT_CONFIG=/tmp/cfg COBALT_REBIND=1 sh $0
EOT
    die "no host age key given for the existing secrets/users.yaml"
  fi
else
  if [ "$REBIND" != 1 ] && [ "${COBALT_ALLOW_NO_PASSWORDS:-0}" != 1 ]; then
    die "secrets/users.yaml missing (never use passwd because / rolls back; re-run with COBALT_REBIND=1 or provide secrets/users.yaml)."
  fi
  ask "Path to a prepared host age key (empty = generate a new host key now):"
fi
if [ -n "$REPLY" ]; then
  [ -f "$REPLY" ] || die "host age key not found: $REPLY"
  cp "$REPLY" "$KEY"
  key_generated=0
else
  new_host_key "$KEY" \
    || die "could not generate a classic X25519 host age key with age-keygen (see its message above)"
  key_generated=1
fi
chmod 600 "$KEY"
HOST_PUB=$(age-keygen -y "$KEY") \
  || die "this is not a usable age identity file (sops-nix reads the host key as an age identity: an AGE-SECRET-KEY-… line)"
HOST_PUB=$(printf '%s\n' "$HOST_PUB" | sed -n '1p')
[ -n "$HOST_PUB" ] || die "the host age key yields no public key"
echo "Host age public key: $HOST_PUB"

if [ -f "$USERS_YAML" ]; then
  host_key_decrypts "$USERS_YAML" \
    || die "secrets/users.yaml does NOT decrypt with this host key (sops's reason is above). Installing would leave a system nobody can log in to. Give the key the file is encrypted for (the host recipient in .sops.yaml), or re-encrypt it for this key on your workstation ('sops updatekeys secrets/users.yaml' after adding $HOST_PUB to .sops.yaml) and rebuild the image."
  echo "Verified: secrets/users.yaml decrypts with this host key."
elif [ "$REBIND" = 1 ]; then
  # The one case in which this script encrypts, and so the one case in which it writes the sops policy.
  if [ -e "$WORK/.sops.yaml" ]; then
    echo "NOTICE: replacing the .sops.yaml of this configuration copy with a policy for the new host key only."
  fi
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

  mkdir -p secrets
  read_secret "Login password for operator account:" OP_PASS
  read_secret "Login password for secondary account:" SEC_PASS
  op_hash=$(printf '%s\n' "$OP_PASS" | mkpasswd -m yescrypt -s) || die "mkpasswd failed for the operator password"
  sec_hash=$(printf '%s\n' "$SEC_PASS" | mkpasswd -m yescrypt -s) || die "mkpasswd failed for the secondary password"
  unset OP_PASS SEC_PASS
  for pw_hash in "$op_hash" "$sec_hash"; do
    case "$pw_hash" in
      \$y\$*) ;;
      *) die "mkpasswd did not return a yescrypt hash" ;;
    esac
  done
  # The hashes reach sops on stdin and never exist as a plaintext file. --filename-override gives sops the path
  # the creation rule above is written for; the result goes to the scratch directory and is moved into place
  # only after it has been decrypted with the host key.
  (
    umask 077
    printf 'password-operator: %s\npassword-secondary: %s\n' "$op_hash" "$sec_hash" \
      | env -i PATH="$PATH" HOME="$SCRATCH/home" \
          sops --config "$WORK/.sops.yaml" -e --input-type yaml --output-type yaml \
            --filename-override "$USERS_YAML" /dev/stdin > "$SCRATCH/users.yaml"
  ) || die "sops could not encrypt the password hashes (its reason is above); secrets/users.yaml was not written"
  unset op_hash sec_hash pw_hash
  host_key_decrypts "$SCRATCH/users.yaml" \
    || die "the newly encrypted users.yaml does not decrypt with the host key; secrets/users.yaml was not written"
  mv "$SCRATCH/users.yaml" "$USERS_YAML"
  chmod 600 "$USERS_YAML"
  echo "Encrypted buyer passwords cleanly into secrets/users.yaml (sops + yescrypt); verified with the host key."
else
  echo "NOTICE: COBALT_ALLOW_NO_PASSWORDS=1 and no secrets/users.yaml: no account of the installed system has a password."
  if [ "$key_generated" = 1 ]; then
    echo "NOTICE: a new host key was generated. No sops secret in this image is encrypted for it, and none can be"
    echo "        re-encrypted from the installed system: add the public key above to .sops.yaml on your workstation,"
    echo "        run 'sops updatekeys' on the files under secrets/ and rebuild."
    ask "Press Enter to continue."
  fi
fi

# ── 2b. pre-flight build BEFORE disko wipes any block device ─────────────────
# In REBIND mode, evaluate and realise BOTH the disko formatter AND the target system toplevel
# BEFORE Phase 3 touches the disks. If my/private.nix selects unfree/non-embedded packages in
# offline mode or has an invalid option, we abort here with zero data destroyed.
SYSTEM_OUT=""
if [ "$REBIND" = 1 ]; then
  say "verifying & building target system closure before formatting disks"
  if [ "$ONLINE" = 1 ]; then
    DISKO_OUT=$(nix build --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.destroyFormatMount")
    SYSTEM_OUT=$(nix build --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.toplevel")
  else
    DISKO_OUT=$(nix build --offline --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.destroyFormatMount") \
      || die "offline disko evaluation failed before formatting — the Nix error above says why (an invalid value in my/private.nix? or set COBALT_ONLINE=1)"
    SYSTEM_OUT=$(nix build --offline --no-write-lock-file --no-link --print-out-paths "path:$WORK#nixosConfigurations.$HOST.config.system.build.toplevel") \
      || die "offline system build failed before formatting — the Nix error above says why (an invalid value in my/private.nix, or a package that is not embedded in this image: keep distributable = true or set COBALT_ONLINE=1)"
  fi
  DISKO_RUN=$(disko_script "$DISKO_OUT") || die "failed to locate disko-destroy-format-mount in $DISKO_OUT"
fi

# ── 3. disko — runs exactly once ──────────────────────────────────────────────
# Asked again here: the build above takes a while, and after this point a missing token is found too late.
require_fido2_token
say "disk layout (DESTROYS everything on both devices)"
lsblk -o NAME,SIZE,MODEL,TRAN "$usb" "$nvme"
printf 'Type the target system disk path (%s) exactly to continue: ' "$nvme"; read -r c; [ "$c" = "$nvme" ] || die "aborted"
printf 'Type the USB key path (%s) exactly to continue: ' "$usb"; read -r c; [ "$c" = "$usb" ] || die "aborted"
echo "You will be asked for the LUKS recovery passphrase — use a strong diceware passphrase."
"$DISKO_RUN"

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
# Both disks are formatted by now, so a failed enrollment (token pulled out, PIN blocked, touch timed out,
# passphrase mistyped once too often) must not end the script: each one is tried until it works or is skipped.
FIDO2_ENROLLED=0
FIDO2_PIN=""
if [ "${COBALT_SKIP_FIDO2:-0}" = 1 ]; then
  echo "NOTICE: COBALT_SKIP_FIDO2=1 — skipping FIDO2 enrollment; unlock uses passphrase / recovery slot."
else
  echo "Insert exactly one YubiKey (with a FIDO2 PIN set). Touch it when it blinks."
  if enroll_or_skip "FIDO2" systemd-cryptenroll --fido2-device=auto "$HDR"; then
    FIDO2_ENROLLED=1
    FIDO2_PIN=$(fido2_pin_state)
    case "$FIDO2_PIN" in
      required) echo "Checked in the LUKS2 header: the enrolled token requires its PIN." ;;
      not-required)
        printf '\n!! WARNING: the token was enrolled WITHOUT a PIN requirement (it has no FIDO2 PIN set).\n' >&2
        printf '!! The disk then opens with the key stick and a touch of the token alone.\n' >&2
        printf '!! Set a PIN on the token, remove this enrollment and enroll it again:\n' >&2
        printf '!!   ykman fido access change-pin\n' >&2
        printf '!!   systemd-cryptenroll --wipe-slot=fido2 %s\n' "$HDR" >&2
        printf '!!   systemd-cryptenroll --fido2-device=auto %s\n\n' "$HDR" >&2
        ;;
      *)
        FIDO2_PIN=unknown
        echo "NOTICE: could not confirm from the LUKS2 header whether the enrolled token requires its PIN."
        ;;
    esac
  else
    echo "NOTICE: no FIDO2 token enrolled; the disk unlocks with the LUKS passphrase or the recovery key."
    echo "        Enroll the token later, from this live system or as root on the installed one:"
    echo "          systemd-cryptenroll --fido2-device=auto $HDR"
  fi
fi
RECOVERY_ENROLLED=0
echo "Recovery key (store OFFLINE, never on this machine):"
if enroll_or_skip "Recovery-key" systemd-cryptenroll --recovery-key "$HDR"; then
  RECOVERY_ENROLLED=1
else
  echo "NOTICE: no recovery key enrolled. Enroll one later, from this live system or as root on the installed one:"
  echo "          systemd-cryptenroll --recovery-key $HDR"
fi
cryptsetup luksDump "$HDR" | grep -E 'Keyslots|systemd-fido2|systemd-recovery|luks2' || true
HDR_BACKUP=""
ask "Path for the LUKS header backup (another medium; empty = skip, NOT recommended):" || REPLY=""
if [ -n "$REPLY" ]; then
  if cryptsetup luksHeaderBackup "$HDR" --header-backup-file "$REPLY"; then
    HDR_BACKUP=$REPLY
    echo "header backup written to $HDR_BACKUP"
  else
    printf '\n!! WARNING: the LUKS header backup to "%s" FAILED (cryptsetup says why above): there is NO header backup.\n' "$REPLY" >&2
    printf '!! The installation continues. Write one afterwards, to another medium:\n' >&2
    printf '!!   cryptsetup luksHeaderBackup %s --header-backup-file <new file>\n\n' "$HDR" >&2
  fi
else
  echo "NOTICE: no LUKS header backup written."
fi

# ── 6. install ───────────────────────────────────────────────────────────────
say "nixos-install"
if [ "$REBIND" = 1 ]; then
  nixos-install --root /mnt --no-root-passwd --system "$SYSTEM_OUT"
else
  nixos-install --root /mnt --no-root-passwd --system "$(readlink -f "$SYSTEM_LINK")"
fi

install -d -m 700 /mnt/persist/etc/cobalt
cp -r "$WORK" /mnt/persist/etc/cobalt/config
rm -f "/mnt/persist/etc/cobalt/config/$WORK_MARK"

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

# What was written last may still be in memory only: nothing above flushes the boot files on the key stick's
# FAT partition. Push everything to the disks before saying "done", so that a stick pulled or a machine
# switched off right after this message has all of it.
say "writing everything to the disks"
sync
echo "synced"

# ── 8. summary ───────────────────────────────────────────────────────────────
say "done"
cat <<EOT
Installed flake target: /persist/etc/cobalt/config#$HOST (edition: $EDITION)
Next:
  1. Reboot into firmware: set a supervisor password, put Secure Boot into Setup Mode.
  2. Boot cobalt (key stick + YubiKey inserted BEFORE power-on), log in with your operator password, then:
       sudo sbctl enroll-keys && sudo sbctl verify
     This enrolls only this machine's key. If sbctl answers "Found OptionROM", or cannot read the TPM event
     log, do not force it: step 17 of https://nixos.ssf.network/runbook/install/ says what to do then
     (--tpm-eventlog first, --microsoft as the last resort).
     Reboot, enable Secure Boot, and confirm: bootctl status
  3. Rebuild after future changes with (path: so that the git-ignored my/private.nix is seen):
       sudo nixos-rebuild switch --flake path:/persist/etc/cobalt/config#$HOST
EOT
# What only one edition has to add is not written here: it comes, verbatim, from that edition's configuration tree.
if [ -f "$WORK/scripts/install.global-notes" ]; then
  cat "$WORK/scripts/install.global-notes" || true
  # a file that does not end in a newline must not swallow the line that follows
  [ -z "$(tail -c 1 "$WORK/scripts/install.global-notes" 2>/dev/null)" ] || echo
fi
if [ "$FIDO2_ENROLLED" != 1 ] && [ "$RECOVERY_ENROLLED" != 1 ]; then
  printf '\n  !!!! NEITHER a FIDO2 token NOR a recovery key is enrolled.\n'
  printf '  !!!! The LUKS passphrase typed during this installation is the ONLY way to open the disk:\n'
  printf '  !!!! if it is forgotten, everything on the disk is lost. Enroll both before this machine is used:\n'
  printf '         sudo systemd-cryptenroll --fido2-device=auto %s\n' "$HDR"
  printf '         sudo systemd-cryptenroll --recovery-key %s\n\n' "$HDR"
else
  if [ "$FIDO2_ENROLLED" != 1 ]; then
    printf '  !! No FIDO2 token is enrolled: the disk unlocks with the LUKS passphrase or the recovery key. Enroll it with:\n'
    printf '       sudo systemd-cryptenroll --fido2-device=auto %s\n' "$HDR"
  fi
  if [ "$RECOVERY_ENROLLED" != 1 ]; then
    printf '  !! No recovery key is enrolled: without the token, only the LUKS passphrase opens the disk. Enroll one with:\n'
    printf '       sudo systemd-cryptenroll --recovery-key %s\n' "$HDR"
  fi
fi
case "$FIDO2_PIN" in
  not-required)
    printf '  !! The FIDO2 token is enrolled WITHOUT a PIN requirement: the key stick and a touch of the token open\n'
    printf '     the disk. Set a PIN on the token, remove that enrollment and enroll it again:\n'
    printf '       ykman fido access change-pin\n'
    printf '       sudo systemd-cryptenroll --wipe-slot=fido2 %s\n' "$HDR"
    printf '       sudo systemd-cryptenroll --fido2-device=auto %s\n' "$HDR"
    ;;
  unknown)
    printf '  !! It could not be confirmed that the enrolled FIDO2 token requires its PIN. Look at the header:\n'
    printf '       sudo cryptsetup luksDump --dump-json-metadata %s | grep fido2-clientPin-required\n' "$HDR"
    printf '     If it says false: set a PIN (ykman fido access change-pin), then remove and repeat the enrollment:\n'
    printf '       sudo systemd-cryptenroll --wipe-slot=fido2 %s\n' "$HDR"
    printf '       sudo systemd-cryptenroll --fido2-device=auto %s\n' "$HDR"
    ;;
esac
if [ -z "$HDR_BACKUP" ]; then
  printf '  !! No LUKS header backup was written: without one (or a cloned key stick) a lost or damaged stick\n'
  printf '     makes the disk unreadable. Write it to another medium with:\n'
  printf '       sudo cryptsetup luksHeaderBackup %s --header-backup-file <file>\n' "$HDR"
fi
printf '  Keep >=2 cloned key sticks and your LUKS header backup offline.\n'
