{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.media-exclusive;
  # Reads "<instance> <status>" lines; when one player starts, pause the rest.
  # Only a change to Playing counts (some players repeat their status many times a second),
  # and an empty "rest" is not an error worth logging. playerctld is a proxy for the active
  # player: pausing it pauses the one that just started, so it is never among "the rest".
  script = pkgs.writeShellScript "media-exclusive" ''
    declare -A last
    ${lib.getExe pkgs.playerctl} --all-players --follow status --format '{{playerInstance}} {{status}}' |
      while read -r player status; do
        [ "$player" = playerctld ] && continue
        prev=''${last[$player]-}
        last[$player]=$status
        [ "$status" = Playing ] && [ "$prev" != Playing ] || continue
        ${lib.getExe pkgs.playerctl} --all-players --ignore-player "$player,playerctld" pause 2>/dev/null || true
      done
  '';
in
{
  options.modules.media-exclusive.enable = lib.mkEnableOption "pausing every other MPRIS player when one starts playing";

  config = lib.mkIf cfg.enable {
    services.playerctld.enable = true;

    systemd.user.services.media-exclusive = {
      Unit = {
        Description = "Pause other MPRIS players when one starts playing";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = script;
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
