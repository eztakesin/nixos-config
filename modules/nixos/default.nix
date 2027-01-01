# Aggregator for the host-independent, hardened NixOS module set. Each module is small, heavily commented,
# and cites its sources inline.
{lib, ...}: {
  imports =
    [
      ./nix-settings.nix
      ./boot-crypto.nix # lanzaboote + systemd stage-1 + FIDO2 surroundings (LUKS device comes from disko)
      ./impermanence.nix # btrfs root rollback + /persist allowlist
      ./secrets.nix # sops-nix
      ./hardening/kernel.nix # stock cached kernel (latest; testing if distributable = false); hardened self-build defined + runtime hardening
      ./hardening/network.nix # NM+iwd, MAC/IPv6 privacy, resolved, nftables
      ./hardening/permissions.nix # sudo-rs, umask, fs.protected_*, no sshd, no default packages
      ./hardening/peripherals.nix # USBGuard, Bluetooth kept+tightened, IOMMU, unused modules, fwupd
      ./hardening/sandbox.nix # AppArmor, Flatpak + portals, bubblewrap
      ./hardening/services.nix # systemd sandboxing for services with weak upstream units
      ./users.nix # operator + secondary account, sops password hashes
      ./homed.nix # opt-in (my.features.homed): the operator's home as a systemd-homed LUKS image
      ./desktop-kde.nix # Plasma 6 Wayland, SDDM, PipeWire (+ BT codecs)
      ./locale-fonts.nix # locales, CJK fonts, fcitx5
      ./console.nix # kmscon on the text consoles: Chinese and Japanese are readable there
      ./base-packages.nix # uutils ahead of GNU coreutils, base tools
      ./yubikey.nix # pcscd, ykman, age-plugin-yubikey
      ./key-stick.nix # sync-key-stick: a spare key stick from the one in use
      ./home.nix # Home-Manager wiring for the operator
      ./interview-browser.nix # my.features.interviewBrowser (off in the public defaults): Chrome with camera, mic, screen sharing
      # supply-chain settings (signatures, trusted users, substituters) live in nix-settings.nix
    ]
    # The global edition's own modules, in one file that the Mainland source tree does not have.
    ++ lib.optional (builtins.pathExists ./global-edition.nix) ./global-edition.nix;
}
