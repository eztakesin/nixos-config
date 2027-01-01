# Portable bubblewrap sandbox launcher (`cobalt-sandbox`) for non-NixOS Linux distributions
# (Ubuntu 24.04+, Debian, Fedora, Arch on x86_64 and aarch64).
#
# Uses open-source Mesa / glvnd / libdrm render paths ONLY (no proprietary NVIDIA paths). On Ubuntu
# 24.04+ the kernel refuses user namespaces to unprofiled programs; `share/cobalt-sandbox/install-apparmor.sh`
# (built from scripts/portable-linux/, with this package's bubblewrap path filled in) installs a profile
# for exactly that binary, without loosening `kernel.apparmor_restrict_unprivileged_userns`.
# Not yet tried on an Ubuntu host.
{
  lib,
  stdenvNoCC,
  bash,
  bubblewrap,
  xdg-dbus-proxy,
  coreutils,
}: let
  apparmorInstall = ../scripts/portable-linux/install-apparmor.sh;
  apparmorUninstall = ../scripts/portable-linux/uninstall-apparmor.sh;

  sandboxBin = ''
    #!${bash}/bin/bash
    set -euo pipefail

    BWRAP="${bubblewrap}/bin/bwrap"
    DBUS_PROXY="${xdg-dbus-proxy}/bin/xdg-dbus-proxy"

    usage() {
      cat <<'EOF'
    Usage: cobalt-sandbox [options] <program> [args...]

    Presets:
      firefox [args...]    Isolated home + persistent Firefox profile/Downloads + net + open-source GL
      zathura <file...>    Offline document viewer: no network, no persistent home, target files read-only
      chromium [args...]   Isolated home + open-source GL + portal D-Bus proxy

    Options:
      --net                Allow network namespace sharing (default off for generic commands)
      --gpu                Bind /dev/dri and open-source Mesa/DRI/glvnd libraries read-only
      --audio              Share PulseAudio/PipeWire sockets inside XDG_RUNTIME_DIR
      --downloads          Bind ~/Downloads read-write into the sandbox
      --profile <dir>      Persist an app state subdir inside $HOME (repeatable, relative to $HOME)
      --ro-file <path>     Bind an explicit host file read-only at its real path (repeatable)
      -h, --help           Show this help
    EOF
    }

    NET=0
    GPU=0
    AUDIO=0
    DOWNLOADS=0
    declare -a PROFILE_DIRS=()
    declare -a RO_FILES=()

    case "''${1:-}" in
      ""|-h|--help)
        usage
        exit 0
        ;;
      firefox)
        NET=1; GPU=1; AUDIO=1; DOWNLOADS=1
        PROFILE_DIRS=(".config/mozilla" ".cache/mozilla")
        shift
        TARGET=$(command -v firefox 2>/dev/null || echo /usr/bin/firefox)
        set -- "$TARGET" "$@"
        ;;
      chromium)
        NET=1; GPU=1; AUDIO=1; DOWNLOADS=1
        PROFILE_DIRS=(".config/chromium" ".cache/chromium")
        shift
        TARGET=$(command -v chromium 2>/dev/null || command -v chromium-browser 2>/dev/null || echo /usr/bin/chromium)
        set -- "$TARGET" "$@"
        ;;
      zathura)
        NET=0; GPU=0; AUDIO=0; DOWNLOADS=0
        shift
        for arg in "$@"; do
          if [ -e "$arg" ]; then
            RO_FILES+=("$(${coreutils}/bin/readlink -f "$arg")")
          fi
        done
        TARGET=$(command -v zathura 2>/dev/null || echo /usr/bin/zathura)
        set -- "$TARGET" "$@"
        ;;
    esac

    while [ "$#" -gt 0 ]; do
      case "$1" in
        --net) NET=1; shift ;;
        --gpu) GPU=1; shift ;;
        --audio) AUDIO=1; shift ;;
        --downloads) DOWNLOADS=1; shift ;;
        --profile)
          [ "$#" -ge 2 ] || { echo "cobalt-sandbox: --profile requires an argument" >&2; exit 2; }
          case "$2" in /*|*..*) echo "cobalt-sandbox: profile must be relative to \$HOME" >&2; exit 2 ;; esac
          PROFILE_DIRS+=("$2")
          shift 2
          ;;
        --ro-file)
          [ "$#" -ge 2 ] || { echo "cobalt-sandbox: --ro-file requires an argument" >&2; exit 2; }
          RO_FILES+=("$(${coreutils}/bin/readlink -f "$2")")
          shift 2
          ;;
        --) shift; break ;;
        -h|--help) usage; exit 0 ;;
        *) break ;;
      esac
    done

    [ "$#" -ge 1 ] || { usage >&2; exit 2; }
    PROG=$(command -v "$1" 2>/dev/null || printf '%s' "$1")
    [ -x "$PROG" ] || { echo "cobalt-sandbox: executable not found: $1" >&2; exit 127; }
    shift
    declare -a TARGET_ARGS=("$@")

    RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(${coreutils}/bin/id -u)}"
    PROXY_DIR=$(${coreutils}/bin/mktemp -d "''${RUNTIME_DIR}/cobalt-bwrap-XXXXXX")
    cleanup() {
      if [ -n "''${PROXY_PID:-}" ]; then kill "$PROXY_PID" 2>/dev/null || true; fi
      ${coreutils}/bin/rm -rf "$PROXY_DIR"
    }
    trap cleanup EXIT INT TERM

    declare -a BWRAP_ARGS=(
      --unshare-all
      --new-session
      --die-with-parent
      --proc /proc
      --dev /dev
      --tmpfs /tmp
      --tmpfs /home
      --dir "$HOME"
      --ro-bind /nix/store /nix/store
      --ro-bind-try /usr /usr
      --ro-bind-try /lib /lib
      --ro-bind-try /lib64 /lib64
      --ro-bind-try /bin /bin
      --ro-bind-try /sbin /sbin
      --ro-bind-try /etc/fonts /etc/fonts
      --ro-bind-try /etc/ssl /etc/ssl
      --ro-bind-try /etc/ca-certificates /etc/ca-certificates
      --ro-bind-try /etc/resolv.conf /etc/resolv.conf
      --ro-bind-try /etc/localtime /etc/localtime
      --ro-bind-try /run/systemd/resolve /run/systemd/resolve
      --dir "$RUNTIME_DIR"
      --ro-bind-try "$HOME/.icons" "$HOME/.icons"
      --ro-bind-try "$HOME/.local/share/icons" "$HOME/.local/share/icons"
      --ro-bind-try "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-3.0"
      --ro-bind-try "$HOME/.config/gtk-4.0" "$HOME/.config/gtk-4.0"
    )

    if [ "$NET" = 1 ]; then
      BWRAP_ARGS+=(--share-net)
    fi

    if [ "$GPU" = 1 ]; then
      # Open-source Mesa / GLVND / DRM paths only; no proprietary NVIDIA driver mounts.
      BWRAP_ARGS+=(
        --dev-bind-try /dev/dri /dev/dri
        --ro-bind-try /sys/dev/char /sys/dev/char
        --ro-bind-try /sys/devices/pci0000:00 /sys/devices/pci0000:00
        --ro-bind-try /run/opengl-driver /run/opengl-driver
        --ro-bind-try /usr/share/glvnd /usr/share/glvnd
        --ro-bind-try /usr/share/libdrm /usr/share/libdrm
        --ro-bind-try /usr/share/drirc.d /usr/share/drirc.d
        --ro-bind-try /etc/glvnd /etc/glvnd
        --ro-bind-try /etc/egl /etc/egl
      )
    fi

    if [ -n "''${WAYLAND_DISPLAY:-}" ] && [ -S "$RUNTIME_DIR/$WAYLAND_DISPLAY" ]; then
      BWRAP_ARGS+=(--ro-bind "$RUNTIME_DIR/$WAYLAND_DISPLAY" "$RUNTIME_DIR/$WAYLAND_DISPLAY")
    fi

    if [ "$AUDIO" = 1 ]; then
      BWRAP_ARGS+=(
        --ro-bind-try "$RUNTIME_DIR/pipewire-0" "$RUNTIME_DIR/pipewire-0"
        --ro-bind-try "$RUNTIME_DIR/pulse" "$RUNTIME_DIR/pulse"
      )
    fi

    if [ "$DOWNLOADS" = 1 ] && [ -d "$HOME/Downloads" ]; then
      BWRAP_ARGS+=(--bind "$HOME/Downloads" "$HOME/Downloads")
    fi

    for rel in "''${PROFILE_DIRS[@]}"; do
      ${coreutils}/bin/mkdir -p "$HOME/$rel"
      BWRAP_ARGS+=(--bind "$HOME/$rel" "$HOME/$rel")
    done

    for rop in "''${RO_FILES[@]}"; do
      BWRAP_ARGS+=(--ro-bind "$rop" "$rop")
    done

    if [ -n "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
      "$DBUS_PROXY" "$DBUS_SESSION_BUS_ADDRESS" "$PROXY_DIR/bus" \
        --filter \
        --talk=org.freedesktop.portal.Desktop \
        --own="org.mozilla.firefox.*" &
      PROXY_PID=$!
      i=0
      while [ ! -S "$PROXY_DIR/bus" ] && [ "$i" -lt 40 ]; do
        ${coreutils}/bin/sleep 0.05
        i=$((i + 1))
      done
      if [ -S "$PROXY_DIR/bus" ]; then
        BWRAP_ARGS+=(
          --bind "$PROXY_DIR/bus" "$RUNTIME_DIR/bus"
          --setenv DBUS_SESSION_BUS_ADDRESS "unix:path=$RUNTIME_DIR/bus"
        )
      fi
    fi

    # Not `exec`: the cleanup above has to run when the program ends, so this shell stays.
    rc=0
    "$BWRAP" "''${BWRAP_ARGS[@]}" -- "$PROG" "''${TARGET_ARGS[@]}" || rc=$?
    if [ "$rc" -ne 0 ] && [ "$(${coreutils}/bin/cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || echo 0)" = 1 ] \
      && [ ! -f /etc/apparmor.d/cobalt-bwrap ]; then
      echo "cobalt-sandbox: this system restricts user namespaces through AppArmor. If the error above says" >&2
      echo "  'setting up uid map: Permission denied' or similar, run (it changes host policy, read it first):" >&2
      echo "  sudo sh ${placeholder "out"}/share/cobalt-sandbox/install-apparmor.sh" >&2
    fi
    exit "$rc"
  '';
in
  stdenvNoCC.mkDerivation {
    pname = "portable-linux-bwrap";
    version = "1.0.0";

    dontUnpack = true;

    installPhase = ''
          runHook preInstall
          install -d "$out/bin" "$out/share/cobalt-sandbox"
          cat > "$out/bin/cobalt-sandbox" <<'SCRIPT_EOF'
      ${sandboxBin}
      SCRIPT_EOF
          chmod 0755 "$out/bin/cobalt-sandbox"
          substitute ${apparmorInstall} "$out/share/cobalt-sandbox/install-apparmor.sh" \
            --replace-fail '@bwrap@' '${bubblewrap}/bin/bwrap'
          chmod 0755 "$out/share/cobalt-sandbox/install-apparmor.sh"
          install -m 0755 ${apparmorUninstall} "$out/share/cobalt-sandbox/uninstall-apparmor.sh"
          runHook postInstall
    '';

    meta = {
      description = "Portable open-source-Mesa bubblewrap sandbox and targeted AppArmor helpers for Linux";
      platforms = lib.platforms.linux;
      license = lib.licenses.mit;
    };
  }
