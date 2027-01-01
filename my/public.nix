# Public, redistributable defaults injected into every NixOS + Home-Manager evaluation via specialArgs.my
# (the "my" pattern from oxalica: plain data, no module system).
#
# By default (`features.distributable = true`), this baseline is 100% clean for redistribution:
#   - neutral hostname ("cobalt"), stock free Breeze cursor, stable latest kernel (`linuxPackages_latest`),
#   - no package that may not be redistributed (`allowUnfreePredicate` admits only what nixpkgs marks
#     unfree-redistributable, in practice firmware and microcode), and VSCodium with the extensions
#     packaged in nixpkgs. Some of those are fetched from the Visual Studio Marketplace at build time.
#
# Operator-specific or personal values (real disk serials, identity, USBGuard device serials, sops recipients,
# and optional `features.distributable = false` for personal proprietary tools) belong strictly in the
# git-ignored `my/private.nix` (merged by `my/default.nix`; template: `my/example.private.nix`).
let
  # What only the global edition has: dock entries and settings of its programs (./global.nix; absent
  # from the Mainland tree).
  global =
    if builtins.pathExists ./global.nix
    then import ./global.nix
    else {
      dock = {
        browsers = [];
        messengers = [];
      };
    };
in
  {
  user = {
    username = "operator";
    fullName = "Operator";
    email = "operator@example.invalid";
    gpgFingerprint = ""; # set in my/private.nix
    timeZone = "UTC";
  };
  # Secondary local account (see https://nixos.ssf.network/architecture/overview/). Placeholder here.
  secondary = {
    username = "guest";
    fullName = "Guest";
    timeZone = "UTC";
  };
  # Neutral default hostname. Override in my/private.nix if desired.
  hostName = "cobalt";
  # Block devices for disko, by stable /dev/disk/by-id/ path. Real serials live in my/private.nix.
  # The placeholders are deliberately invalid so disko can never format the wrong disk by accident.
  disks = {
    usb = "/dev/disk/by-id/REPLACE-ME-usb";
    nvme = "/dev/disk/by-id/REPLACE-ME-nvme";
  };
  locale = {
    default = "en_US.UTF-8";
    extra = [
      "zh_CN.UTF-8/UTF-8"
      "ja_JP.UTF-8/UTF-8"
    ];
  };
  # Further fcitx5 input-method addons, as nixpkgs attribute paths (e.g. "fcitx5-chewing").
  inputMethods.extraAddons = [];
  # fcitx5 input methods to add after the public ones (rime, mozc, keyboard-us-altgr-intl).
  inputMethods.extraItems = [];
  # Extra USBGuard rules for your own USB devices (sticks, a card reader, a second YubiKey); set in my/private.nix.
  # https://usbguard.github.io/documentation/rule-language.html
  usbguard.rules = "";
  # Self-hosted binary cache (attic/harmonia). Empty = cache.nixos.org only.
  cache = {
    url = "";
    publicKey = "";
  };
  # false: no age key in clear on the machine (modules/nixos/secrets.nix). The login passwords are then files on
  # the encrypted disk. First make those files, then switch (modules/nixos/users.nix). The installer still
  # works with the key, so set this after the first login, in my/private.nix.
  hostKey = true;
  # Personal sops age recipients (PUBLIC keys only) for ~/secrets/.sops.yaml (home/modules/sops.nix).
  # Keep separate from `.sops.yaml` so personal secrets are NEVER encrypted to the unattended host key.
  sops.personalRecipients = [];
  # Catppuccin flavour and accent for the login screen and the fcitx5 candidate window.
  look = {
    flavor = "latte";
    accent = "blue";
  };
  # Opt-in features (https://nixos.ssf.network/reference/packages/):
  #   - distributable = true (default): enforces redistributable-only licences, stable kernel, stock cursor,
  #     no proprietary IDEs/CLIs, and OpenVSX/nixpkgs VSCodium extensions only.
  #   - interviewBrowser = false (default in distributable baseline): drops unfree Google Chrome.
  #   - mainland = false (default): true in `my/editions/dist-cn.nix`, and forced on in a source tree
  #     without `my/global.nix` (the Mainland tree), where the global-only modules do not exist either.
  #   - zoom, java, julia, foundry, azure: opt-in per-feature switches.
  features = {
    distributable = true;
    interviewBrowser = false;
    mainland = false;
  };
  # KDE Plasma personalisation (https://nixos.ssf.network/reference/personalisation/).
  desktop = {
    lookAndFeel = "Itchy";
    colorScheme = "Itchy";
    plasmaStyle = "Itchy";
    windowDecoration = {
      library = "org.kde.kwin.aurorae";
      theme = "__aurorae__svg__Itchy";
    };
    iconTheme = "Zafiro-icons-Light"; # or "Zafiro-icons-Dark", "breeze", "breeze-dark"
    cursor = {
      theme = "breeze_cursors"; # stock redistributable theme; set "macOS-TransFlag" in my/private.nix for personal builds
      size = 24;
      fill = "#93E4F3";
      outline = "#FFCCDA";
    };
    # Desktop and lock-screen wallpaper (authored by project owner with Midjourney; redistributable).
    wallpaper = {
      url = "https://raw.githubusercontent.com/eztakesin/nix-darwin-kickstarter/14d9f68d5208924a296f162db197bc59a02dbf1b/macbook/dotfiles/wallpapers/wallpaper.png";
      hash = "sha256-I7MVmq46VeJ/6M2x8jUQt3tfnQtbz2ZbTh+GkoyPN9U=";
    };
    scale = 1.25;
    clock = {
      format = "24h";
      seconds = true;
      date = "longDate";
      lockScreen = "HH:mm:ss";
    };
    formats = {
      LC_TIME = "C.UTF-8";
      LC_MEASUREMENT = "C.UTF-8";
      LC_PAPER = "C.UTF-8";
    };
    keepAwakeOnAC = true;
    autoLock = false;
    restoreSession = false;
    tileGap = 0;
    floatingApps = [
      "org.kde.spectacle"
      "spectacle"
      "xdg-desktop-portal-kde"
      "org.freedesktop.impl.portal.desktop.kde"
      "pinentry-qt"
      "org.kde.kcalc"
    ];
    globalMenu = true;
    shakeCursor = false;
    appDesktops = [];
    dock =
      [
        "org.kde.dolphin.desktop"
        "firefox.desktop"
      ]
      ++ global.dock.browsers
      ++ [
        "kitty.desktop"
        "thunderbird.desktop"
        "codium.desktop"
      ]
      ++ global.dock.messengers
      ++ [
        "fedistar.desktop" # the Fediverse client since 2026-11-13 (home/modules/packages.nix); Tokodon is gone
        "systemsettings.desktop"
      ];
    # Dock entries that depend on a feature switch (home/modules/plasma.nix); only ./global.nix has any.
    dockOptional = global.dock.optional or [];
  };
  }
  // (global.settings or {})
