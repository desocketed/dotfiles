# The external monitors' side of a NixOS host (which monitors and where: hosts/desk.nix): their own
# settings (brightness, input, picture mode) over DDC/CI
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host.monitors.ddc;
in
{
  options.host.monitors.ddc.enable = lib.mkEnableOption "DDC/CI control of the external monitors";

  config = lib.mkIf cfg.enable {
    # /dev/i2c-*, for the i2c group
    hardware.i2c.enable = true;
    users.users.${config.host.user}.extraGroups = [ "i2c" ];
    environment.systemPackages = [ pkgs.ddcutil ];
  };
}
