# The laptop's system disk as it is laid out today, written for disko so that it can be rebuilt
# from scratch (./REINSTALL.md). It only describes: disko.enableConfig is off, so the running
# system keeps mounting what ./hardware.nix names, by UUID.
{ config, lib, ... }:
let
  # THE DISK THAT A REINSTALL WIPES. Set host.disk in ./local.nix (it holds a serial number)
  disk = config.host.disk;

  # 1 GB, as installed. A reinstall is the moment for 4G (REINSTALL.md)
  espSize = "1G";

  # The options default.nix gives the running system's mounts: keep the two alike
  subvolume = mountpoint: {
    inherit mountpoint;
    mountOptions = [
      "compress=zstd"
      "noatime"
    ];
  };
in
{
  options.host.disk = lib.mkOption {
    type = lib.types.strMatching "/dev/disk/by-id/.+";
    default = "/dev/disk/by-id/nvme-CHANGE-ME";
    description = "The system disk, by id; a reinstall wipes it (set in local.nix).";
  };

  config = {
    disko.enableConfig = false;

    disko.devices.disk.main = {
      type = "disk";
      device = disk;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = espSize;
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [
                "fmask=0077"
                "dmask=0077"
              ];
            };
          };
          root = {
            size = "100%";
            content = {
              type = "btrfs";
              extraArgs = [ "-f" ];
              subvolumes = {
                "@root" = subvolume "/";
                "@nix" = subvolume "/nix";
                "@home" = subvolume "/home";
                # ./impermanence.nix
                "@persist" = subvolume "/persist";
                "@log" = subvolume "/var/log";
                "@swap" = subvolume "/swap";
              };
            };
          };
        };
      };
    };
  };
}
