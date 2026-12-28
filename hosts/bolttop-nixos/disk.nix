# The disk of this install, laid out by disko: an EFI system partition, the rest btrfs. Each of the
# machine's two installs (host.install, ./default.nix) names one disk only and never the other's:
#
#   main     the Samsung 990 PRO 4 TB   disko disk "main"     labels disk-main-ESP, disk-main-root
#   rescue   the Sabrent Rocket 1 TB    disko disk "rescue"   labels disk-rescue-ESP, disk-rescue-root
#
# The partition labels come from the disko disk's name, and the installed system mounts by them: the
# two installs can sit in the machine together and neither formats or mounts the other's (the one
# exception is ./backup.nix, off by default: the main system then mounts the rescue pool's @data).
#
# One btrfs pool per disk. @home, @claude and @data hold what must outlive a reinstall: disko's
# destroy and format are for the FIRST install on a disk only, a later reinstall renews @root alone
# (./reinstall-keep-data.sh, INSTALL.md).
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.host;
  rescue = cfg.install == "rescue";

  user = config.users.users.${cfg.user};
  # Spelled out, not user.home: the disk declaration cannot read users.users (disko's own
  # definitions depend on the mount points: infinite recursion). An assertion below holds the two
  # together
  home = "/home/${cfg.user}";
  # The user's agent workspace (bare repositories, worktrees, notes, service state) and the build
  # output inside it, at the path every tool already writes to
  claude = "${home}/claude";
  build = "${claude}/.build";
  games = "${home}/Games";
  containers = "${home}/.local/share/containers";
  cache = "${home}/.cache";

  subvolume = mountpoint: {
    inherit mountpoint;
    mountOptions = [
      "compress=zstd"
      "noatime"
    ];
  };
  btrfs = {
    type = "btrfs";
    extraArgs = [ "-f" ];
    subvolumes = {
      "@root" = subvolume "/";
      "@home" = subvolume "/home";
      # The most important directory of the machine, by itself: it outlives a reinstall as @home
      # does, is snapshotted more often and sent to the rescue disk as one unit (./backup.nix)
      "@claude" = subvolume claude;
      # Build output: a sibling in the pool's top level, not a subvolume nested in @claude, and
      # mounted over its .build. A separate mount, so snapshots and sends of @claude never include
      # it; a restored or replaced @claude does not strand a subvolume inside the old one; the
      # reinstall keeps or wipes it by itself (--build); and host.buildDisk moves it to another disk
      # by one line. With that set it stays in the pool, empty and unmounted
      "@build" = if cfg.buildDisk == null then subvolume build else { };
      # Backups and recovered files
      "@data" = subvolume "/data";
      "@nix" = subvolume "/nix";
      "@log" = subvolume "/var/log";
      "@snapshots" = subvolume "/.snapshots";
    }
    # Only the main install: the rescue install keeps the layout it was made with, so it needs no
    # one-off migration. Game installs and their Wine prefixes are large and change with every patch;
    # rootless Podman's storage and the user's caches are rebuilt or fetched again. Each is a
    # subvolume of its own, which no snapshot or send of @home includes (./backup.nix)
    // lib.optionalAttrs (!rescue) {
      "@games" = subvolume games;
      "@containers" = subvolume containers;
      "@cache" = subvolume cache;
    }
    # The state an empty root keeps (../nixos-impermanence.nix)
    // lib.optionalAttrs cfg.impermanence.enable { "@persist" = subvolume "/persist"; };
  };

  layout = { device, espSize }: {
    type = "disk";
    inherit device;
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
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content =
            if cfg.encrypt then
              {
                type = "luks";
                # Its own name per install: both can be open at once
                name = if rescue then "cryptrescue" else "cryptroot";
                extraFormatArgs = [
                  "--type"
                  "luks2"
                ];
                settings.allowDiscards = true;
                content = btrfs;
              }
            else
              btrfs;
        };
      };
    };
  };
in
{
  options.host = {
    disk = lib.mkOption {
      # Only the drive bought for it (2026-12-25): the machine's others are never to be wiped by
      # the main install
      type = lib.types.strMatching "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_.*4TB_.+";
      description = "THE DISK THAT THE MAIN INSTALL WIPES: the Samsung, by id with its serial number (set in local.nix).";
    };
    rescue.disk = lib.mkOption {
      # Only the Sabrent: a by-id name of any other make is refused. The exact name (model and
      # serial) is read on the machine: `ls -l /dev/disk/by-id/ | grep -i sabrent`
      type = lib.types.strMatching "/dev/disk/by-id/nvme-[^/]*Sabrent[^/]*";
      description = "THE DISK THAT THE RESCUE INSTALL WIPES: the Sabrent Rocket 4.0 1TB, by id with its serial number (set in local.nix).";
    };
    buildDisk = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[A-Za-z0-9._-]+");
      default = null;
      example = "build";
      description = "The partition label (/dev/disk/by-partlabel) of another disk's filesystem for the build output, mounted at ~/claude/.build in place of the pool's @build; the system boots without it. null: @build. The partition is made by hand: no disk is declared for it.";
    };
    encrypt = lib.mkOption {
      type = lib.types.bool;
      description = "LUKS2 under btrfs. Decided at install: changing it means reformatting.";
    };
  };

  config = {
    # ==== ENCRYPTION SWITCH ==== off, the user's choice (2026-12-24), and for the rescue install
    # too: a recovery system must boot with nobody typing. It counts only when disko runs. On,
    # disko asks for a passphrase; TPM unlock can be added after Secure Boot (INSTALL.md)
    host.encrypt = false;

    # One of the two, never both: the other install's disk is not in this system's declaration, so
    # disko cannot touch it and nothing of it is mounted. Each side reads only its own setting
    disko.devices.disk =
      if rescue then
        {
          # 2 GB: a recovery system keeps fewer generations (./default.nix) and gets no extra signed
          # kernels
          rescue = layout {
            device = cfg.rescue.disk;
            espSize = "2G";
          };
        }
      else
        {
          main = layout {
            device = cfg.disk;
            espSize = "4G";
          };
        };

    fileSystems."/var/log".neededForBoot = true;

    assertions = [
      {
        assertion = user.home == home;
        message = "./disk.nix mounts @claude below ${home}, but the home of ${cfg.user} is ${user.home}.";
      }
    ];

    # /data itself is root's; the user writes in a directory of their own there
    systemd.tmpfiles.settings.data."/data/${cfg.user}".d = {
      user = cfg.user;
      group = "users";
      mode = "0700";
    };

    # systemd mounts by path, home, then claude, then .build, and makes a missing mount point as
    # root (the parents of the containers' one included); a new subvolume's top directory is root's
    # too. Home itself is the account's (made and chowned when the users are, before any of these
    # mounts). These are given to the user whenever one of them is mounted, only the directory
    # itself. Not by tmpfiles: it refuses a root-owned directory inside a user's
    systemd.services.home-mounts-owner =
      let
        mounts = map (d: "${utils.escapeSystemdPath d}.mount") (
          [
            claude
            build
          ]
          ++ lib.optionals (!rescue) [
            games
            containers
            cache
          ]
        );
        # The home too: on an empty @home systemd makes it as root for these mount points before the
        # account exists, and the account's createHome then finds it there and leaves it root's
        owned = [
          home
          claude
          build
        ]
        ++ lib.optionals (!rescue) [
          games
          "${home}/.local"
          "${home}/.local/share"
          containers
          cache
        ];
      in
      {
        description = "Give the mount points below ${home} to ${user.name}";
        wantedBy = mounts;
        after = mounts;
        before = [ "systemd-user-sessions.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.coreutils}/bin/chown ${user.name}:${user.group} ${lib.concatStringsSep " " owned}";
        };
      };

    # ==== BUILD OUTPUT ON ANOTHER DISK ==== host.buildDisk = "<partition label>". Any filesystem;
    # nofail: without the disk the boot goes on, and the build output lands in @claude's own
    # .build until it is back
    fileSystems.${build} = lib.mkIf (cfg.buildDisk != null) {
      device = "/dev/disk/by-partlabel/${cfg.buildDisk}";
      fsType = "auto";
      options = [
        "nofail"
        "noatime"
        "x-systemd.device-timeout=10s"
      ];
    };

    # Falls back to the passphrase until a TPM key is enrolled
    boot.initrd.luks.devices = lib.mkIf cfg.encrypt {
      ${if rescue then "cryptrescue" else "cryptroot"}.crypttabExtraOpts = [ "tpm2-device=auto" ];
    };
  };
}
