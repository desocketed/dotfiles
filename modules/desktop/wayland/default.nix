{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.wayland;
in
{
  options.modules.wayland.enable = lib.mkEnableOption "Wayland session environment variables and clipboard tools";

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.wl-clipboard ];

    home.sessionVariables = {
      MOZ_ENABLE_WAYLAND = 1;
      QT_QPA_PLATFORM = "wayland";
    };
  };
}
