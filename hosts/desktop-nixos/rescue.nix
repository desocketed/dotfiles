# What only the rescue install has (host.install = "rescue", nixosConfigurations.desktop-rescue): it
# is the whole desktop, so the machine can be worked on from it, plus the tools to look at, copy
# and repair the other disks. Nothing here counts on the main install.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host;
  wg = cfg.rescue.wireguard;
in
{
  options.host.rescue.wireguard = {
    enable = lib.mkEnableOption "joining the owner's WireGuard hub, so the rescue system is reached from elsewhere as the installer stick is (hosts/installer)";
    address = lib.mkOption {
      type = lib.types.str;
      description = "This system's address in the hub's network (set in local.nix).";
    };
    privateKeyFile = lib.mkOption {
      # A path as a string: the key is read at run time and never copied into the store. Its own
      # key (`wg genkey`), not the stick's: the hub knows each peer by its key
      type = lib.types.strMatching "/[^$\n]+";
      default = "/etc/wireguard/hub.key";
      description = "The file with this system's own WireGuard private key, mode 600, outside the Nix store.";
    };
    hub = {
      publicKey = lib.mkOption {
        type = lib.types.str;
        description = "The hub's WireGuard public key (set in local.nix).";
      };
      endpoint = lib.mkOption {
        type = lib.types.str;
        description = "Where the hub listens, host:port (set in local.nix).";
      };
      network = lib.mkOption {
        type = lib.types.str;
        description = "The network reached through the hub (set in local.nix).";
      };
    };
  };

  config = lib.mkIf (cfg.install == "rescue") (
    lib.mkMerge [
      {
        # In systemd-boot's menu each generation's line says "rescue"; the firmware's own menu takes
        # its name from the boot entry, which INSTALL.md sets once with efibootmgr (the NixOS module
        # has no setting for it)
        system.nixos.tags = [ "rescue" ];

        environment.systemPackages = with pkgs; [
          # Copying off a failing disk, and what it says about itself
          ddrescue
          smartmontools
          nvme-cli
          hdparm
          # Filesystems and partition tables
          btrfs-progs
          dosfstools
          e2fsprogs
          testdisk
          parted
          gptfdisk
          # What is on the buses
          pciutils
          usbutils
          rsync
        ];

        # The user's choice: reading bcachefs (the failed disk had it). Out of the kernel's tree, so
        # it brings a module build with every kernel; the SystemRescue stick reads it meanwhile
        # boot.supportedFilesystems.bcachefs = true;
      }

      (lib.mkIf wg.enable {
        networking.wireguard.interfaces.wg0 = {
          ips = [ "${wg.address}/32" ];
          inherit (wg) privateKeyFile;
          peers = [
            {
              name = "hub";
              inherit (wg.hub) publicKey endpoint;
              allowedIPs = [ wg.hub.network ];
              persistentKeepalive = 25;
              # The name resolves only once there is a network: ask again until it does
              dynamicEndpointRefreshSeconds = 30;
              dynamicEndpointRefreshRestartSeconds = 5;
            }
          ];
        };
      })
    ]
  );
}
