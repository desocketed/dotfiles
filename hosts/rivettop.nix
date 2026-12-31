# The user's own Framework laptop (NixOS), running Neomoon locally (no longer remote to the desktop)
#
# Got these warnings when building some Rust thing
#
# warning: package `serde_core v1.0.229` in Cargo.lock is yanked in registry `crates-io`
# warning: package `serde_derive v1.0.229` in Cargo.lock is yanked in registry `crates-io`
# warning: package `serde v1.0.229` in Cargo.lock is yanked in registry `crates-io`

{
  config,
  lib,
  options,
  pkgs,
  ...
}:
let
  # The desktop's two monitors on this laptop's dock, named by make, model and serial: the dock's
  # connector names (DP-5, DP-6) change between plugs. The serials are in local.nix
  center_display = config.modules.dotfiles.monitors.main;
  right_display = config.modules.dotfiles.monitors.side;

  # The desk (hosts/desk.nix), moved right by the built-in panel's logical width (2256x1504 at 1.5
  # is 1504x1002). The externals come first: the workspaces go on the main display and the next one
  # in the list, and move to the panel while those are unplugged
  displays =
    import ./desk.nix {
      main = center_display;
      side = right_display;
      x = 1504;
      y = 570;
      rates = {
        main = 144.006;
        side = 59.951;
      };
    }
    ++ [
      {
        # Left of the centre monitor, bottom edges level (570 + 1440 - 1002)
        name = "eDP-1";
        mode = {
          width = 2256;
          height = 1504;
          rate = 59.999;
        };
        position = {
          x = 0;
          y = 1008;
        };
        transform = "normal";
        scale = 1.5;
      }
    ];
in
{
  imports = [ ./laptop.nix ];

  modules = {
    # In place of laptop.nix's list (another panel, HDMI names); a plain value would be appended
    niri.displays = lib.mkForce displays;
    # The third display is the built-in panel: Tab is its key, beside QWER and ASDF
    niri.tabDisplay = "eDP-1";
    # The keyring here is oo7 (hosts/rivettop-nixos)
    niri.secretPortal = "oo7-portal"; # the name of its .portal file
    # NixOS (hosts/rivettop-nixos): no nixGL
    dotfiles.nixos = true;
    # NixOS installs niri, its units and session file
    niri.package = null;
    # DMS's own lock screen instead of swaylock (laptop.nix's /usr/bin/swaylock is for non-NixOS)
    swaylock.enable = false;
    dms = {
      enable = true;
      lock = true;
      # A bar per monitor. DMS numbers the two BenQs from the left (0 the centre one); -1 is the
      # number of one plugged in alone
      barScreens =
        let
          benq = n: {
            model = "BenQ EX271QMZ";
            modelIndex = n;
          };
        in
        [
          [ "eDP-1" ]
          [
            (benq 0)
            (benq (-1))
          ]
          [ (benq 1) ]
        ];
      # Comes up again and again (the user, 2026-12-24)
      hideNotifications = [ "Power status" ];
      # The externals' bars hide while their workspace is empty, as on the desktop (OLED); the
      # panel keeps its bar
      hideEmptyBars = {
        ${center_display} = 1;
        ${right_display} = 2;
      };
    };
    audio.enable = true;
    # The desktop's headset mix, sinks named alike. Unlike there it does not take the default sink:
    # away from the dock the sound stays on the speakers. The base station's udev rule is in
    # hosts/rivettop-nixos
    novamix = {
      enable = true;
      settings.sinks = {
        game = "MEDIA";
        chat = "CHAT";
        global = "GLOBAL";
      };
    };
    # `penpot` starts it, `penpot stop` ends it
    penpot.enable = true;
    zen.enable = true;
  };

  services.podman.enable = true; # Missing dependency of neomoon
  programs.neomoon = {
    hosts = import ./neomoon-hosts.nix {
      inherit lib options;
      self = "rivettop";
    };
    enable = true;
    # Built from the local repository's main by `just home`, like the desktop: the host service
    # runs from the store and follows no published pin (a local commit is not on GitHub; fromStore
    # also turns auto-follow off)
    fromStore = true;
    reportRepo = "dsktd/homun-inbox";
    neomacs = true;
    # The Mechanic runs this laptop alone (the user, 2026-12-27): the Manager's container keeps its
    # services without its session, which goes on where it ended once this line is gone
    manager = false;
    roles = [ "mechanic" ];
    # Its sandbox may install our WoW add-ons, and has nothing else of the game (the user, 2026-12-31)
    roleSettings.mechanic.session.folders = [
      {
        path = "~/Games/battlenet/drive_c/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns";
        mode = "rw";
      }
    ];
    # Both editor slots follow her too, so she has a tab beside the Manager's
    screen.slots = {
      stable.roles = [
        "manager"
        "mechanic"
      ];
      dev.roles = [
        "manager"
        "mechanic"
      ];
    };
    # /dev/dri in the containers: Neomacs draws on the GPU instead of in software (no shaders, slow)
    gpu = true;
    # /dev/kvm in the containers: the virtual machines that test the rescue stick run at full speed
    kvm = true;
    # The proxy's TLS port on the LAN: a phone downloads its APK and pairs there (the gateway checks
    # a device key or pairing code on every request; the rest answers 403 without a proxy password)
    ports = [
      {
        host = 8443;
        container = 8443;
        scope = "lan";
      }
    ];
    # The phone reaches this laptop's Neomoon over iroh (no shared network needed), with an app
    # of its own beside the desktop's: Neomoon builds and signs the APK itself (unit neomoon-apk)
    remote = {
      gateway.enable = true;
      iroh = {
        enable = true;
        # A phone on the same network reaches the node directly, not through the public relay; the
        # host service tells the node this laptop's current addresses (every peer is checked
        # against its allow list)
        port = 47614;
      };
      apk = {
        enable = true;
        appId = "net.dsktd.neomoon.laptop";
        appName = "Neomoon Laptop";
      };
    };
  };

  # Unfree, allowed by name for this host alone
  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "discord-bootstrap";

  # As the system says (hosts/rivettop-nixos): two builds at once, eight threads each
  nix.settings.max-jobs = lib.mkForce 2;
  nix.settings.cores = lib.mkForce 8;

  home.packages = [
    pkgs.firefox
    # The official client from Discord's own download: it installs itself into
    # ~/.config/discord and updates there by itself (pkgs/discord-bootstrap)
    (pkgs.callPackage ../pkgs/discord-bootstrap { })
    # The standard symbolic icons; GTK 4 programs such as pipewire-control-center do not bring them
    pkgs.adwaita-icon-theme
    pkgs.pipewire-control-center
    pkgs.pwvucontrol
    pkgs.python3Minimal # Missing dependency of neomoon (i think?)
  ];
}
