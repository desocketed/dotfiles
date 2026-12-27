# The tty1 login of a NixOS host (./nixos-common.nix): on a system whose user has no home-manager
# generation yet, it first applies the home setup `just home` would (the host's profile, from the
# revision of these dotfiles that the system was built from), then starts niri as every login does.
# Once there is a generation it applies nothing: `just home` is how the home changes.
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  profile = config.host.homeProfile;

  # Without .git, which `just home` drops too: a fetch alone then makes no new system. Without
  # .revision (./nixos-generations.nix): the checkout made from this must not keep it
  source = builtins.path {
    path = self.outPath;
    name = "dotfiles";
    filter =
      path: _type:
      !builtins.elem (baseNameOf path) [
        ".git"
        ".revision"
      ];
  };

  # home-manager's profile, in either of the two places it uses
  hasHome = pkgs.writeShellScript "has-home" ''
    [ -e "''${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" ] ||
      [ -e "/nix/var/nix/profiles/per-user/$USER/home-manager" ]
  '';

  # Succeeds only when a generation is there afterwards, so the login cannot go round in circles
  firstHome = pkgs.writeShellScript "first-home" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.git
        pkgs.just
        config.nix.package
      ]
    }:$PATH

    copy=$(mktemp -d)
    trap 'chmod -R u+w "$copy"; rm -rf "$copy"' EXIT
    cp -r ${source}/. "$copy"
    chmod -R u+w "$copy"
    echo ${lib.escapeShellArg profile} >"$copy/.selected-profile"

    echo "First login: applying the home setup (${profile}). This can take many minutes."
    ${lib.optionalString config.networking.networkmanager.enable ''
      echo "Waiting for the network (at most a minute)..."
      ${config.networking.networkmanager.package}/bin/nm-online -q -t 60 ||
        echo "No network yet; trying anyway."
    ''}
    # What the setup links into (the niri binds, the Doom config) has to be there: where the checkout
    # does not exist yet, these sources are put there
    # Evaluated with the Neomoon `just home` takes: the published pin may not know the profile's options
    neomoon=$(just --justfile "$copy/justfile" _neomoon)
    dir=$(nix eval --raw --no-write-lock-file ''${neomoon:+--override-input neomoon "$neomoon"} \
      "path:$copy#homeConfigurations.${profile}.config.modules.dotfiles.dir")
    if [ ! -e "$dir" ]; then
      mkdir -p "$(dirname "$dir")"
      rm -rf "$dir.partial"
      cp -r "$copy" "$dir.partial"
      mv "$dir.partial" "$dir"
    fi

    just --justfile "$copy/justfile" home
    ${hasHome}
  '';
in
{
  options.host.homeProfile = lib.mkOption {
    type = lib.types.enum (lib.remove "bootstrap" (builtins.attrNames self.homeConfigurations));
    description = "This host's home-manager profile, the one its `just home` applies.";
  };

  # No display manager: getty autologins on tty1 and the login shell starts niri. It asks the
  # session's unit, not for a process called niri: the home setup runs `niri validate` at the
  # start of every user session (niri-validate.service), and a login that met it stayed a shell.
  # After the first home setup a new login shell reads what that brought and comes here again
  config.environment.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ] && [ -z "''${WAYLAND_DISPLAY-}" ] && ! systemctl --user -q is-active niri.service; then
      if ${hasHome}; then
        exec niri-session -l
      elif ${firstHome}; then
        exec "$SHELL" -l
      else
        echo "The home setup failed, the reason is above. The next login tries again."
      fi
    fi
  '';
}
