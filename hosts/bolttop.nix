# The desktop's home-manager profile; its NixOS side is ./bolttop-nixos
{
  config,
  lib,
  options,
  pkgs,
  ...
}:
let
  # The official client from Discord's own download, which updates itself (pkgs/discord-bootstrap)
  discord = pkgs.callPackage ../pkgs/discord-bootstrap { };

  # The two monitors by make, model and serial (as in ./rivettop.nix, which shares them through
  # the KVM), so connector names do not matter. The serials are in local.nix
  center_display = config.modules.dotfiles.monitors.main;
  right_display = config.modules.dotfiles.monitors.side;

  # The Manager's container has all CPUs (the user, 2026-12-29). With `threads` set to what `nproc`
  # says it gets the last four cores and their SMT siblings: 32 gives "12-15,28-31"
  threads = config.bolttop.threads;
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
  config = {
    modules = {
      # NixOS (hosts/bolttop-nixos): no nixGL
      dotfiles.nixos = true;
      niri = {
        enable = true;
        # NixOS installs niri, its units and session file
        package = null;
        displays = displays;
        # The third display is the TV: Tab is its key, beside QWER and ASDF. Its place and mode are niri's
        tabDisplay = "PNP(BBY) NS-32E440A13 0x00000001";
        tabletDisplay = center_display;
        has2612 = true;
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
      # Battle.net, WoW and Guild Wars 2 in Lutris, with a pinned Proton
      lutris.enable = true;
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
      # discord.enable (the Firefox app) stays off: its `discord` desktop entry clashes with the
      # client's
      jellyfin.enable = true;
      lubelogger.enable = false;
      music.enable = true;
      media-exclusive.enable = true;
      # `penpot` starts it, `penpot stop` ends it
      penpot.enable = true;
      presence.enable = true;
      rtp-receive.enable = true;
      settop-play.enable = true;
      syncthing.enable = true;
      tv-login.enable = true;
      wayland.enable = true;
      # The sync text copied in WoW goes to the route planner by itself
      wow-sync.enable = true;
      zen.enable = true;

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
      discord
      # What the distribution provided before NixOS, as on the laptop (./rivettop.nix)
      pkgs.firefox
      pkgs.bazaar # the app store for Flatpak, which ./nixos-common.nix sets up with Flathub
      pkgs.adwaita-icon-theme
      pkgs.pwvucontrol
      pkgs.python3Minimal # Missing dependency of neomoon
    ];

    # What was put here or changed longer ago than this is deleted; systemd looks daily (the user,
    # 2026-12-31). Reading a file does not keep it, as the disk is mounted noatime. %h is the home
    systemd.user.tmpfiles.rules = [
      "d %h/claude/.dropbox - - - 14d"
      "d %h/Downloads - - - 30d"
    ];

    services.podman.enable = true; # Missing dependency of neomoon
    programs.neomoon = {
      enable = true;
      # neom and the host service run from the store: the commit that flake.lock names
      fromStore = true;
      autoFollow.enable = false;
      cpuset = pin;
      kvm = true;
      # Neomoon stays a Doom build from this checkout (it is visible in the containers)
      config = "${config.modules.dotfiles.dir}/doom";
      # As on the laptop (./rivettop.nix):
      neomacs = true;
      # The Operator beside the Manager
      roles = [ "mechanic" ];
      # A headless session cannot ask for a permission: without a mode the Manager may run nothing.
      # Auto runs the ordinary and still stops at the risky (the laptop sets its own in local.nix)
      roleSettings.manager.session.permission_mode = "auto";
      # Neomoon is developed on this machine: what the Operator needs for that and for our Neomacs fork,
      # on top of what Neomoon allows every Operator
      claudeSettings.mechanic.permissions.allow = [
        "Read(/@HOME@/claude/neomacs/neomacs/**)"
        "Edit(/@HOME@/claude/neomacs/neomacs/**)"
        "Bash(git -C @HOME@/claude/neomacs/neomacs *)"
        "Bash(git -C @HOME@/claude/_tools/dotfiles grep *)"
        "Bash(git -C @HOME@/claude/*/neomoon grep *)"
        "Bash(nix develop *)"
        "Bash(nix eval *)"
        "Bash(nix flake *)"
        "Bash(nix path-info *)"
        "mcp__plugin_neomoon_git__git_worktree"
        # Its workspaces for 2.0
        "Edit(/@HOME@/claude/operator/**)"
        "Bash(git -C @HOME@/claude/operator/* add *)"
        "Bash(git -C @HOME@/claude/operator/* commit *)"
      ];
      # A session run by Neomoon 2.0, to try it before the Operator moves there: made and started by
      # core/neomoon/sandbox/trial.py of the launcher
      roleSettings.trial = {
        name = "Trial";
        status = "active";
        session.v2 = true;
      };
      # The Operator's session is run by 2.0 too (`trial.py mechanic`), and its container is off
      roleSettings.mechanic.session.v2 = true;
      roleSettings.mechanic.seat.kind = "none";
      # It maintains our Neomacs fork, and pushes that and Neomoon with a deploy key for each (the user, 2027-01-01)
      roleSettings.mechanic.session.folders = [
        {
          path = "~/claude/neomacs/neomacs";
          mode = "rw";
        }
        { path = "~/.local/share/neomoon-github"; }
      ];
      # And the Manager's (`trial.py manager`); its container keeps the services
      roleSettings.manager.session.v2 = true;
      # The one service of its container that it may restart from there (the user, 2026-12-31)
      roleServices = [ "wow-live" ];
      # What its sandbox has for WoW (the user, 2026-12-30 and 31): the projects, installing our add-ons, the saves and logs
      roleSettings.manager.session.folders =
        let
          game = "~/Games/battlenet/drive_c/Program Files (x86)/World of Warcraft/_forever_";
        in
        [
          {
            path = "~/claude/wow-route";
            mode = "rw";
          }
          {
            path = "~/claude/wow-mcp";
            mode = "rw";
          }
          {
            path = "~/claude/wow-nav";
            mode = "rw";
          }
          {
            path = "${game}/Interface/AddOns";
            mode = "rw";
          }
          { path = "${game}/WTF/Account"; }
          { path = "${game}/Logs"; }
          # What the user leaves for Claude to read (the user, 2026-12-31)
          { path = "~/claude/.dropbox"; }
          # Its own key to the Steam Deck, for tally@steamdeckoled.local, and the Deck's host key (the user, 2027-01-01)
          { path = "~/.local/share/neomoon-steamdeck"; }
          # Its tokens for GitHub, dsktd and desocketed (the user, 2027-01-01)
          { path = "~/.local/share/neomoon-github-tali"; }
          # Orrient, its worktrees and the one of gw2dat that goes with it (the user, 2027-01-01)
          {
            path = "~/claude/orrient";
            mode = "rw";
          }
          {
            path = "~/claude/orrient-frustum";
            mode = "rw";
          }
          {
            path = "~/claude/orrient-latency";
            mode = "rw";
          }
          {
            path = "~/claude/orrient-lod";
            mode = "rw";
          }
          {
            path = "~/claude/orrient-panel";
            mode = "rw";
          }
          {
            path = "~/claude/gw2dat-occluders";
            mode = "rw";
          }
        ];
      # Both editor slots follow these, so each has a tab beside the Manager's
      screen.slots = {
        stable.roles = [
          "manager"
          "mechanic"
          "trial"
        ];
        dev.roles = [
          "manager"
          "mechanic"
          "trial"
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
      # The phone reaches this machine's Neomoon over iroh (no shared network needed), with the one
      # app for all hosts, net.dsktd.neomoon (the user, 2026-12-27): only this machine builds and
      # signs it at each switch
      remote = {
        gateway.enable = true;
        iroh = {
          enable = true;
          # The node's direct path on the LAN, relayed by the launcher (the hand-written relay it
          # replaces took host 47614 too; hosts/bolttop-nixos opens it in the firewall)
          port = 47614;
        };
        apk.enable = true;
      };
      hosts = import ./neomoon-hosts.nix {
        inherit lib options;
        self = "bolttop";
      };
      # The user's choices, one line each:
      # reportRepo = "dsktd/homun-inbox";  # where `neom-report` files bugs (the laptop's inbox)
      # memory = "24g";                    # each role's container at most; default 60 % of the machine's
    }
    # While a game runs the containers are held at 2 CPUs (only with a launcher that has the option)
    // lib.optionalAttrs (options.programs.neomoon ? games) { games.enable = true; }
    # The cards of the work, at http://127.0.0.1:6421 (only with a launcher that has the option)
    // lib.optionalAttrs (options.programs.neomoon ? board) { board.enable = true; }
    # The designs and documents as pages, at http://127.0.0.1:6422 (only with a launcher that has the option)
    // lib.optionalAttrs (options.programs.neomoon ? pages) { pages.enable = true; }
    # Neomoon 2.0's trial beside today's: no role uses it yet (only with a launcher that has it)
    // lib.optionalAttrs (options.programs.neomoon ? v2Trial) {
      v2Trial.enable = true;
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
