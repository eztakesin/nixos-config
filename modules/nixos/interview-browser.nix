# A Google Chrome for video interviews (on by default; my.features.interviewBrowser = false drops it). Native
# nixpkgs google-chrome, not a Flatpak: camera (/dev/video*, the internal webcam is admitted by USBGuard as present at
# boot), microphone (PipeWire's Pulse socket) and screen sharing (xdg-desktop-portal-kde + PipeWire on Wayland) all
# work without per-app overrides. It is a separate browser from the wallet's Chrome (wallet-browser.nix), which keeps
# no camera and no microphone.
#
# Every Google Chrome reads its policies from /etc/opt/chrome/policies, and the wallet's policy file there
# (wallet-browser.json: only Rabby/Phantom, every other extension blocked, no sign-in) would apply to this browser
# too. So the launcher starts Chrome in a mount namespace (bubblewrap) that is the host's root unchanged except for
# /etc/opt/chrome, replaced by this browser's own policies. That is no sandbox, only a different view of one
# directory; Chrome's own sandbox (user namespaces) runs inside it as usual.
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
    exec ${lib.getExe pkgs.bubblewrap} \
      --dev-bind / / \
      --ro-bind ${policyRoot} /etc/opt/chrome \
      -- ${chrome}/bin/google-chrome-stable "$@"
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

  # The mount point for the launcher's bind mount: /etc/opt/chrome has to exist on the host, also when the wallet's
  # Chrome (the other user of the directory) is off. Chrome itself never reads this file.
  environment.etc."opt/chrome/README.interview-browser".text = ''
    Policies for Google Chrome. The wallet's Chrome (Flatpak) reads policies/managed/ here; the interview Chrome
    sees its own policies mounted over this directory instead (modules/nixos/interview-browser.nix).
  '';
}
