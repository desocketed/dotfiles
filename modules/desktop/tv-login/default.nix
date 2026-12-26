{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.tv-login;
  play = config.modules.settop-play;
  script = builtins.replaceStrings [ "#!/usr/bin/env nu" ] [ "#!${pkgs.nushell}/bin/nu" ] (
    builtins.readFile ./tv-login.nu
  );
in
{
  options.modules.tv-login = {
    enable = lib.mkEnableOption "`tv-login <service>`: type a streaming login from pass into the focused app on the settop";
    host = lib.mkOption {
      type = lib.types.str;
      default = play.host;
      description = "Address of the settop (defaults to modules.settop-play.host).";
    };
    user = lib.mkOption {
      type = lib.types.str;
      default = play.user;
      description = "SSH user on the settop (defaults to modules.settop-play.user).";
    };
    key = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.ssh/tv-login";
      description = "Private key the settop forces to tv-login-recv (ssh-keygen -t ed25519 -N '' -f ~/.ssh/tv-login).";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      # the script takes its flags from this wrapper so `tv-login <service>` is all Cal types
      (pkgs.writeShellApplication {
        name = "tv-login";
        runtimeInputs = [
          pkgs.pass
          pkgs.openssh
          pkgs.gnupg
        ];
        text = ''
          [ $# -eq 1 ] || { echo "usage: tv-login apple-tv|hbo-max|dropout" >&2; exit 2; }
          exec ${pkgs.nushell}/bin/nu ${pkgs.writeText "tv-login.nu" script} "$1" \
            --host ${lib.escapeShellArg cfg.host} --user ${lib.escapeShellArg cfg.user} --key ${lib.escapeShellArg cfg.key}
        '';
      })
    ];
  };
}
