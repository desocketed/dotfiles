{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.wow-sync;
  # Built from this repository and tested as it is built: nothing under ~/claude runs on the host
  script = pkgs.runCommand "wow-sync.py" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 -I ${./test.py} ${./wow-sync.py}
    cp ${./wow-sync.py} $out
  '';
in
{
  options.modules.wow-sync.enable = lib.mkEnableOption "handing the sync text copied in World of Warcraft to the route planner";

  config = lib.mkIf cfg.enable {
    systemd.user.services.wow-sync = {
      Unit = {
        Description = "Leave the route planner what is copied in World of Warcraft";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };
      Service = {
        # One call after the other: wl-paste waits for each before the next
        ExecStart = lib.escapeShellArgs [
          "${pkgs.wl-clipboard}/bin/wl-paste"
          "--type"
          "text"
          "--watch"
          "${pkgs.python3}/bin/python3"
          "-I"
          "-P"
          "${script}"
        ];
        Restart = "on-failure";
        RestartSec = 5;

        # Of the home only ~/claude is there. It is the whole of it, not the planner's folder: systemd
        # resolves links, and only ~/claude itself (a mount) is what a sandbox cannot turn into one
        ProtectHome = "tmpfs";
        BindPaths = [ "%h/claude" ];
        BindReadOnlyPaths = [ "%t" ]; # the compositor's socket
        ProtectSystem = "strict";
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateNetwork = true;
        RestrictAddressFamilies = "AF_UNIX";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = "@system-service";
        MemoryMax = "128M";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
