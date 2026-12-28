# Template of my/private.nix. Copy it (`cp my/example.private.nix my/private.nix`) and fill in your own values.
# private.nix is git-ignored and merged over my/public.nix key by key via my/default.nix, so whatever you leave
# out keeps its clean open-source default. Real names, disk serials, keys and device serial numbers go into
# private.nix only: never into this file or my/public.nix. Build from a path reference so private.nix is seen:
#   sudo nixos-rebuild switch --flake path:.#cobalt
# Docs: https://nixos.ssf.network/reference/personalisation/ (the desktop) and the install runbook (the rest).
{
  # Optional custom hostname (public default is "cobalt").
  # hostName = "my-laptop";

  # Your account. gpgFingerprint: your signing key (gpg --list-secret-keys --keyid-format long).
  user = {
    username = "alice";
    fullName = "Alice";
    email = "alice@example.org";
    gpgFingerprint = "";
    timeZone = "UTC"; # e.g. "Asia/Tokyo" or "Europe/Berlin" (timedatectl list-timezones)
  };

  # The second local account.
  secondary = {
    username = "bob";
    fullName = "Bob";
    timeZone = "UTC";
  };

  # Disks by stable id (ls -l /dev/disk/by-id/): the key stick and the internal SSD. The REPLACE-ME values
  # cannot match a real disk, so nothing is formatted until you set them.
  disks = {
    usb = "/dev/disk/by-id/REPLACE-ME-usb"; # e.g. "/dev/disk/by-id/usb-Vendor_Model_<serial>-0:0"
    nvme = "/dev/disk/by-id/REPLACE-ME-nvme"; # e.g. "/dev/disk/by-id/nvme-Vendor_Model_<serial>"
  };

  # The default locale and further ones, as glibc entries.
  locale = {
    default = "en_US.UTF-8";
    extra = [
      "zh_CN.UTF-8/UTF-8"
      "ja_JP.UTF-8/UTF-8"
    ];
  };

  # Further input methods: the addon's nixpkgs attribute and its name in fcitx5.
  # inputMethods = {
  #   extraAddons = [ "fcitx5-chewing" ];
  #   extraItems = [ "chewing" ];
  # };

  # Your own USB devices, one line each from `sudo usbguard generate-policy` (keep id, serial, name and
  # with-interface; delete hash, parent-hash and with-connect-type).
  # usbguard.rules = ''
  #   allow id 0bda:0129 serial "000000000001" name "USB2.0-CRW" with-interface ff:06:50
  # '';

  # A self-hosted binary cache; empty means cache.nixos.org only.
  # cache = {
  #   url = "https://cache.example.org";
  #   publicKey = "cache.example.org-1:<public key>";
  # };

  # Personal sops age recipients (PUBLIC keys only) for ~/secrets/.sops.yaml (home/modules/sops.nix).
  # Include ONLY your YubiKey PIV age key (with --touch-policy always) and offline paper backup key;
  # NEVER add the unattended host key (`cobalt`) here.
  # sops.personalRecipients = [
  #   "age1yubikey1..."
  #   "age1..."
  # ];

  # KDE Plasma, for your account: set only what you change. Every key and its default is in my/public.nix.
  desktop = {
    # Plasma's own Breeze instead of the Itchy theme:
    # lookAndFeel = "org.kde.breeze.desktop";
    # colorScheme = "BreezeLight";
    # plasmaStyle = "default";
    # windowDecoration = { library = "org.kde.breeze"; theme = "Breeze"; };

    # iconTheme = "Zafiro-icons-Dark";

    # Personal build cursor override (requires `features.distributable = false;` below because apple_cursor is unfree):
    # cursor.theme = "macOS-TransFlag";
    # cursor = { theme = "macOS-TransFlag"; fill = "#5BCEFA"; outline = "#F5A9B8"; size = 32; };

    # A picture next to this file (my/wallpaper.png, git-ignored), an absolute path, or a download:
    # wallpaper = ./wallpaper.png;
    # wallpaper = { url = "https://example.org/picture.png"; hash = "sha256-…"; };

    # scale = 1.5; # or null: leave the scale to KDE
    # clock = { format = "12h"; seconds = false; date = "shortDate"; lockScreen = "h:mm AP"; };
    # keepAwakeOnAC = false;
    # autoLock = 10;
    # restoreSession = true;
    # shakeCursor = true;
    # tileGap = 8;
  };

  # Catppuccin flavour of the login screen and the fcitx5 candidate window:
  # look = { flavor = "mocha"; accent = "mauve"; };

  # Opt-in features (https://nixos.ssf.network/reference/packages/):
  # Public default is `distributable = true` (zero non-redistributable packages). Set `distributable = false`
  # ONLY on your own personal machine if you want personal proprietary apps (Cursor, Claude Code, Chrome, etc.):
  # features = {
  #   distributable = false;
  #   interviewBrowser = true;
  #   walletBrowser = true;
  # };
}
