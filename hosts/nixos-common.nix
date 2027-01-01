# The base of every NixOS host (hosts/bolttop-nixos, hosts/rivettop-nixos): the one user, networking,
# audio, SSH, niri and its keyring, Flatpak and rootless Podman. A host adds only what is its own.
#
# Only who may log in lives in each host's gitignored ./local.nix (see its local.nix.example):
# host.user and host.authorizedKeys have no default, so a build without that file fails to
# evaluate instead of making a system nobody can log in to.
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.host;
in
{
  imports = [
    ./cachix
    ./nixos-first-home.nix
    ./nixos-generations.nix
    ./nixos-boot-proof.nix
  ];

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
    time.timeZone = "America/New_York";

    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = true;
    hardware.enableRedistributableFirmware = true;

    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [ "@wheel" ];
      # A store path is on the disk before Nix calls it finished. Without it a reset during a first login
      # leaves empty files that count as good, and the next try fails on them (the desktop, 2026-12-27)
      fsync-store-paths = true;
    };

    users.users.${cfg.user} = {
      isNormalUser = true;
      shell = pkgs.zsh;
      extraGroups = [
        "wheel"
        "video"
        "networkmanager"
        "input"
      ];
      # The range the system had when this config was written (rootless Podman, Neomoon)
      subUidRanges = [
        {
          startUid = 100000;
          count = 65536;
        }
      ];
      subGidRanges = [
        {
          startGid = 100000;
          count = 65536;
        }
      ];
      openssh.authorizedKeys.keys = cfg.authorizedKeys;
    }
    // lib.optionalAttrs (cfg.initialHashedPassword != null) {
      inherit (cfg) initialHashedPassword;
    };
    # Log in on tty1 without a password; the login shell starts niri (./nixos-first-home.nix)
    services.getty.autologinUser = cfg.user;

    networking.networkmanager.enable = true;
    # Names are looked up through one local address. A container keeps the name server of the moment
    # it started: none when it was up before the network, and then every lookup waited 5 s (the
    # laptop, 2026-12-25). Avahi stays the one that answers for .local
    services.resolved = {
      enable = true;
      settings.Resolve = {
        MulticastDNS = false;
        LLMNR = false;
      };
    };
    hardware.bluetooth.enable = true;
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      # Announce <hostname>.local, the name the phone pairs with (Neomoon's proxy certificate is
      # for it)
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };
    services.fwupd.enable = true;
    services.udisks2.enable = true;
    # For `just system` and `just home` on the first boot, before the home setup is there
    # xwayland-satellite: niri starts it from PATH for X11 programs (Steam), and has none without it
    environment.systemPackages = [
      pkgs.git
      pkgs.just
      pkgs.xwayland-satellite
    ];

    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };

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
    # Newer than our nixpkgs has: drop this once nixos-unstable has niri >= 26.12 (flake.nix)
    programs.niri.package =
      self.inputs.nixpkgs-niri.legacyPackages.${pkgs.stdenv.hostPlatform.system}.niri;
    # The keyring is oo7, not the gnome-keyring that programs.niri turns on. Nobody types a
    # password at this login, so there is nothing for PAM to unlock a keyring with: oo7 takes its
    # key from the credential oo7.keyring-encryption-password, which is made once by hand and
    # sealed to this machine's TPM, as the user, in the graphical session (INSTALL.md, first boot)
    services.gnome.gnome-keyring.enable = false;
    services.oo7.enable = true;
    # oo7 asks gcr's prompter (org.gnome.keyring.SystemPrompter) for a password whenever a
    # collection is locked; the NixOS oo7 module brings none, and without it the prompt never ends
    # and the asking app hangs (Discord at its splash, 2026-12-27)
    services.dbus.packages = [ pkgs.gcr_3 ];
    # programs.niri routes the secret portal to gnome-keyring, which is no longer there
    xdg.portal.config.niri."org.freedesktop.impl.portal.Secret" = lib.mkForce "oo7-portal";
    programs.zsh.enable = true;
    # A home with no zsh files yet (a fresh install before the home setup) would get zsh's
    # first-time wizard at login, before the login lines of ./nixos-first-home.nix run
    programs.zsh.shellInit = "zsh-newuser-install() { :; }";

    # Flatpak, system-wide; apps come from Flathub with `flatpak install flathub <app-id>`
    services.flatpak.enable = true;
    # NixOS adds no remote, so Flathub is added here, from a copy of
    # https://dl.flathub.org/repo/flathub.flatpakrepo: given the address, flatpak downloads it even
    # when the remote exists, and a switch that restarts the network fails
    systemd.services.flatpak-flathub = {
      description = "Add the Flathub remote to the system Flatpak installation";
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.flatpak ];
      script = ''
        flatpak remote-add --system --if-not-exists flathub ${./flathub.flatpakrepo}
      '';
      serviceConfig.Type = "oneshot";
    };

    # Before memory runs out, end the hungriest program, builds first: the kernel's own handler
    # waits until the machine has long stopped answering (the laptop, 2026-12-24). The thresholds
    # are earlyoom's own (10 % of memory and of swap left); the laptop's are tuned to its swap file.
    # The names are the kernel's, 15 characters at most, and those of the containers' programs
    # count too; no backslashes, which systemd drops
    services.earlyoom = {
      enable = true;
      enableNotifications = true;
      extraArgs = [
        "--prefer"
        "^(rustc|cargo|clippy-driver|ld|ld.lld|ld.bfd|ld.gold|mold|lld|cc1|cc1plus|clang.*|lto.*|go|compile|link|nix|nix-build|java|node)$"
        "--avoid"
        "^(systemd.*|dbus.*|sshd.*|niri|Xwayland|xwayland.*|dms|quickshell|.quickshell.*|qs|pipewire.*|wireplumber|NetworkManager|claude|.neomacs-wrappe|neomacs|homund|neomoond|podman|conmon)$"
      ];
    };
    # Behind it, the kernel's handler acts once it cannot keep the memory used in the last second
    systemd.tmpfiles.settings.oom."/sys/kernel/mm/lru_gen/min_ttl_ms".w.argument = "1000";

    # Left out, the user's choice: the laptop's 512 MB tmpfs at ~/claude/.tmp, scratch space shared
    # with the Neomoon containers. On a fresh install ~/claude does not exist yet, and a mount unit
    # would create it owned by root: add it (hosts/rivettop-nixos has it) once Neomoon has run

    # Rootless Podman for Neomoon: home-manager can install podman but not the setuid
    # newuidmap/newgidmap wrappers it needs, so it comes from here
    virtualisation.podman.enable = true;
  };
}
