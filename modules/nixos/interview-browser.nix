# A Google Chrome for video interviews (my.features.interviewBrowser; my/public.nix sets it to false, because
# Google Chrome may not be redistributed: switch it on in my/private.nix together with distributable = false). Native
# nixpkgs google-chrome, not a Flatpak: camera (/dev/video*, the internal webcam is admitted by USBGuard as present at
# boot), microphone (PipeWire's Pulse socket) and screen sharing (xdg-desktop-portal-kde + PipeWire on Wayland) all
# work without per-app overrides. It is a separate browser from the second Chrome the global edition can install
# as a Flatpak, which keeps no camera and no microphone.
#
# Every Google Chrome reads its policies from /etc/opt/chrome/policies, and that other Chrome's policy file there
# (two extensions allowed, every other one blocked, no sign-in) would apply to this browser
# too. The launcher runs Chrome inside a strict WHITELIST bubblewrap sandbox (same principle as pkgs/bwrap-app.nix,
# never `--dev-bind / /` with ad-hoc blacklist masks):
#   - Read-only /nix/store, /run/current-system/sw, /run/opengl-driver, /run/systemd/resolve, /run/nscd.
#   - Minimal /etc whitelist (DNS, TLS certs, fonts, XDG, timezone, machine-id, passwd/group) + /etc/opt/chrome
#     replaced by this browser's own managed interview policy.
#   - Empty tmpfs $HOME with a fresh disposable Chrome profile per launch (nothing in real $HOME is visible;
#     all browser state disappears when the window exits).
#   - Only the individual sockets required for video interviews: Wayland display, PipeWire PulseAudio (mic/speaker),
#     PipeWire native (screen capture stream), and a filtered D-Bus proxy talking ONLY to xdg-desktop-portal.
#   - GPU (/dev/dri) and webcam (/dev/video*, /dev/media*) bound explicitly; SSH/GPG/sops env vars unset.
#
# Policies: https://chromeenterprise.google/policies/ (all of these equal Chrome's defaults; they are pinned so a later
# policy file cannot turn them off). Check them at chrome://policy.
{
  pkgs,
  lib,
  my,
  ...
}:
let
  enabled = (my.features or { }).interviewBrowser or true;

  chrome = pkgs.google-chrome;

  policyRoot = pkgs.writeTextDir "policies/managed/interview.json" (
    builtins.toJSON {
      VideoCaptureAllowed = true; # camera
      AudioCaptureAllowed = true; # microphone
      ScreenCaptureAllowed = true; # screen sharing (getDisplayMedia, through the desktop portal)
      DefaultJavaScriptJitSetting = 1; # V8's JIT allowed on every site
      WebRtcIPHandling = "default"; # WebRTC on, every network path allowed (calls connect directly when they can)
      MetricsReportingEnabled = false;
    }
  );

  launcher = pkgs.writeShellScript "google-chrome-interview" ''
    set -euo pipefail
    orig_path=''${PATH:-}
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
    : "''${HOME:?HOME is not set}"
    uid=$(id -u)
    rt="''${XDG_RUNTIME_DIR:-/run/user/$uid}"

    args=(
      --unshare-all
      --share-net
      --die-with-parent
      --new-session
      --dev /dev
      --tmpfs /dev/shm
      --proc /proc
      --tmpfs /tmp
      --ro-bind /nix/store /nix/store
      --ro-bind-try /run/current-system/sw /run/current-system/sw
      --ro-bind-try /run/opengl-driver /run/opengl-driver
      --ro-bind-try /run/systemd/resolve /run/systemd/resolve
      --ro-bind-try /run/nscd /run/nscd
      --ro-bind ${policyRoot} /etc/opt/chrome
      --ro-bind /sys /sys
      --dev-bind-try /dev/dri /dev/dri
      --tmpfs /home
      --dir "$HOME"
      --perms 0700 --dir /tmp/runtime
      --setenv XDG_RUNTIME_DIR /tmp/runtime
      --setenv PATH "$orig_path"
      --unsetenv DBUS_SESSION_BUS_ADDRESS
      --unsetenv DISPLAY
      --unsetenv XAUTHORITY
      --unsetenv SSH_AUTH_SOCK
      --unsetenv GPG_TTY
      --unsetenv SOPS_AGE_KEY_FILE
    )

    # Bind only the minimal /etc files needed for DNS, TLS certs, fonts, and locale.
    # Resolve NixOS /etc/static symlinks with `readlink -f` so /etc/static itself
    # does not need to be exposed inside the sandbox.
    ro_etc() {
      local p="$1" real
      if [ -e "$p" ]; then
        real=$(readlink -f "$p")
        args+=(--ro-bind "$real" "$p")
      fi
    }
    for p in \
      /etc/resolv.conf \
      /etc/hosts \
      /etc/nsswitch.conf \
      /etc/gai.conf \
      /etc/services \
      /etc/protocols \
      /etc/localtime \
      /etc/machine-id \
      /etc/passwd \
      /etc/group \
      /etc/ssl/certs/ca-certificates.crt \
      /etc/ssl/certs/ca-bundle.crt \
      /etc/pki/tls/certs/ca-bundle.crt \
      /etc/fonts \
      /etc/xdg; do
      ro_etc "$p"
    done

    # Bind video capture devices explicitly for live interview webcam access.
    for dev in /dev/video* /dev/media*; do
      if [ -e "$dev" ]; then
        args+=(--dev-bind "$dev" "$dev")
      fi
    done

    # Wayland socket only (no X11 DISPLAY / XAUTHORITY).
    if [ -n "''${WAYLAND_DISPLAY:-}" ]; then
      case "$WAYLAND_DISPLAY" in
        /*) sock=$WAYLAND_DISPLAY ;;
        *) sock=$rt/$WAYLAND_DISPLAY ;;
      esac
      if [ -S "$sock" ]; then
        args+=(--ro-bind "$sock" /tmp/runtime/wayland-0 --setenv WAYLAND_DISPLAY wayland-0)
      fi
    fi

    # Audio (PipeWire PulseAudio socket for mic/speaker) + PipeWire native socket (for screen capture).
    if [ -S "$rt/pulse/native" ]; then
      args+=(--ro-bind "$rt/pulse/native" /tmp/runtime/pulse/native --setenv PULSE_SERVER unix:/tmp/runtime/pulse/native)
    fi
    if [ -S "$rt/pipewire-0" ]; then
      args+=(--ro-bind "$rt/pipewire-0" /tmp/runtime/pipewire-0)
    fi

    # Filtered session D-Bus proxy: expose ONLY the desktop portal (for screen sharing
    # and file chooser) and notifications; hide KWallet, SecretService, systemd, etc.
    if [ -n "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
      bus_dir=$(mktemp -d "$rt/interview-chrome-bus.XXXXXX")
      exec {bus_sync}< <(
        ${lib.getExe pkgs.xdg-dbus-proxy} "$DBUS_SESSION_BUS_ADDRESS" "$bus_dir/bus" --filter \
          --talk=org.freedesktop.portal.Desktop \
          --talk=org.freedesktop.Notifications \
          --fd=1
        rm -rf -- "$bus_dir"
      )
      if read -r -n 1 -u "$bus_sync" _; then
        args+=(--sync-fd "$bus_sync" --ro-bind "$bus_dir/bus" /tmp/runtime/bus)
        args+=(--setenv DBUS_SESSION_BUS_ADDRESS unix:path=/tmp/runtime/bus)
        args+=(--setenv GIO_USE_PORTALS 1)
      else
        echo "google-chrome-interview: D-Bus proxy failed to start; screen sharing portal unavailable" >&2
      fi
    fi

    exec ${lib.getExe pkgs.bubblewrap} "''${args[@]}" \
      -- ${chrome}/bin/google-chrome-stable \
      --user-data-dir="$HOME/.config/google-chrome" \
      --no-first-run \
      "$@"
  '';

  # The package with its launcher swapped: bin/google-chrome{,-stable} and the menu entries start Chrome through it.
  interviewChrome = pkgs.symlinkJoin {
    name = "google-chrome-interview-${chrome.version}";
    paths = [ chrome ];
    postBuild = ''
      rm $out/bin/google-chrome-stable $out/bin/google-chrome
      ln -s ${launcher} $out/bin/google-chrome-stable
      ln -s google-chrome-stable $out/bin/google-chrome
      for f in $out/share/applications/*.desktop; do
        target=$(readlink -f "$f")
        rm "$f"
        sed "s|${chrome}/bin/google-chrome-stable|$out/bin/google-chrome-stable|g" "$target" > "$f"
      done
    '';
    inherit (chrome) meta;
  };
in
lib.mkIf enabled {
  environment.systemPackages = [ interviewChrome ];

  # The mount point for the launcher's bind mount: /etc/opt/chrome has to exist on the host, also when the other
  # user of the directory (a Flatpak Chrome of the global edition) is off. Chrome itself never reads this file.
  environment.etc."opt/chrome/README.interview-browser".text = ''
    Policies for Google Chrome. A Chrome installed as a Flatpak reads policies/managed/ here; the interview Chrome
    sees its own policies mounted over this directory instead (modules/nixos/interview-browser.nix).
  '';
}
