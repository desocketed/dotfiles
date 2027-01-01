# The desktop, the NixOS side; the user's own setup is the home-manager profile hosts/bolttop.nix.
# Installing: ./INSTALL.md. After that `just system` switches this one, `just home` that one.
#
# The machine carries two installs of it, each on its own disk (host.install):
#   nixosConfigurations.bolttop          the main system, on the Samsung
#   nixosConfigurations.bolttop-rescue   the same system on the Sabrent, plus ./rescue.nix: what the
#                                        machine boots when the main disk does not
#
# The base every NixOS host needs is ../nixos-common.nix; the games and the monitors' side are the
# laptop's modules. Who may log in, the machine's names and which disks the installer wipes live in
# the gitignored ./local.nix (see ./local.nix.example). The disk layout is ./disk.nix (snapshots and
# backups of it: ./backup.nix); ./hardware.nix is regenerated during the install and serves both.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host;
  nvidia = cfg.gpu == "nvidia";
in
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ./backup.nix
    ./rescue.nix
    ../nixos-common.nix
    ../nixos-gaming.nix
    ../nixos-impermanence.nix
    ../nixos-monitors.nix
  ]
  ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  options.host = {
    install = lib.mkOption {
      type = lib.types.enum [
        "main"
        "rescue"
      ];
      default = "main";
      description = "Which of the machine's two installs this is: the flake output sets it, nothing else.";
    };
    name = lib.mkOption {
      type = lib.types.str;
      default = "bolttop";
      description = "The main install's host name (set in local.nix).";
    };
    rescue.name = lib.mkOption {
      type = lib.types.str;
      default = "bolttop-rescue";
      description = "The rescue install's host name (set in local.nix): another one, so the two are told apart on the network.";
    };
    gpu = lib.mkOption {
      type = lib.types.enum [
        "amd"
        "nvidia"
      ];
      description = "The graphics card's vendor.";
    };
    secureBoot = lib.mkOption {
      type = lib.types.bool;
      description = "Boot through Lanzaboote, which signs what it installs (see below).";
    };
  };

  config = lib.mkMerge [
    {
      # The user's choice (2026-12-24): the card is an AMD one
      host.gpu = "amd";

      # Toolchain downloads into ~/.cache, a subvolume no snapshot holds (./disk.nix). Cargo's are
      # not: CARGO_HOME would move its credentials, config and installed programs with them
      environment.sessionVariables = {
        GOMODCACHE = "$HOME/.cache/go/mod";
        npm_config_cache = "$HOME/.cache/npm";
      };

      host.homeProfile = if cfg.install == "rescue" then "bolttop-rescue" else "bolttop";

      # The main install starts from an empty root at every boot (../nixos-impermanence.nix);
      # the rescue system keeps its root
      host.impermanence.enable = cfg.install == "main";

      # Not on the laptop: whether its watchdog stops while it sleeps is not known
      host.bootProof.watchdog = true;

      # Compressed swap in RAM; the disk has no swap partition
      zramSwap.enable = true;

      # Off for the install, which boots plain systemd-boot: Lanzaboote needs signing keys that do
      # not exist yet. Then, on the installed system:
      #   1. sudo sbctl create-keys
      #   2. set this to true, then `sudo nixos-rebuild switch --flake path:.#bolttop`
      #   3. sudo sbctl verify   (the files under EFI/ are signed; the bare kernels need not be)
      #   4. reboot into the firmware and put Secure Boot in setup mode (clear the platform key)
      #   5. boot, then sudo sbctl enroll-keys -m   (-m keeps Microsoft's keys, which Windows-signed
      #      option ROMs, such as a graphics card's, need)
      #   6. enable Secure Boot in the firmware; `bootctl status` then says so
      host.secureBoot = false;

      # The user picks the names (local.nix); these are placeholders
      networking.hostName = if cfg.install == "rescue" then cfg.rescue.name else cfg.name;
      # The release this machine was first installed with: never change it
      system.stateVersion = "27.05";

      # The main ESP (4 GB) holds about 30 kernels; keep room for the extra signed entries. The
      # rescue disk's is half that
      boot.loader.systemd-boot.configurationLimit = if cfg.install == "rescue" then 8 else 15;
      environment.systemPackages = [
        pkgs.sbctl
        pkgs.efibootmgr # both installs name their boot entry (INSTALL.md)
        pkgs.lutris # here and not in the home profile: it needs Steam, which is allowed below
        # KDE Connect's tray icon, started with the session
        (pkgs.makeAutostartItem {
          name = "org.kde.kdeconnect.nonplasma";
          package = config.programs.kdeconnect.package;
        })
      ];

      # For a later anti-cheat boot entry, which checks for an IOMMU and a TPM. amd_iommu has no
      # "on" value: the kernel uses the IOMMU once the firmware enables it (INSTALL.md), and this
      # keeps devices translated rather than passed through
      boot.kernelParams = [
        "iommu.passthrough=0"
        # A login on the serial port too, for a VM run with -nographic; the screen stays the main
        # console because it comes last
        "console=ttyS0,115200"
        "console=tty0"
      ];
      security.tpm2.enable = true;
      # TODO: the eacnix boot entry (a foreign signed kernel beside this one)

      services.btrfs.autoScrub.enable = true;
      # Off until the user says so (./backup.nix, INSTALL.md); one line each:
      # host.snapshots.enable = true;                              # snapshots: @home and @data hourly, @claude every 15 minutes
      # host.backupToRescue.enable = cfg.install == "main";        # and a copy of them on the rescue disk

      # The launchers and settings for Windows games (../nixos-gaming.nix), and Steam
      host.gaming.enable = true;
      programs.steam.enable = true;
      # The user's choice: LACT (the card's fan curve and an undervolt) and the overdrive switch that
      # lets it write them; only for the Radeon
      # host.gaming.desktop = true;
      # The same two monitors as on the laptop's dock: brightness, input and picture mode over DDC/CI
      host.monitors.ddc.enable = true;

      # Unfree, allowed by name. One list for the whole host and forced: nixpkgs.config does not
      # merge two predicates, the later one would silently replace the other (../nixos-gaming.nix
      # has one for wowup-cf)
      nixpkgs.config = lib.mkForce {
        allowUnfreePredicate =
          pkg:
          lib.elem (lib.getName pkg) (
            [
              "steam"
              "steam-unwrapped"
              "wowup-cf"
            ]
            ++ lib.optionals nvidia [
              "nvidia-x11"
              "nvidia-settings"
            ]
          );
      };

      # KDE Connect, for the phone, as the laptop has it: the app, its daemon (started with the
      # session by its autostart file) and its ports (1714-1764, TCP and UDP). A device has to be
      # paired before it can do anything
      programs.kdeconnect.enable = true;

      # The user's choices, as the laptop has them (hosts/rivettop-nixos); one line each:
      # boot.kernelPackages = pkgs.linuxPackages_latest;  # the newest kernel instead of the LTS one
      # nix.settings = { max-jobs = 4; cores = 8; };      # fewer compilers at once during a switch

      # Neomoon (hosts/bolttop.nix) pins its containers to CPUs: rootless Podman needs the cpuset
      # controller delegated to the user
      systemd.services."user@".serviceConfig.Delegate = "cpu cpuset io memory pids";

      networking.firewall = {
        # Neomoon's proxy, plain and TLS (hosts/bolttop.nix relays both to the LAN); Syncthing
        allowedTCPPorts = [
          8080
          8443
          22000
        ];
        # Neomoon's iroh node (remote.iroh.port in hosts/bolttop.nix); Syncthing and its discovery;
        # the RTP stream announcements
        # (modules/desktop/rtp-receive; the streams' own ports are the sender's choice)
        allowedUDPPorts = [
          47614
          22000
          21027
          9875
        ];
      };

      # The Moonlander's raw HID (modules/wm/moonlander-leds) and flashing it
      hardware.keyboard.zsa.enable = true;
      # The headset base station's raw HID (modules/wm/novamix)
      services.udev.packages = [
        (pkgs.runCommand "novamix-udev-rules" { } ''
          install -Dm644 ${../../pkgs/novamix/udev/70-novamix.rules} $out/lib/udev/rules.d/70-novamix.rules
        '')
      ];
    }

    (lib.mkIf cfg.secureBoot {
      # Lanzaboote replaces the systemd-boot module
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        configurationLimit = config.boot.loader.systemd-boot.configurationLimit;
      };
    })

    (lib.mkIf (cfg.gpu == "amd") {
      # Mesa only; the driver is loaded early so the console starts at the monitor's resolution
      boot.initrd.kernelModules = [ "amdgpu" ];
    })

    (lib.mkIf nvidia {
      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.nvidia = {
        package = config.boot.kernelPackages.nvidiaPackages.stable;
        # niri needs kernel modesetting
        modesetting.enable = true;
        # NVIDIA's open kernel modules: GeForce RTX 20 and newer. Older cards need false
        open = true;
        nvidiaSettings = true;
        # Saves video memory over suspend
        powerManagement.enable = true;
      };
      environment.sessionVariables = {
        LIBVA_DRIVER_NAME = "nvidia";
        __GLX_VENDOR_LIBRARY_NAME = "nvidia";
      };
      # niri's recommended fix for the driver hoarding video memory
      environment.etc."nvidia/nvidia-application-profiles-rc.d/50-niri.json".text = builtins.toJSON {
        rules = [
          {
            pattern = {
              feature = "procname";
              matches = "niri";
            };
            profile = "Limit Free Buffer Pool On Wayland Compositors";
          }
        ];
        profiles = [
          {
            name = "Limit Free Buffer Pool On Wayland Compositors";
            settings = [
              {
                key = "GLVidHeapReuseRatio";
                value = 0;
              }
            ];
          }
        ];
      };
    })
  ];
}
