# Framework laptop with the two BenQ monitors: shared by the rivettop and work profiles.
{ config, ... }:
let
  monitors = config.modules.dotfiles.monitors;
  displays = [
    {
      name = "eDP-1";
      mode = {
        width = 2880;
        height = 1920;
        rate = 120.000;
      };
      position = {
        x = 0;
        y = 570;
      };
      transform = "normal";
      scale = 1.0;
    }
  ]
  # The desk (hosts/desk.nix), right of the panel
  ++ import ./desk.nix {
    inherit (monitors) main side;
    x = 2880;
    y = 570;
    rates = {
      main = 239.999;
      side = 239.999;
    };
    # No background colours on this laptop
    bg = {
      main = null;
      side = null;
    };
  };
in
{
  modules = {
    niri = {
      enable = true;
      displays = displays;
    };
    audio = {
      enable = true;
      # Both are Framework 13s: their speakers corrected
      framework13.enable = true;
      # A second microphone, "Mic (clean)", without the noise around it: chosen per program
      noiseSuppression.enable = true;
    };
    media-exclusive.enable = true;
    notifications.enable = true;

    wayland.enable = true;

    dev.enable = true;
    emacs.enable = true;
    shell.enable = true;
    terminal.enable = true;
    tools.enable = true;
  };

  services.poweralertd.enable = true;
}
