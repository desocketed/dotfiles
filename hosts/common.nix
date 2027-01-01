{
  nixpkgs,
  config,
  pkgs,
  nur,
  emacs-overlay,
  nixgl,
  lib,
  options,
  neomoon,
  neomacs,
  ...
}:
let
  cachix = config.modules.dotfiles.cachix;
  # The cache is public: nothing that holds a value of a local.nix goes there
  cachixPush = pkgs.writeShellApplication {
    name = "cachix-push";
    runtimeInputs = [
      pkgs.cachix
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.gnused
      pkgs.procps
      pkgs.util-linux
      config.nix.package
    ];
    text = builtins.readFile ./cachix-push.sh;
  };
  # Builds wait here until the user service uploads them
  cachixQueue = "${config.home.homeDirectory}/.local/state/cachix-push/queue";
  cachixToken = "${config.home.homeDirectory}/.config/nix/cachix-auth-token";
in
{
  # Hosts that enable programs.neomoon follow the published Neomoon once this repository's build for it passes
  programs.neomoon = {
    autoFollow.dotfiles = "desocketed/dotfiles";
  }
  # Neomoon's editor runs this flake's Neomacs pin, when it is in the Cachix: the container
  # fetches it instead of building its own upstream pin (only with a launcher that has the options)
  // lib.optionalAttrs (options.programs.neomoon ? neomacsPackage) {
    neomacsPackage = neomacs.packages.${pkgs.stdenv.hostPlatform.system}.neomacs;
    neomacsCache = lib.mkIf (cachix.name != null && cachix.publicKey != null) {
      url = "https://${cachix.name}.cachix.org";
      publicKey = "${cachix.name}.cachix.org-1:${cachix.publicKey}";
    };
  };

  # The sources stay with the generation: an older one evaluates again, and the other machines fetch them here
  home.extraDependencies = [
    neomoon.outPath
    neomacs.outPath
  ];

  nixpkgs.overlays = [
    nur.overlays.default
    emacs-overlay.overlays.default
  ];

  imports = [
    neomoon.homeManagerModules.default
    ../modules/dotfiles
    ../modules/wm
    ../modules/apps
    ../modules/desktop
    ../modules/shell
    # Only ./bolttop.nix uses it, but every profile reads local.nix, where it is set (`just check`
    # evaluates them all on one machine)
    {
      options.bolttop.threads = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.addCheck lib.types.ints.positive (n: n >= 16 && lib.mod n 2 == 0)
        );
        default = null;
        description = "The CPU's thread count (`nproc`): set in hosts/local.nix, it pins the Manager's container to the last four cores. null pins nothing.";
      };
    }
  ]
  ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix
  # The Cachix name and key, shared with the NixOS side (./cachix/local.nix.example)
  ++ lib.optional (builtins.pathExists ./cachix/local.nix) {
    modules.dotfiles.cachix = lib.mapAttrs (_: lib.mkDefault) (import ./cachix/local.nix);
  };

  # On a non-NixOS distro GL programs from Nix run through nixGL (wrap them with
  # config.lib.nixGL.wrap). On NixOS (modules.dotfiles.nixos) the wrap passes programs
  # through: the system has the drivers, and the wrapper's GPU probe delays every launch
  targets.genericLinux.nixGL.packages = lib.mkIf (!config.modules.dotfiles.nixos) nixgl.packages;

  nix = {
    package = pkgs.nix;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      max-jobs = "auto";
      cores = 0;
      extra-substituters = lib.optional (cachix.name != null) "https://${cachix.name}.cachix.org";
      extra-trusted-public-keys = lib.optional (
        cachix.name != null && cachix.publicKey != null
      ) "${cachix.name}.cachix.org-1:${cachix.publicKey}";
      post-build-hook = "${config.home.homeDirectory}/.config/nix/post-build-hook.sh";
    };
  };

  home.file.".config/nix/post-build-hook.sh" = {
    executable = true;
    text = ''
      #!/bin/sh
      # Only notes the build for the upload later; optional: skip without a token, never fail
      # Not $HOME: the NixOS home-manager unit activates without it
      [ -r ${lib.escapeShellArg cachixToken} ] || exit 0
      [ -n ${lib.escapeShellArg (toString cachix.name)} ] || exit 0
      ${lib.getExe cachixPush} add ${lib.escapeShellArg cachixQueue} </dev/null >/dev/null 2>&1
      exit 0
    '';
  };

  # The hook never makes the queue: as root it would be root's
  home.activation.cachixPushQueue = lib.mkIf (cachix.name != null) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg cachixQueue}
    ''
  );

  # Uploads in the background, once the builds are over; what a rebuild has replaced is left out
  # (hosts/cachix-push.sh). Log: ~/.cache/cachix-push.log
  systemd.user.services.cachix-push = lib.mkIf (cachix.name != null) {
    Unit.Description = "Upload this machine's builds to the Cachix cache";
    Service = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
      ExecStart = lib.escapeShellArgs [
        (lib.getExe cachixPush)
        "work"
        (toString cachix.name)
        cachixToken
        "${config.modules.dotfiles.dir}/hosts"
        cachixQueue
      ];
    };
  };
  # PathChanged, not DirectoryNotEmpty: a queue left alone (on battery) would start it over and over
  systemd.user.paths.cachix-push = lib.mkIf (cachix.name != null) {
    Unit.Description = "A build waits for its upload";
    Path = {
      PathChanged = cachixQueue;
      MakeDirectory = true;
    };
    Install.WantedBy = [ "paths.target" ];
  };
  # For what was left queued: on battery, a metered network, a failed upload
  systemd.user.timers.cachix-push = lib.mkIf (cachix.name != null) {
    Unit.Description = "Try the waiting uploads again";
    Timer = {
      OnStartupSec = "5min";
      OnUnitInactiveSec = "15min";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  # PAM/systemd reads ~/.config/environment.d/*.conf directly at session
  # start, before any shell runs, so this applies to the compositor and
  # everything it spawns (launchers, D-Bus-activated apps, systemd user
  # units) even when the login shell (sh) and the interactive shell set in
  # the terminal emulator both skip sourcing hm-session-vars.sh.
  systemd.user.sessionVariables = {
    PATH = "$HOME/.nix-profile/bin:$HOME/.cargo/bin:$PATH:$HOME/.local/bin";
  };

  home.stateVersion = "24.05";
  programs.home-manager.enable = true;
}
