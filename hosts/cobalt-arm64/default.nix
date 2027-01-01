# ARM64 UEFI VM host for cobalt: shares the exact hardened module set and detached-header LUKS2 +
# btrfs impermanence disk layout (`../cobalt/disko.nix`) with QEMU/UTM/virtio hardware configuration.
{
  my,
  lib,
  ...
}: {
  imports = [
    ./hardware.nix
    ../cobalt/disko.nix
    ../../modules/nixos
  ];

  # As on the x86_64 host: the host name and the time zone are the operator's choice (my/*.nix).
  networking.hostName = my.hostName;
  time.timeZone = my.user.timeZone;

  # See ../cobalt/default.nix: never switch to a configuration that still has the placeholder disks.
  # The check's text is the same for every configuration (it reads the disks from $1/etc/cobalt/disks).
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

  # Align stateVersion with the cobalt x86_64 host definition.
  system.stateVersion = "26.05";
}
