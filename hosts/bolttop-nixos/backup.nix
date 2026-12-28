# Snapshots and backups of what must outlive a reinstall, @home, @claude and @data (./disk.nix).
# Both off by default; the switches are in ./default.nix.
#
#   host.snapshots.enable        read-only snapshots of the three, kept in @snapshots/btrbk: @home
#                                and @data hourly, @claude every 15 minutes
#   host.backupToRescue.enable   only the main install: the same snapshots are sent on to the rescue
#                                disk's pool (its @data, directory backup-main), so that disk always
#                                holds a recent copy of home, claude and data, each as its own
#                                subvolume
#
# @build (the build output, mounted over @claude's .build) is never snapshotted and never sent: it
# is a subvolume of its own, so a snapshot of @claude holds an empty .build, and it is not listed
# below. With host.buildDisk it is not in the pool at all.
#
# @games (~/Games, ./disk.nix) is in no instance either: games can be downloaded again, and their size
# and patches would fill the snapshots and the 1 TB rescue disk. What a game keeps only there
# (settings, add-ons, local saves) has no copy; a snapshot of @home holds an empty Games.
# Nor are @containers (~/.local/share/containers) and @cache (~/.cache): images and caches are made
# again. What lives only in a Podman volume has no copy either.
#
# btrbk does both: one Perl script on systemd timers that also sends and receives. Snapper only
# takes snapshots, and brings a D-Bus daemon to do it.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host;
  toRescue = cfg.backupToRescue.enable;
  # The pool's top level, where the subvolumes are plain directories: btrbk's own way to be set up
  pool = "/mnt/pool";
  rescueData = "/mnt/rescue-data";
  target = "${rescueData}/backup-main";
  mountOptions = [
    "compress=zstd"
    "noatime"
  ];

  # btrbk has one schedule per configuration, the timer's: two instances, each with its own
  # (services btrbk-btrbk and btrbk-claude, /etc/btrbk/<name>.conf). Both write to the same
  # snapshot directory and target; a snapshot carries its subvolume's name
  instance =
    {
      onCalendar,
      keepAll,
      keep,
      keepOnTarget,
      subvolumes,
    }:
    {
      inherit onCalendar;
      settings = {
        timestamp_format = "long";
        snapshot_preserve_min = keepAll;
        snapshot_preserve = keep;
        volume.${pool} = {
          snapshot_dir = "@snapshots/btrbk";
          subvolume = lib.genAttrs subvolumes (_: { });
        }
        // lib.optionalAttrs toRescue {
          inherit target;
          target_preserve_min = "no";
          target_preserve = keepOnTarget;
        };
      };
    };
in
{
  options.host = {
    snapshots.enable = lib.mkEnableOption "read-only snapshots of @home and @data (hourly) and @claude (every 15 minutes), by btrbk";
    backupToRescue.enable = lib.mkEnableOption "sending those snapshots to the rescue disk's pool (the main install only; needs host.snapshots.enable)";
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = toRescue -> cfg.install == "main";
          message = "host.backupToRescue.enable is for the main install: the rescue system is the target.";
        }
        {
          assertion = toRescue -> cfg.snapshots.enable;
          message = "host.backupToRescue.enable sends the snapshots of host.snapshots.enable: set that too.";
        }
      ];
    }

    (lib.mkIf cfg.snapshots.enable {
      fileSystems.${pool} = {
        inherit (config.fileSystems."/") device;
        fsType = "btrfs";
        options = [ "subvolid=5" ] ++ mountOptions;
      };
      # btrbk does not make its snapshot directory
      systemd.tmpfiles.settings.btrbk."/.snapshots/btrbk".d = { };

      services.btrbk.instances = {
        # Hourly: all of two days, then one a day for two weeks and one a week for a month
        btrbk = instance {
          onCalendar = "hourly";
          keepAll = "2d";
          keep = "14d 4w";
          keepOnTarget = "14d 8w 6m";
          subvolumes = [
            "@home"
            "@data"
          ]
          # The system's state, where the root does not keep it (../nixos-impermanence.nix)
          ++ lib.optional cfg.impermanence.enable "@persist";
        };
        # The agents' work changes by the minute: every 15 minutes, all of a day, then one an hour
        # for a week, one a day for two weeks and one a week for a month. Never @build, @games,
        # @containers or @cache (above)
        claude = instance {
          onCalendar = "*:0/15";
          keepAll = "1d";
          keep = "168h 14d 4w";
          keepOnTarget = "168h 14d 8w 6m";
          subvolumes = [ "@claude" ];
        };
      };
    })

    (lib.mkIf (toRescue && cfg.install == "main") {
      # The one place where the main system mounts the other disk: its @data only, by label, and
      # the boot goes on without it
      fileSystems.${rescueData} = {
        device = "/dev/disk/by-partlabel/disk-rescue-root";
        fsType = "btrfs";
        options = [
          "subvol=@data"
          "nofail"
          "x-systemd.device-timeout=10s"
        ]
        ++ mountOptions;
      };
      systemd.services = lib.genAttrs [ "btrbk-btrbk" "btrbk-claude" ] (_: {
        # Without the disk the run fails here, and nothing is written below an empty mount point
        unitConfig.RequiresMountsFor = [ rescueData ];
        # btrbk does not make the target directory either; "+": as root
        serviceConfig.ExecStartPre = [ "+${pkgs.coreutils}/bin/mkdir -p ${target}" ];
      });
    })
  ];
}
