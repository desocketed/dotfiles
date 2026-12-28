# The laptop's side of an empty root at every boot (../nixos-impermanence.nix): the subvolumes it needs,
# beside @nix and @home of ./hardware.nix. They are made and filled once, before the first boot with
# it, by `impermanence-prepare` (~/claude/.bin). The root from before is the subvolume @, which nothing
# here mounts or changes: the boot entries from before still start it.
{ config, lib, ... }:
let
  subvolume = name: {
    inherit (config.fileSystems."/nix") device;
    fsType = "btrfs";
    options = [
      "subvol=${name}"
      "compress=zstd"
      "noatime"
    ];
  };
in
{
  config = lib.mkIf config.host.impermanence.enable {
    environment.persistence."/persist".directories = [
      # Enrolled fingerprints
      "/var/lib/fprint"
      # The state of services that run under a user of their own; systemd wants it closed
      {
        directory = "/var/lib/private";
        mode = "0700";
      }
    ];

    # ./hardware.nix names @
    fileSystems."/".options = lib.mkForce (subvolume "@root").options;
    fileSystems."/persist" = subvolume "@persist";
    fileSystems."/var/log" = subvolume "@log" // {
      neededForBoot = true;
    };
    # The swap file by itself: on the root it would be written anew, 16 GB, at every boot
    fileSystems."/swap" = subvolume "@swap";
    swapDevices = lib.mkForce [
      {
        device = "/swap/swapfile";
        size = 16 * 1024;
      }
    ];
  };
}
