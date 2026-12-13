# Desktop: KDE Plasma 6 on Wayland with SDDM. Wayland gives per-app input/screen
# isolation that X11 lacks; portals (xdg-desktop-portal-kde) provide the consent prompts used by Flatpak
# apps (hardening/sandbox.nix). Audio via PipeWire with Bluetooth codecs for the headphones.
{ pkgs, lib, my, mypkgs, ... }:
let
  flavor = my.look.flavor or "latte";
  accent = my.look.accent or "blue";
  wallpaper = "${pkgs.nixos-artwork.wallpapers."catppuccin-${flavor}"}/share/wallpapers/catppuccin-${flavor}/contents/images/nixos-wallpaper-catppuccin-${flavor}.png";
  # The cursor in the operator's colours (my.desktop in my/default.nix and my/private.nix).
  d = my.desktop;
  cursor = mypkgs.cursor-macos-transflag.override {
    cursorFill = d.cursor.fill;
    cursorOutline = d.cursor.outline;
  };
in
{
  services.desktopManager.plasma6.enable = true;
  services.displayManager = {
    sddm = {
      enable = true;
      wayland.enable = true;
      wayland.compositor = "kwin";
      # Login screen: Catppuccin, with a typed user name and a password and no list of accounts, so the screen
      # does not show which accounts exist. The theme has no user list at all (its UserField is a text field,
      # catppuccin/sddm templates/Components/UserField.tera); with RememberLastUser off that field starts empty
      # instead of holding the last name.
      theme = "catppuccin-${flavor}-${accent}";
      settings.Users.RememberLastUser = false;
      # The desktop's cursor here too (pkgs/cursor-macos-transflag.nix).
      settings.Theme = {
        CursorTheme = d.cursor.theme;
        CursorSize = d.cursor.size;
      };
    };
    defaultSession = "plasma";
  };

  environment.systemPackages = [
    # amixer/alsamixer/alsactl, to look at the codec's own switches (`alsamixer`, F6 picks the card, F5 shows all).
    pkgs.alsa-utils
    # The desktop's look (home/modules/plasma.nix): the Itchy global theme, the Zafiro icons and the cursor.
    mypkgs.itchy-kde-theme
    pkgs.zafiro-icons
    cursor
    ((pkgs.catppuccin-sddm.override {
      inherit flavor accent;
      font = "Noto Sans";
      fontSize = "11";
      background = wallpaper; # the same NixOS Catppuccin wallpaper as the desktop (home/modules/plasma.nix)
      loginBackground = true;
    }).overrideAttrs (old: {
      # Two patches to the generated QML, after a VM test in which a typed name went into the password field
      # (the theme focuses the password, which suits a remembered name): the focus starts in the name field
      # while no name is remembered (RememberLastUser is off), and Return in the name field moves on to the
      # password, as on the macOS login window (the theme handles Return only in the password field).
      postInstall = (old.postInstall or "") + ''
        c=$out/share/sddm/themes/catppuccin-${flavor}-${accent}/Components
        substituteInPlace $c/PasswordField.qml --replace-fail 'focus: true' 'focus: userModel.lastUser != ""'
        substituteInPlace $c/UserField.qml --replace-fail 'selectByMouse: true' 'selectByMouse: true
          focus: userModel.lastUser == ""'
        substituteInPlace $c/LoginPanel.qml --replace-fail 'id: userField' 'id: userField
              onAccepted: passwordField.forceActiveFocus()'
      '';
    }))
  ];

  # Chromium/Electron apps on native Wayland.
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  # Trim defaults we do not need.
  environment.plasma6.excludePackages = with pkgs.kdePackages; [
    elisa
    khelpcenter
    plasma-workspace-wallpapers # 255 MB of stock wallpapers
    # NOTE: plasma-systemmonitor / ksystemstats / libksysguard are in the module's REQUIRED list, so they
    # cannot be excluded here (QtWebEngine, 466 MB, stays); btop is the preferred monitor anyway.
  ];

  # Audio
  # The A315-24P's speakers sit on the HDA codec and its digital microphone on the ACP; alsa-ucm-conf joins the two
  # into one card (ucm2/HDA/HDA.conf, the "Play HiFi quality Music" profile). That UCM leaves part of the codec setup
  # to its BootSequence (ucm2/HDA/init.conf: Master Playback Switch on, Auto-Mute Mode off), which only alsactl runs
  # at boot — and without ALSA persistence nothing runs alsactl here, so the hardware Master stayed muted while
  # Plasma showed the speaker at 40 %. With persistence, udev runs `alsactl restore` for every card; with no saved
  # state yet it falls back to `alsactl init`, which unmutes Master and the speaker. The state is saved at shutdown
  # and kept in /persist (impermanence.nix).
  hardware.alsa.enablePersistence = true;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    wireplumber = {
      enable = true;
      # Bluetooth: better codecs + hardware volume for Bluetooth headphones; unsupported codecs are ignored.
      extraConfig."10-bluez" = {
        "monitor.bluez.properties" = {
          "bluez5.enable-sbc-xq" = true;
          "bluez5.enable-msbc" = true;
          "bluez5.enable-hw-volume" = true;
          "bluez5.codecs" = [
            "sbc"
            "sbc_xq"
            "aac"
            "ldac"
            "aptx"
            "aptx_hd"
          ];
        };
      };
      # Fallback if the speakers stay silent (my.audio.ucm = false): no UCM, so the codec gets PipeWire's classic
      # "Analog Stereo" profiles, whose mixer paths drive Master/Speaker/Auto-Mute themselves. The digital microphone
      # then shows up as a card of its own (the ACP) instead of inside the speakers' card.
      extraConfig."50-no-ucm" = lib.mkIf (!(my.audio.ucm or true)) {
        "monitor.alsa.rules" = [
          {
            matches = [ { "device.name" = "~alsa_card.*"; } ];
            actions.update-props."api.alsa.use-ucm" = false;
          }
        ];
      };
    };
  };

  # No network service discovery from the desktop (mDNS is also off in resolved).
  services.avahi.enable = false;

  # Location service off. Plasma enables geoclue (nixpkgs plasma6.nix, mkDefault); whenever an app asks for
  # the location it sends the Wi-Fi networks around the laptop (their BSSIDs) to an online lookup service
  # (beacondb.net). Night Color then needs a manual location or fixed times.
  services.geoclue2.enable = false;
  services.printing.enable = false; # enable per-need

  # The Plasma module enables speech-dispatcher (screen-reader TTS). It pulls espeak-ng + mbrola + ~650 MB of
  # mbrola voices into the closure. Off here (data minimization, closure size); set true if a screen reader
  # is needed.
  services.speechd.enable = lib.mkForce false;

  # The Plasma module also enables KDE PIM (Akonadi + a MariaDB server, ~400 MB). Mail/calendar here is
  # Thunderbird, so the suite — and the database server — are dropped.
  programs.kde-pim.enable = lib.mkForce false;
}
