# The tty1 login of a NixOS host (./nixos-common.nix): on a system whose user has no home-manager
# generation yet, it applies the small bootstrap home (./bootstrap.nix), so that the tty can be
# worked in whatever happens next, then the home setup `just home` would (the host's profile, from
# the revision of these dotfiles that the system was built from), and starts niri as every login
# does. Once there is a generation it applies nothing: `just home` is how the home changes. A home
# that is still the bootstrap one stays on the tty, where `first-home` tries again.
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

  # A generation that is not the bootstrap one, which alone links this file
  isSetUp = pkgs.writeShellScript "is-set-up" ''
    ${hasHome} && [ ! -e "$HOME/.dotfiles-bootstrap" ]
  '';

  # Succeeds only when the host's home is there afterwards, so the login cannot go round in circles
  firstHome = pkgs.writeShellScriptBin "first-home" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.git
        pkgs.just
        config.nix.package
      ]
    }:$PATH

    if ${isSetUp}; then
      echo "The home is set up already: \`just home\` changes it."
      exit 0
    fi

    dir=
    copy=$(mktemp -d)
    finish() {
      status=$?
      chmod -R u+w "$copy"
      rm -rf "$copy"
      [ "$status" = 0 ] && return
      printf '\nThe home setup failed, the reason is above. Try again with: first-home\n'
      [ ! -e "$dir/.selected-profile" ] || printf 'or, after a change in %s: just home\n' "$dir"
    }
    trap finish EXIT
    cp -r ${source}/. "$copy"
    chmod -R u+w "$copy"
    echo ${lib.escapeShellArg profile} >"$copy/.selected-profile"

    ${lib.optionalString config.networking.networkmanager.enable ''
      echo "Waiting for the network (at most a minute)..."
      ${config.networking.networkmanager.package}/bin/nm-online -q -t 60 ||
        echo "No network yet; trying anyway."
    ''}
    if ! ${hasHome}; then
      echo "First login: the bootstrap home..."
      bootstrap=$(nix build --impure --no-write-lock-file --no-link --print-out-paths \
        "path:$copy#homeConfigurations.bootstrap.activationPackage")
      "$bootstrap/activate"
    fi

    echo "Now the home setup (${profile}). This can take many minutes."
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
    ${isSetUp}
    echo "The home is set up. After a new login the desktop starts."
  '';
in
{
  options.host.homeProfile = lib.mkOption {
    type = lib.types.enum (lib.remove "bootstrap" (builtins.attrNames self.homeConfigurations));
    description = "This host's home-manager profile, the one its `just home` applies.";
  };

  config.environment.systemPackages = [ firstHome ];

  # No display manager: getty autologins on tty1 and the login shell starts niri. It asks the
  # session's unit, not for a process called niri: the home setup runs `niri validate` at the
  # start of every user session (niri-validate.service), and a login that met it stayed a shell.
  # After the first home setup a new login shell reads what that brought and comes here again.
  # A setup that failed leaves the bootstrap's Nushell, when that got as far as being applied
  config.environment.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ] && [ -z "''${WAYLAND_DISPLAY-}" ] && ! systemctl --user -q is-active niri.service; then
      if ${isSetUp}; then
        exec niri-session -l
      elif ${hasHome}; then
        echo "Only the bootstrap home is here: \`first-home\` tries the home setup again."
      elif ${lib.getExe firstHome}; then
        exec "$SHELL" -l
      elif [ -x "$HOME/.nix-profile/bin/nu" ]; then
        exec "$HOME/.nix-profile/bin/nu" -l
      fi
    fi
  '';
}
