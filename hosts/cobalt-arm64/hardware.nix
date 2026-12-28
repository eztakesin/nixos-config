# Hardware profile for cobalt-arm64 (aarch64-linux UEFI VM target: QEMU / UTM / OrbStack / Ampere).
# Avoids x86/Acer hardware quirks (amd_iommu, microcode, Realtek/Mediatek firmware) and relies on
# virtio devices + open-source Mesa / llvmpipe / virgl graphics.
{
  lib,
  pkgs,
  modulesPath,
  ...
}: {
  imports = [(modulesPath + "/profiles/qemu-guest.nix")];

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";

  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
    "virtio_scsi"
    "virtio_net"
    "virtio_gpu"
    "xhci_pci"
    "uas"
    "usb_storage"
    "sd_mod"
    "sr_mod"
    "nvme"
  ];
  boot.initrd.kernelModules = ["dm-snapshot"];
  boot.kernelParams = [
    "console=ttyAMA0,115200"
    "console=tty0"
  ];

  # Virtio / Mesa open-source graphics only.
  hardware.graphics.enable = true;

  # Virtualisation VMs expose no bare-metal Bluetooth controller unless explicitly passed through.
  hardware.bluetooth.powerOnBoot = lib.mkDefault false;
}
