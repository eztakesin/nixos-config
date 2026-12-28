# ARM64 UEFI VM host for cobalt: shares the exact hardened module set and detached-header LUKS2 +
# btrfs impermanence disk layout (`../cobalt/disko.nix`) with QEMU/UTM/virtio hardware configuration.
{...}: {
  imports = [
    ./hardware.nix
    ../cobalt/disko.nix
    ../../modules/nixos
  ];

  # Align stateVersion with the cobalt x86_64 host definition.
  system.stateVersion = "26.05";
}
