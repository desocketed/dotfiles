# The Framework laptop, the NixOS side (`nixosConfigurations.framework`); the user's own setup
# is the home-manager profile of the same name (hosts/framework.nix). `just system`
# switches this one, `just home` that one.
#
# Only who may log in and the machine's name live in the gitignored ./local.nix (see ./local.nix.example): host.user and
# host.authorizedKeys have no default, so a build without that file fails to evaluate instead of
# making a system nobody can log in to. ./hardware.nix is `nixos-generate-config
# --show-hardware-config` from this machine.
{ config, lib, pkgs, ... }:
let
  cfg = config.host;
in
{
  imports = [ ./hardware.nix ] ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  options.host = {
    user = lib.mkOption {
      type = lib.types.str;
      description = "The login name of the machine's one user (set in local.nix).";
    };
    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "SSH public keys that may log in as that user (set in local.nix).";
    };
    initialHashedPassword = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "The user's password hash (mkpasswd -m yescrypt) for a fresh install, so the first boot needs no rescue shell; used only when the account is created, and it is readable in the Nix store.";
    };
  };

  config = {
    networking.hostName = lib.mkDefault "framework"; # its own name is in local.nix
    time.timeZone = "America/New_York";
    # The release this machine was first installed with (system-1-link): never change it
    system.stateVersion = "27.05";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;
    hardware.enableRedistributableFirmware = true;

    nix.settings = {
      experimental-features = [ "nix-command" "flakes" ];
      trusted-users = [ "@wheel" ];
      # 16 threads and 15.6 GB: at most two builds at once, eight threads each, so a switch
      # cannot start sixteen compilers per package (hosts/framework.nix says the same for the
      # user's own nix.conf, which a trusted user's client sends along)
      max-jobs = 2;
      cores = 8;
    };

    users.users.${cfg.user} = {
      isNormalUser = true;
      shell = pkgs.zsh;
      extraGroups = [ "wheel" "video" "networkmanager" "input" "i2c" ];
      # The range the system had when this config was written (rootless Podman, Neomoon)
      subUidRanges = [ { startUid = 100000; count = 65536; } ];
      subGidRanges = [ { startGid = 100000; count = 65536; } ];
      openssh.authorizedKeys.keys = cfg.authorizedKeys;
    } // lib.optionalAttrs (cfg.initialHashedPassword != null) {
      inherit (cfg) initialHashedPassword;
    };
    # Log in on tty1 without a password; the login shell starts niri (below)
    services.getty.autologinUser = cfg.user;

    networking.networkmanager.enable = true;
    hardware.bluetooth.enable = true;
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      # Announce <host name>.local, the name the phone pairs with (Neomoon's proxy certificate is for it)
      settings.publish = { disable-publishing = false; publish-addresses = true; };
    };
    # Neomoon's proxy TLS port, relayed to the LAN (hosts/framework.nix): a phone downloads its APK
    # and pairs there. Every request needs a device key, a pairing code or the proxy password
    networking.firewall.allowedTCPPorts = [ 8443 ];
    # Neomoon's iroh node (hosts/framework.nix): the direct path for a phone on the same network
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
      # The external monitors' own settings (brightness, input, picture mode) over DDC/CI
      pkgs.ddcutil
    ];
    hardware.i2c.enable = true;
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
    services.fwupd.enable = true;
    services.power-profiles-daemon.enable = true;
    services.upower.enable = true;
    services.udisks2.enable = true;

    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };

    # The Arctis base station's hidraw nodes for the seat's user (novamix, hosts/framework.nix). A
    # package, not extraRules: those are read after uaccess is applied
    services.udev.packages = [
      (pkgs.writeTextDir "lib/udev/rules.d/70-novamix.rules"
        (builtins.readFile ../../pkgs/novamix/udev/70-novamix.rules))
    ];

    # Keys only over SSH
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };
    };

    # niri, its units and session file; the home-manager side sets modules.niri.package = null
    programs.niri.enable = true;
    # No display manager: getty autologins on tty1 and the login shell starts niri
    environment.loginShellInit = ''
      if [ "$(tty)" = /dev/tty1 ] && [ -z "''${WAYLAND_DISPLAY-}" ] && ! pgrep -u "$USER" -x niri >/dev/null; then
        exec niri-session -l
      fi
    '';
    programs.zsh.enable = true;

    # Flatpak, system-wide; apps come from Flathub with `flatpak install flathub <app-id>`
    services.flatpak.enable = true;
    # NixOS adds no remote, so Flathub is added here once the network is up; offline it retries
    # instead of failing the boot
    systemd.services.flatpak-flathub = {
      description = "Add the Flathub remote to the system Flatpak installation";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = [ pkgs.flatpak ];
      script = ''
        flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
      '';
      serviceConfig = {
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };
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
    # Behind zram (which has the higher priority), room on disk for what does not compress:
    # slow, but the machine stays up. btrfs: made with `btrfs filesystem mkswapfile` by NixOS; a
    # subvolume with an active swap file cannot be snapshotted
    # The three btrfs subvolumes (./hardware.nix gives their devices): compressed, and no access
    # times written on every read. Compression is one setting for the whole filesystem and applies
    # to what is written from now on; `btrfs filesystem defragment -r -czstd <dir>` recompresses
    # what is already there
    fileSystems."/".options = [ "compress=zstd" "noatime" ];
    fileSystems."/nix".options = [ "compress=zstd" "noatime" ];
    fileSystems."/home".options = [ "compress=zstd" "noatime" ];

    swapDevices = [
      {
        device = "/var/lib/swapfile";
        size = 16 * 1024;
      }
    ];

    # Before memory runs out, end the hungriest program, builds first: the kernel's own handler
    # waits until the machine has long stopped answering (2026-12-24: a Rust build in a container,
    # forced power-off). SIGTERM when both under 10 % of memory and under 80 % of swap are left (about
    # 5 of the 24 GB used: before the swap file is, which is slow), SIGKILL under 5 and 60 %; the desktop shows what was ended. The names are the kernel's, 15
    # characters at most, and those of the containers' programs count too; no backslashes, which
    # systemd drops
    services.earlyoom = {
      enable = true;
      freeMemThreshold = 10;
      freeSwapThreshold = 80;
      freeSwapKillThreshold = 60;
      enableNotifications = true;
      extraArgs = [
        "--prefer"
        "^(rustc|cargo|clippy-driver|ld|ld.lld|ld.bfd|ld.gold|mold|lld|cc1|cc1plus|clang.*|lto.*|go|compile|link|nix|nix-build|java|node)$"
        "--avoid"
        "^(systemd.*|dbus.*|sshd.*|niri|Xwayland|xwayland.*|dms|quickshell|.quickshell.*|qs|pipewire.*|wireplumber|NetworkManager|claude|.neomacs-wrappe|neomacs|homund|neomoond|podman|conmon)$"
      ];
    };

    # Behind it, the kernel's handler no longer waits until nothing is left: it acts once it cannot
    # keep the memory used in the last second, instead of reading it from disk over and over. Set at
    # boot and at each switch; the kernel has it off (0)
    systemd.tmpfiles.settings.oom."/sys/kernel/mm/lru_gen/min_ttl_ms".w.argument = "1000";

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

    # Rootless Podman for Neomoon: home-manager can install podman but not the setuid
    # newuidmap/newgidmap wrappers it needs, so it comes from here
    virtualisation.podman.enable = true;
  };
}
