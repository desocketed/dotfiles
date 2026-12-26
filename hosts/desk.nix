# The desk: a pair of BenQ EX271QMZ, the centre one horizontal and main, the other rotated 270 to
# its right. Three machines drive it (framework, desktop, work), each with its own link and names.
#
# A plain function and not a module: it is only data for each host's own display list, and each
# host orders that list itself (the workspaces go on the main display and the next one in it).
#
# What is known about these monitors, checked on this hardware (2026-12-24):
# - DDC/CI works through the Thunderbolt dock and the KVM. VCP codes: 0x10 brightness, 0x12
#   contrast, 0x62 speaker volume, 0x8d mute.
# - 0x60 is the input source: 0x0f DisplayPort, 0x11 HDMI-1, 0x12 HDMI-2, 0x13 USB-C (believed).
# - 0xdc is the picture mode: 20 unnamed values, of which only 0x0a = sRGB is confirmed. Both stay
#   in sRGB: the panel is wide gamut and niri has no colour management.
# - Do not write to unidentified codes: 0x04 and 0x08 reset, 0xd6 is power, 0xe0-0xf9 is the
#   vendor's own block.
# - DMS (the shell) writes ~/.config/niri/dms/outputs.kdl, which niri loads after these outputs,
#   so DMS's Displays page wins at run time. This file is the baseline and the record: values
#   settled in DMS get copied here.
{
  # The two output names: connectors, or make, model and serial
  main,
  side,
  # Where the centre monitor sits in the layout
  x,
  y,
  # Refresh rates, { main, side }: the highest this machine's link carries
  rates,
  # Background colours, { main, side }; null sets none
  bg ? {
    main = "#100116";
    side = "#000000";
  },
}:
let
  monitor = rate: {
    mode = {
      width = 2560;
      height = 1440;
      inherit rate;
    };
    scale = 1.0;
    # An OLED flickers with it on the desktop: only for the windows that ask (rules.kdl)
    vrr = "on-demand";
  };
in
[
  (
    monitor rates.main
    // {
      name = main;
      main = true;
      bg = bg.main;
      position = { inherit x y; };
      transform = "normal";
    }
  )
  (
    monitor rates.side
    // {
      name = side;
      bg = bg.side;
      # Right of the centre monitor, its top 570 higher
      position = {
        x = x + 2560;
        y = y - 570;
      };
      transform = "270";
    }
  )
]
