# The Framework laptop, the NixOS side (`nixosConfigurations.rivettop`); the user's own setup
# is the home-manager profile of the same name (hosts/rivettop.nix). `just system`
# switches this one, `just home` that one.
#
# The base every NixOS host needs is ../nixos-common.nix; here is what only the laptop has. Who may
# log in and the machine's name live in the gitignored ./local.nix (see ./local.nix.example).
# ./hardware.nix is `nixos-generate-config --show-hardware-config` from this machine.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host;
in
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ./impermanence.nix
    ./power.nix
    ../nixos-common.nix
    ../nixos-impermanence.nix
    ../nixos-monitors.nix
  ]
  ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  config = {
    networking.hostName = lib.mkDefault "rivettop"; # its own name is in local.nix
    host.homeProfile = "rivettop";
    # An empty root at every boot (../nixos-impermanence.nix, ./impermanence.nix)
    host.impermanence.enable = true;
    host.monitors.ddc.enable = true;
    # The release this machine was first installed with (system-1-link): never change it
    system.stateVersion = "27.05";

    # The newest kernel, for the Wi-Fi card (mt7921e) and the graphics: fixes for both land here first.
    # Trouble after an update: the entry before it in the boot menu still has the old one
    boot.kernelPackages = pkgs.linuxPackages_latest;

    nix.settings = {
      # 16 threads and 15.6 GB: at most two builds at once, eight threads each, so a switch
      # cannot start sixteen compilers per package (hosts/rivettop.nix says the same for the
      # user's own nix.conf, which a trusted user's client sends along)
      max-jobs = 2;
      cores = 8;
    };

    # The Wi-Fi card (mt7921e) dropped and delayed packets in spells (2026-12-25). It does not doze between
    # packets, and its daemon knows no TDLS: a device on the network asked for such a direct link again and
    # again, and each time the driver failed to take its key
    networking.networkmanager.wifi.powersave = false;
    nixpkgs.overlays = [
      (_: prev: {
        wpa_supplicant = prev.wpa_supplicant.overrideAttrs (old: {
          extraConfig = old.extraConfig + "undefine CONFIG_TDLS\n";
        });
      })
    ];
    # Wi-Fi or the cable, never both on one network
    networking.networkmanager.dispatcherScripts = [
      {
        source = lib.getExe (
          pkgs.writeShellApplication {
            name = "wifi-or-cable";
            runtimeInputs = [
              pkgs.networkmanager
              pkgs.gnugrep
              pkgs.gnused
            ];
            text = builtins.readFile ./wifi-or-cable.sh;
          }
        );
      }
    ];
    # Neomoon's proxy TLS port, relayed to the LAN (hosts/rivettop.nix): a phone downloads its APK
    # and pairs there. Every request needs a device key, a pairing code or the proxy password
    networking.firewall.allowedTCPPorts = [ 8443 ];
    # Neomoon's iroh node (hosts/rivettop.nix): the direct path for a phone on the same network
    networking.firewall.allowedUDPPorts = [ 47614 ];
    # KDE Connect, for the phone: the app, its daemon (started with the session by its autostart
    # file) and its ports (1714-1764, TCP and UDP). A device has to be paired before it can do anything
    programs.kdeconnect.enable = true;
    # Its tray icon, started with the session too
    environment.systemPackages = [
      (pkgs.makeAutostartItem {
        name = "org.kde.kdeconnect.nonplasma";
        package = config.programs.kdeconnect.package;
      })
    ];
    # The internal panel's colour profile (BOE NE135FBM-N41, as measured by Notebookcheck on the AMD
    # model), fetched and not kept here because it is theirs. Apply it once with
    # `dms icc apply eDP-1 /etc/color/icc/NE135FBM_N41_03.icm`; DMS keeps its own copy.
    environment.etc."color/icc/NE135FBM_N41_03.icm".source = pkgs.fetchurl {
      name = "NE135FBM_N41_03.icm";
      urls = [
        "https://web.archive.org/web/20260216085725id_/https://www.notebookcheck.net/uploads/tx_nbc2/BOE_CQ_______NE135FBM_N41_03.icm"
        "https://www.notebookcheck.net/uploads/tx_nbc2/BOE_CQ_______NE135FBM_N41_03.icm"
      ];
      hash = "sha256-Ed1f0viJ6cGGV/SJwft00P+SDenZxISjVoqH4IRHdXk=";
    };
    services.power-profiles-daemon.enable = true;
    services.upower.enable = true;

    # The Arctis base station's hidraw nodes for the seat's user (novamix, hosts/rivettop.nix). A
    # package, not extraRules: those are read after uaccess is applied
    services.udev.packages = [
      (pkgs.writeTextDir "lib/udev/rules.d/70-novamix.rules" (
        builtins.readFile ../../pkgs/novamix/udev/70-novamix.rules
      ))
    ];

    # Bazaar, the app store, always there at Flathub's newest version. Started by a timer only, so
    # that neither the boot nor a switch waits for the download
    systemd.services.flatpak-bazaar = {
      description = "Install or update Bazaar from Flathub";
      wants = [ "network-online.target" ];
      requires = [ "flatpak-flathub.service" ];
      after = [
        "network-online.target"
        "flatpak-flathub.service"
      ];
      path = [ pkgs.flatpak ];
      script = ''
        flatpak install --system --noninteractive --or-update flathub io.github.kolunmi.Bazaar
      '';
      serviceConfig = {
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = "10min";
      };
    };
    systemd.timers.flatpak-bazaar = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnCalendar = "daily";
        Persistent = true;
      };
    };

    # 15.6 GB and no swap partition: compressed swap in memory, so a build beside the containers
    # slows the machine down instead of freezing it
    zramSwap.enable = true;
    # Swap is compressed memory, so reaching for it early and a page at a time is cheap
    boot.kernel.sysctl = {
      "vm.swappiness" = 180;
      "vm.page-cluster" = 0;
    };
    # Behind zram (which has the higher priority), room on disk for what does not compress:
    # slow, but the machine stays up. btrfs: made with `btrfs filesystem mkswapfile` by NixOS; a
    # subvolume with an active swap file cannot be snapshotted, so it has its own (./impermanence.nix)
    # The three btrfs subvolumes (./hardware.nix gives their devices): compressed, and no access
    # times written on every read. Compression is one setting for the whole filesystem and applies
    # to what is written from now on; `btrfs filesystem defragment -r -czstd <dir>` recompresses
    # what is already there
    fileSystems."/".options = [
      "compress=zstd"
      "noatime"
    ];
    fileSystems."/nix".options = [
      "compress=zstd"
      "noatime"
    ];
    fileSystems."/home".options = [
      "compress=zstd"
      "noatime"
    ];

    swapDevices = [
      {
        device = "/var/lib/swapfile";
        size = 16 * 1024;
      }
    ];

    # The shared earlyoom ends a program under 10 % of memory and of swap left. Here under 80 % of
    # swap (about 5 of the 24 GB used: before the swap file is, which is slow), SIGKILL under 60 %
    services.earlyoom = {
      freeSwapThreshold = 80;
      freeSwapKillThreshold = 60;
    };

    # Scratch space shared with the Neomoon containers, in memory: mounted at boot, before they
    # start, so they see it; empty after every reboot. The cap counts against RAM (and zram)
    fileSystems."${config.users.users.${cfg.user}.home}/claude/.tmp" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "size=512m"
        "mode=0700"
        "uid=${cfg.user}"
        "gid=${config.users.users.${cfg.user}.group}"
        "nosuid"
        "nodev"
        "nofail"
      ];
    };
  };
}
