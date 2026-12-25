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
in
{
  # Hosts that enable programs.neomoon follow the published Neomoon once this repository's build for it passes
  programs.neomoon = {
    autoFollow.dotfiles = "desocketed/dotfiles";
  }
  # Neomoon's editor runs this flake's Neomacs pin, which CI pushes to the Cachix: the container
  # fetches it instead of building its own upstream pin (only with a launcher that has the options)
  // lib.optionalAttrs (options.programs.neomoon ? neomacsPackage) {
    neomacsPackage = neomacs.packages.${pkgs.stdenv.hostPlatform.system}.neomacs;
    neomacsCache = lib.mkIf (cachix.name != null && cachix.publicKey != null) {
      url = "https://${cachix.name}.cachix.org";
      publicKey = "${cachix.name}.cachix.org-1:${cachix.publicKey}";
    };
  };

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
  ]
  ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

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
      # Optional: skip without a token, and never fail the build on a push error
      set -u
      set -f
      # Not $HOME: the NixOS home-manager unit activates without it
      token=${lib.escapeShellArg "${config.home.homeDirectory}/.config/nix/cachix-auth-token"}
      [ -r "$token" ] || exit 0
      [ -n ${lib.escapeShellArg (toString cachix.name)} ] || exit 0
      # Nix waits for this hook before the next build step, so the push runs detached; its output
      # goes to a log instead of the switch.
      log=${lib.escapeShellArg "${config.home.homeDirectory}/.cache/cachix-push.log"}
      mkdir -p "$(dirname "$log")"
      CACHIX_AUTH_TOKEN="$(cat "$token")" ${pkgs.util-linux}/bin/setsid -f \
        ${pkgs.cachix}/bin/cachix push ${lib.escapeShellArg (toString cachix.name)} $OUT_PATHS \
        >>"$log" 2>&1 </dev/null
    '';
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
