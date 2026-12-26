# The desktop's hardware (ASRock X570 Taichi, AM4). Compared on 2026-12-25 with what the machine
# itself generates, and the same: kernel modules, platform, microcode; no disks, no serials. So an
# install need not write it again, and the checkout on the desktop stays without local changes.
# To compare after a hardware change (filesystems are ./disk.nix's):
#   nixos-generate-config --no-filesystems --show-hardware-config
{
  config,
  lib,
  modulesPath,
  ...
}:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-amd" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
