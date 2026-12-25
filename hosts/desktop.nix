{ config, pkgs, niri, ... }:
let
  center_display = "DP-1";
  right_display = "DP-2";

  displays = [
    {
      name = center_display;
      main = true;
      bg = "#100116";
      mode = {
        width = 2560;
        height = 1440;
        rate = 164.998;
      };
      position = {
        x = 0;
        y = 570;
      };
      transform = "normal";
      scale = 1.0;
    }
    {
      name = right_display;
      bg = "#000000";
      mode = {
        width = 2560;
        height = 1440;
        rate = 59.951;
      };
      position = {
        x = 2560;
        y = 0;
      };
      transform = "270";
      scale = 1.0;
    }
  ];
in
{
  modules = {
    niri = {
      enable = true;
      # Upstream main, not the nixpkgs release
      package = niri.packages.${pkgs.stdenv.hostPlatform.system}.niri;
      displays = displays;
      # Read by agents that cannot see ~/.config
      validateReport = "${config.home.homeDirectory}/claude/.dropbox/niri-validate.txt";
      # Screen shares start on the focused monitor, no picker
      screencastAutoselect = true;
    };
    notifications.enable = true;
    # The desktop never locks: no swaylock, no lock bind (see the dms module too)
    swaylock.enable = false;
    dms.enable = true;
    # One DMS bar per monitor (DMS hides a whole bar, never one screen of it): each hides while
    # its workspace is empty (OLED); with both hidden the cursor hides too
    dms.hideEmptyBars = { "DP-1" = 0; "DP-2" = 2; };
    moonlander-leds.enable = true;
    novamix = {
      enable = true;
      settings = {
        take_default = true;
        sinks = {
          game = "MEDIA";
          chat = "CHAT";
          global = "GLOBAL";
        };
      };
    };
    claude-snap.enable = true;

    audio.enable = true;
    discord.enable = true;
    # The native client's Quest banners: filtered by a local proxy (modules/apps/discord/README.md)
    discord.phoenixNoQuests.enable = true;
    jellyfin.enable = true;
    lubelogger.enable = false;
    music.enable = true;
    media-exclusive.enable = true;
    presence.enable = true;
    rtp-receive.enable = true;
    settop-play.enable = true;
    syncthing.enable = true;
    tv-login.enable = true;
    wayland.enable = true;

    dev.enable = true;
    emacs = {
      enable = true;
      neomacs.enable = true;
    };
    shell.enable = true;
    terminal.enable = true;
    tools.enable = true;
  };

  home.packages = [ pkgs.qmk ];

  programs.neomoon = {
    enable = true;
    # neom and the host service run from the store: `just home` builds them from the local main
    fromStore = true;
    autoFollow.enable = false;
    cpuset = "12-15,28-31";
    kvm = true;
    # Neomoon stays a Doom build from this checkout (it is visible in the containers)
    config = "${config.modules.dotfiles.dir}/doom";
    ports = [
      { host = 8080; container = 8080; scope = "lan"; }
      { host = 8443; container = 8443; scope = "lan"; }
      # neomoon-iroh's direct path; host 47613 is taken by passt (iroh's own outbound)
      { host = 47614; container = 47613; proto = "udp"; scope = "lan"; }
    ];
  };

  # When the default sink is missing (a missing default sink), WirePlumber
  # falls back to the sink with the highest priority: make that the headset, not HDMI or onboard
  xdg.configFile."wireplumber/wireplumber.conf.d/51-headset-first.conf".text = ''
    monitor.alsa.rules = [
      {
        matches = [ { node.name = "~alsa_output.*SteelSeries_Arctis_Nova_Pro_Wireless.*" } ]
        actions = { update-props = { priority.session = 2000 } }
      }
    ]
  '';
}
