# The desktop's home-manager profile; its NixOS side is ./desktop-nixos
{
  config,
  lib,
  options,
  pkgs,
  zen-browser,
  ...
}:
let
  # The official client from Discord's own download, which updates itself (pkgs/discord-bootstrap)
  discord = pkgs.callPackage ../pkgs/discord-bootstrap { };

  # The two monitors by make, model and serial (as in ./framework.nix, which shares them through
  # the KVM), so connector names do not matter. The serials are in local.nix
  center_display = config.modules.dotfiles.monitors.main;
  right_display = config.modules.dotfiles.monitors.side;

  # The Manager's container gets the last four cores and their SMT siblings. `threads` is what
  # `nproc` says on the machine: 32 gives "12-15,28-31". null pins nothing
  threads = config.desktop.threads;
  pin =
    if threads == null then
      null
    else
      let
        cores = threads / 2;
      in
      "${toString (cores - 4)}-${toString (cores - 1)},${toString (threads - 4)}-${toString (threads - 1)}";

  displays = import ./desk.nix {
    main = center_display;
    side = right_display;
    x = 0;
    y = 570;
    rates = {
      main = 239.999;
      side = 239.999;
    };
  };
in
{
  options.desktop.threads = lib.mkOption {
    type = lib.types.nullOr (
      lib.types.addCheck lib.types.ints.positive (n: n >= 16 && lib.mod n 2 == 0)
    );
    default = 32;
    description = "The CPU's thread count (`nproc`), which the container CPU pin is derived from; set it in hosts/local.nix when it is not 32. null pins nothing.";
  };

  config = {
    modules = {
      # NixOS (hosts/desktop-nixos): no nixGL
      dotfiles.nixos = true;
      niri = {
        enable = true;
        # NixOS installs niri, its units and session file
        package = null;
        displays = displays;
        # The third display is the TV: Tab is its key, beside QWER and ASDF. Its place and mode are niri's
        tabDisplay = "PNP(BBY) NS-32E440A13 0x00000001";
        # Read by agents that cannot see ~/.config
        validateReport = "${config.home.homeDirectory}/claude/.dropbox/niri-validate.txt";
        # Screen shares start on the focused monitor, no picker
        screencastAutoselect = true;
        # The keyring here is oo7 (hosts/nixos-common.nix)
        secretPortal = "oo7-portal"; # the name of its .portal file
      };
      notifications.enable = true;
      # The desktop never locks: no swaylock, no lock bind (see the dms module too)
      swaylock.enable = false;
      dms = {
        enable = true;
        # One DMS bar per monitor (DMS hides a whole bar, never one screen of it). DMS numbers the
        # two BenQs from the left (0 the centre one); -1 is the number of one plugged in alone
        barScreens =
          let
            benq = n: {
              model = "BenQ EX271QMZ";
              modelIndex = n;
            };
          in
          [
            [
              (benq 0)
              (benq (-1))
            ]
            [ (benq 1) ]
          ];
        # Each bar hides while its workspace is empty (OLED); with both hidden the cursor hides too
        hideEmptyBars = {
          ${center_display} = 0;
          ${right_display} = 1;
        };
      };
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
      # TODO: off until the launcher's `just snap` knows btrfs (it runs `bcachefs subvolume`, and the
      # unit expects /usr/bin); ~/claude/.bare and .services are not snapshotted meanwhile
      claude-snap.enable = false;

      audio.enable = true;
      # The native client's Quest banners: filtered by a local proxy (modules/apps/discord/README.md).
      # discord.enable (the Firefox app) stays off: its `discord` desktop entry clashes with the
      # client's
      discord.phoenixNoQuests = {
        enable = true;
        command = "${discord}/bin/discord";
      };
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
      emacs.enable = true;
      shell.enable = true;
      terminal.enable = true;
      tools.enable = true;
    };

    # Unfree, allowed by name
    nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "discord-bootstrap";

    home.packages = [
      pkgs.qmk
      # For its desktop entry and icon: the Quest filter's `discord` wins over this one's
      (lib.lowPrio discord)
      # What the distribution provided before NixOS, as on the laptop (./framework.nix)
      pkgs.firefox
      # Mod+Z in niri (binds.kdl)
      zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta
      pkgs.bazaar # the app store for Flatpak, which ./nixos-common.nix sets up with Flathub
      pkgs.adwaita-icon-theme
      pkgs.pwvucontrol
      pkgs.python3Minimal # Missing dependency of neomoon
    ];

    services.podman.enable = true; # Missing dependency of neomoon
    programs.neomoon = {
      enable = true;
      # neom and the host service run from the store: `just home` builds them from the local main
      fromStore = true;
      autoFollow.enable = false;
      cpuset = pin;
      kvm = true;
      # Neomoon stays a Doom build from this checkout (it is visible in the containers)
      config = "${config.modules.dotfiles.dir}/doom";
      # As on the laptop (./framework.nix):
      neomacs = true;
      # The Mechanic's own container beside the Manager's: each watches the other's heartbeat
      roles = [ "mechanic" ];
      # A headless session cannot ask for a permission: without a mode the Manager may run nothing.
      # Auto runs the ordinary and still stops at the risky (the laptop sets its own in local.nix)
      roleSettings.manager.session.permission_mode = "auto";
      # Both editor slots follow her too, so she has a tab beside the Manager's
      editorNext = {
        stable = [
          "manager"
          "mechanic"
        ];
        dev = [
          "manager"
          "mechanic"
        ];
      };
      # /dev/dri in the containers: Neomacs draws on the GPU instead of in software
      gpu = true;
      # The proxy on the LAN, plain and TLS: a phone downloads its APK and pairs on the TLS port
      ports = [
        {
          host = 8080;
          container = 8080;
          scope = "lan";
        }
        {
          host = 8443;
          container = 8443;
          scope = "lan";
        }
      ];
      # The phone reaches this machine's Neomoon over iroh (no shared network needed), with an app of
      # its own beside the laptop's: Neomoon builds and signs the APK itself (unit neomoon-apk)
      remote = {
        gateway.enable = true;
        iroh = {
          enable = true;
          # The node's direct path on the LAN, relayed by the launcher (the hand-written relay it
          # replaces took host 47614 too; hosts/desktop-nixos opens it in the firewall)
          port = 47614;
        };
        apk = {
          enable = true;
          appId = "net.dsktd.neomoon.desktop";
          appName = "Neomoon Desktop";
        };
      };
      hosts = import ./neomoon-hosts.nix {
        inherit lib options;
        self = "desktop";
      };
      # The user's choices, one line each:
      # reportRepo = "dsktd/homun-inbox";  # where `neom-report` files bugs (the laptop's inbox)
      # memory = "24g";                    # each role's container at most; default 60 % of the machine's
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
  };
}
