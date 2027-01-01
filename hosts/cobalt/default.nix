# Host: cobalt — Acer Aspire 3 A315-24P-R70F (chassis N23C3).
#   Ryzen 3 7320U (Zen2 "Mendocino") · Radeon 610M (RDNA2) · 16 GB LPDDR5 soldered
#   Wi-Fi/BT: MediaTek MT7902 (in-tree driver since Linux 7.1, see hardware.nix).
# Storage/crypto/boot model: https://nixos.ssf.network/architecture/overview/
{ inputs, my, lib, pkgs, ... }:
{
  imports = [
    ./hardware.nix # nixos-hardware common-* + firmware + device quirks
    ./disko.nix # declarative partition / LUKS2 / LVM / btrfs layout
    ../../modules/nixos # the shared hardened module set
  ];

  # Kernel: owned by modules/nixos/hardening/kernel.nix — a stock, cache-served one: `linuxPackages_latest`
  # in the redistributable editions, `linuxPackages_testing` with `distributable = false` (the MT7902 driver
  # is in-tree since Linux 7.1, so both have it). A self-compiled hardened kernel is defined there but not
  # used until an x86_64 builder and a binary cache exist.

  # The hostname is the operator's choice (my/default.nix); it need not match the `cobalt` codename.
  networking.hostName = my.hostName;

  time.timeZone = my.user.timeZone;

  # The public defaults name disks that do not exist (my/public.nix: REPLACE-ME). A system built with
  # them is fine inside an installer image, but switching to it on an installed machine would give the
  # initrd a crypttab for a device that is not there, and the next boot would wait for it forever. This
  # happens more easily than it sounds: `git init` in the configuration directory hides the git-ignored
  # my/private.nix from the flake, and the editions named *-dist never read it. Refuse the switch.
  #
  # The check reads the disks from a file of the configuration it is asked to activate ($1), so its own
  # text is the same for every configuration. That matters: NixOS builds these fragments with shellcheck,
  # and the installer rebuilds the system offline for the buyer's disks. A check whose text changed with
  # the disks would have to be rebuilt there too, and the image carries no shellcheck (an end-to-end
  # install in a virtual machine failed on exactly that).
  environment.etc."cobalt/disks".text = "${my.disks.usb}\n${my.disks.nvme}\n";
  system.preSwitchChecks.cobaltPlaceholderDisks = ''
    disks="''${1:-}/etc/cobalt/disks"
    if [ -r "$disks" ]; then
      while IFS= read -r line; do
        case "$line" in
          *REPLACE-ME*)
            echo "cobalt: this configuration still has the placeholder disks of my/public.nix."
            echo "  Rebuild your own host with the path: form, so my/private.nix is read:"
            echo "    sudo nixos-rebuild switch --flake path:/persist/etc/cobalt/config#<host>"
            exit 1
            ;;
        esac
      done < "$disks"
    fi
  '';

  # The NixOS release whose stateful defaults this host was built against. Do NOT bump casually.
  system.stateVersion = "26.05";
}
