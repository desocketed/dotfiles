{
  pkgs,
  config,
  lib,
  crane,
  ...
}:
let
  cfg = config.modules.mpris-ha;
  package = pkgs.callPackage ../../../pkgs/mpris-ha { craneLib = crane.mkLib pkgs; };
in
{
  options.modules.mpris-ha = {
    enable = lib.mkEnableOption "pausing and resuming MPRIS players on command from Home Assistant over MQTT";
    host = lib.mkOption {
      type = lib.types.str;
      description = "MQTT broker host.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 1883;
      description = "MQTT broker port.";
    };
    credentialsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Path of a file you fill yourself, outside the repository, holding
        `username:password` on one line. Null connects without credentials.
      '';
    };
    id = lib.mkOption {
      type = lib.types.str;
      default = "mpris-ha";
      description = "Device name in Home Assistant and MQTT client id; topics live under mpris-ha/<id>.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.mpris-ha = {
      Unit = {
        Description = "MPRIS pause and resume for Home Assistant";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe package)
            "--host"
            cfg.host
            "--port"
            (toString cfg.port)
            "--id"
            cfg.id
          ]
          ++ lib.optionals (cfg.credentialsFile != null) [
            "--credentials-file"
            cfg.credentialsFile
          ]
        );
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
