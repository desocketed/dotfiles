{
  pkgs,
  config,
  lib,
  crane,
  nixpkgs-niri,
  ...
}:
let
  cfg = config.modules.niri;
  niri-shake-cursor = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "niri-shake-cursor";
    version = "0.1.0";
    src = pkgs.fetchurl {
      url = "https://github.com/DavidePrette/niri-shake-cursor/releases/download/v${version}/niri-shake-cursor-v${version}-linux-amd64.tar.gz";
      hash = "sha256-DXoXIaqjG3/iZ6BGrWNsEn9KyiFiXZ2UmjYcIEiux6E=";
    };
    # Tarball has no top-level directory.
    sourceRoot = ".";
    installPhase = ''
      install -Dm755 niri-shake-cursor $out/bin/niri-shake-cursor
    '';
    meta = {
      description = "macOS-style shake-to-find-cursor for the niri compositor";
      homepage = "https://github.com/DavidePrette/niri-shake-cursor";
      license = lib.licenses.mit;
      platforms = [ "x86_64-linux" ];
      mainProgram = "niri-shake-cursor";
    };
  };
  # Region recording, toggled by one key (binds.kdl)
  niri-screenrecord = pkgs.writeShellApplication {
    name = "niri-screenrecord";
    runtimeInputs = with pkgs; [
      wf-recorder
      slurp
      wl-clipboard
      libnotify
      coreutils
    ];
    text = builtins.readFile ./screenrecord.sh;
  };
  # A terminal in the directory of the focused window (binds.kdl)
  terminal-here = pkgs.writeShellApplication {
    name = "terminal-here";
    runtimeInputs = with pkgs; [
      jq
      coreutils
      procps
      python3Minimal
    ];
    text = builtins.readFile ./terminal-here.sh;
  };
  # Region QR decode to the clipboard (binds.kdl)
  niri-qr = pkgs.writeShellApplication {
    name = "niri-qr";
    runtimeInputs = with pkgs; [
      grim
      slurp
      zbar
      wl-clipboard
      libnotify
    ];
    text = builtins.readFile ./qr.sh;
  };
  # Moonlander layer cheat sheet, toggled by one key (binds.kdl)
  moonlander-cheatsheet = pkgs.callPackage ../../../pkgs/moonlander-cheatsheet { };
  focus-hold = pkgs.callPackage ../../../pkgs/focus-hold { craneLib = crane.mkLib pkgs; };
  # Screen sharing without the picker (screencastAutoselect)
  niri-autoselect-portal = pkgs.callPackage ../../../pkgs/niri-autoselect-portal { };
  autoselectBus = "org.freedesktop.impl.portal.desktop.niri-autoselect";
  niri-cast-autotarget = pkgs.writeShellApplication {
    name = "niri-cast-autotarget";
    runtimeInputs = [ pkgs.jq ];
    text = builtins.readFile ./cast-autotarget.sh;
  };
  # Open workspaces to their monitors, after each switch
  niri-workspaces-home = pkgs.writeShellApplication {
    name = "niri-workspaces-home";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      jq
    ];
    text = builtins.readFile ./workspaces-home.sh;
  };
  # Writes `niri validate`'s verdict on the config to cfg.validateReport, atomically.
  niriBin = if cfg.package == null then "niri" else "${niriInstalled}/bin/niri";
  niri-validate-report = pkgs.writeShellApplication {
    name = "niri-validate-report";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      report=$1
      mkdir -p "$(dirname "$report")"
      tmp=$(mktemp "$report.XXXXXX")
      trap 'rm -f "$tmp"' EXIT
      set +e
      out=$(${niriBin} validate 2>&1)
      code=$?
      set -e
      {
        echo "time: $(date --iso-8601=seconds)"
        echo "exit: $code"
        echo "$out"
      } > "$tmp"
      chmod 644 "$tmp"
      mv "$tmp" "$report"
    '';
  };
  # nixGL-wrapped like the other GL programs; null keeps an external niri.
  wrappedNiri = config.lib.nixGL.wrap cfg.package;
  niriExe = "${niriInstalled}/bin/niri";
  # Systemd only (the stock script also covers dinit), running the wrapped binary's units.
  niri-session = pkgs.writeShellScriptBin "niri-session" ''
    if [ -n "''${SHELL:-}" ] && [ "''${1:-}" != '-l' ] && grep -q "$SHELL" /etc/shells \
       && ! echo "$SHELL" | grep -qE 'false|nologin'; then
      exec "$SHELL" -l -c "$0 -l"
    fi
    if systemctl --user -q is-active niri.service; then
      echo 'A niri session is already running.'
      exit 1
    fi
    systemctl --user reset-failed
    systemctl --user import-environment
    dbus-update-activation-environment --all
    systemctl --user --wait start niri.service
    systemctl --user start --job-mode=replace-irreversibly niri-shutdown.target
    systemctl --user unset-environment WAYLAND_DISPLAY DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP NIRI_SOCKET
  '';
  sessionDesktop = pkgs.writeText "niri.desktop" ''
    [Desktop Entry]
    Name=Niri
    Comment=A scrollable-tiling Wayland compositor
    Exec=${config.home.homeDirectory}/.nix-profile/bin/niri-session
    Type=Application
    DesktopNames=niri
  '';
  # What gets installed: the wrapped niri with our session script and session
  # entry in place of the stock ones, which start the unwrapped niri.
  niriInstalled = pkgs.symlinkJoin {
    name = "niri-installed";
    paths = [
      niri-session
      wrappedNiri
    ];
    postBuild = ''
      # lib/systemd/user points at the unwrapped units; use the patched ones
      rm "$out/lib/systemd/user"
      ln -s "$out/share/systemd/user" "$out/lib/systemd/user"
      rm "$out/share/wayland-sessions/niri.desktop"
      cp ${sessionDesktop} "$out/share/wayland-sessions/niri.desktop"
    '';
  };
  # Fails when any installed file but the wrapper itself names the unwrapped niri.
  niriCheck = pkgs.runCommand "niri-installed-check" { } ''
    bad=$(grep -RlF ${cfg.package} ${niriInstalled}/ --exclude=niri | head || true)
    if [ -n "$bad" ]; then echo "reach the unwrapped niri: $bad"; exit 1; fi
    grep -qF nixGLCombinedWrapper ${niriInstalled}/bin/niri
    touch $out
  '';
  # workspaces.kdl is machine-local; without one, QWER go on the primary display and ASDF on the
  # second (all eight on the only one), named by output so no hardware names are needed here.
  # A display of the Tab key's own comes on top (tabDisplay).
  localWorkspaces = builtins.pathExists ./workspaces.kdl;
  liveFiles = [
    "binds"
    "input"
    "layout"
    "misc"
    "rules"
    "local"
  ]
  ++ lib.optional cfg.has2612 "rules-26.12"
  ++ lib.optional localWorkspaces "workspaces";
  defaultWorkspaces =
    let
      primary = lib.findFirst (d: d.main) (lib.head cfg.displays) cfg.displays;
      others = lib.filter (d: d.name != primary.name) cfg.displays;
      second = if others == [ ] then primary else lib.head others;
      workspace = output: name: ''
        workspace "${name}" {
          open-on-output "${output.name}"
        }
      '';
    in
    if cfg.displays == [ ] then
      lib.concatMapStrings (name: "workspace \"${name}\"\n") (lib.stringToCharacters "QWERASDF")
    else
      lib.concatMapStrings (workspace primary) (lib.stringToCharacters "QWER")
      + lib.concatMapStrings (workspace second) (lib.stringToCharacters "ASDF")
      + lib.optionalString (cfg.tabDisplay != null) (
        workspace { name = cfg.tabDisplay; } "TAB"
        + ''
          binds {
            Mod+Tab { spawn-sh "~/.config/niri/mine/focus-or-switch-workspace.sh TAB"; }
            Mod+Shift+Tab { move-column-to-workspace "TAB"; }
          }
        ''
      );
in
{
  options.modules.niri = {
    enable = lib.mkEnableOption "the niri window manager";
    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = pkgs.niri;
      defaultText = lib.literalExpression "pkgs.niri";
      description = ''
        The niri to install, wrapped with nixGL for the host's drivers.

        Set it to null to keep using a niri built outside the dotfiles (for
        example a cargo build in /usr/local/bin, or the one NixOS installs).
        The module then installs no compositor, no niri-session and no user
        units; the session entry and units are yours to provide.

        With a package, home-manager cannot write to /usr/share, so copy the
        session entry for the display manager once:

          sudo cp ~/.config/niri/niri.desktop /usr/share/wayland-sessions/niri.desktop

        It starts ~/.nix-profile/bin/niri-session, which runs niri.service
        (in ~/.local/share/systemd/user, running the wrapped binary).
      '';
    };
    check = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      readOnly = true;
      default = if cfg.package == null then null else niriCheck;
      description = "Build fails when an installed niri file reaches the unwrapped binary.";
    };
    secretPortal = lib.mkOption {
      type = lib.types.str;
      default = "gnome-keyring";
      description = "The portal backend that keeps secrets for sandboxed programs: named as its file in share/xdg-desktop-portal/portals (gnome-keyring, oo7-portal).";
    };
    displays = lib.mkOption {
      type = import ../displays.nix { inherit lib; };
      default = [ ];
      description = "Physical outputs to configure.";
    };
    tabDisplay = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eDP-1";
      description = "Output of a ninth workspace, TAB: Mod+Tab goes there, Mod+Shift+Tab moves a column there. For hosts without a workspaces.kdl of their own.";
    };
    tabletDisplay = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eDP-1";
      description = "Output a drawing tablet's pen moves on (with has2612 only on its active window); null spans every output.";
    };
    has2612 = lib.mkEnableOption "what needs niri 26.12 or newer (rules-26.12.kdl); an older niri refuses the whole configuration with it";
    focusHold = {
      enable =
        lib.mkEnableOption "focus hold: focus stays on a window matching a rule while it is open"
        // {
          default = true;
        };
      rules = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              app_id = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Regex searched in the app ID.";
              };
              title = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Regex searched in the title.";
              };
              max_opens = lib.mkOption {
                type = lib.types.ints.positive;
                default = 3;
                description = "Matching windows opening this many times within window_secs stops the rule being enforced.";
              };
              window_secs = lib.mkOption {
                type = lib.types.ints.positive;
                default = 30;
                description = "Seconds in which max_opens opens count as a respawn loop.";
              };
              pause_secs = lib.mkOption {
                type = lib.types.ints.positive;
                default = 300;
                description = "Seconds a rule stays unenforced after a respawn loop.";
              };
            };
          }
        );
        default = [
          { app_id = "^moonlander-cheatsheet$"; }
          { app_id = "pinentry"; }
          # DMS's own polkit agent
          {
            app_id = "^com\\.danklinux\\.dms$";
            title = "^Authentication$";
          }
          { app_id = "gcr-prompter"; }
          {
            app_id = "^org\\.keepassxc\\.KeePassXC$";
            title = "^Unlock Database";
          }
        ];
        description = "Windows that hold focus; both regexes of a rule must match, an unset one matches anything.";
      };
    };
    validateReport = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        File that receives the result of `niri validate` (time, exit code, output), rewritten at login
        and whenever a file under ~/.config/niri (or the checkout's live niri files) changes.
        Null disables it.
      '';
    };
    screencastAutoselect = lib.mkEnableOption ''
      screen sharing without the picker dialog: ScreenCast goes to niri-autoselect-portal, which always
      shares niri's Dynamic Cast Target, and a watcher points each new share at the focused monitor
      (set-dynamic-cast-window/-monitor switch it afterwards). Needs an xdg-desktop-portal that reads
      backends from ~/.local/share/xdg-desktop-portal/portals (1.22 does) and a niri that reports
      casts in its event stream'';
  };

  imports = [
    ../fuzzel
    ../swaylock
  ];

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        modules.fuzzel.enable = lib.mkDefault true;
        modules.swaylock.enable = lib.mkDefault true;

        programs.jq.enable = true;

        home.packages = [
          niri-shake-cursor
        ]
        ++ lib.optional (cfg.package != null) niriInstalled
        ++ (with pkgs; [
          swaybg
          nirius
          wl-freeze
          # 0.5, from the input niri is pinned to (flake.nix)
          nixpkgs-niri.legacyPackages.${pkgs.stdenv.hostPlatform.system}.wtype
        ]);

        # The units go to ~/.local/share/systemd/user, which systemd reads and sd-switch does not: a
        # switch must never stop the running compositor. sd-switch manages ~/.config/systemd/user, and
        # stops an active unit there whenever the previous generation lacks it (X-RestartIfChanged=false
        # does not help then); that ends the session and kills the switch, so the generation is never
        # recorded and every later switch stops niri again. A changed unit takes effect at the next login.
        xdg.dataFile = lib.mkIf (cfg.package != null) {
          "systemd/user/niri.service".text = ''
            [Unit]
            Description=A scrollable-tiling Wayland compositor
            BindsTo=graphical-session.target
            Before=graphical-session.target
            Wants=graphical-session-pre.target
            After=graphical-session-pre.target
            Wants=xdg-desktop-autostart.target
            Before=xdg-desktop-autostart.target

            [Service]
            Slice=session.slice
            Type=notify
            ExecStart=${niriExe} --session
          '';
          "systemd/user/niri-shutdown.target".text = ''
            [Unit]
            Description=Shutdown running niri session
            DefaultDependencies=no
            StopWhenUnneeded=true
            Conflicts=graphical-session.target graphical-session-pre.target
            After=graphical-session.target graphical-session-pre.target
          '';
        };
        xdg.configFile."niri/niri.desktop" = lib.mkIf (cfg.package != null) { source = sessionDesktop; };

        home.file = {
          # mine.kdl only holds the includes and stays a store file: niri resolves
          # them relative to where it was loaded from.
          "niri-mine" = {
            source = ./mine.kdl;
            target = ".config/niri/mine.kdl";
          };
          "niri-focus-or-switch-workspace" = {
            source = ./focus-or-switch-workspace.sh;
            target = ".config/niri/mine/focus-or-switch-workspace.sh";
            executable = true;
          };
          "niri-focus-or-spawn-cockpit" = {
            source = ./focus-or-spawn-cockpit.sh;
            target = ".config/niri/mine/focus-or-spawn-cockpit.sh";
            executable = true;
          };
          # Stable paths for the tools binds.kdl spawns, so the binds work without
          # ~/.nix-profile on PATH and binds.kdl needs no store paths.
          "niri-bin" = {
            source = pkgs.linkFarm "niri-bin" [
              {
                name = "wezterm";
                path = lib.getExe config.programs.wezterm.package;
              }
              {
                name = "terminal-here";
                path = lib.getExe terminal-here;
              }
              {
                name = "mpc";
                path = lib.getExe pkgs.mpc;
              }
              {
                name = "playerctl";
                path = lib.getExe pkgs.playerctl;
              }
              {
                name = "nu";
                path = lib.getExe pkgs.nushell;
              }
              {
                name = "screenrecord";
                path = lib.getExe niri-screenrecord;
              }
              {
                name = "qr";
                path = lib.getExe niri-qr;
              }
              {
                name = "cheatsheet";
                path = lib.getExe moonlander-cheatsheet;
              }
              {
                name = "wl-freeze";
                path = lib.getExe pkgs.wl-freeze;
              }
            ];
            target = ".config/niri/bin";
          };
          "niri-outputs" = {
            # A later tablet block may replace input.kdl's whole, so this one repeats left-handed
            text =
              lib.optionalString (cfg.tabletDisplay != null) ''
                input {
                  tablet {
                    left-handed
                    map-to-output "${cfg.tabletDisplay}"
                    ${lib.optionalString cfg.has2612 "map-to-focused-window"}
                  }
                }
              ''
              + builtins.toString (
                map (display: ''
                  output "${display.name}" {
                    mode "${toString display.mode.width}x${toString display.mode.height}@${toString display.mode.rate}"
                    scale ${toString display.scale}
                    transform "${display.transform}"
                    position x=${toString display.position.x} y=${toString display.position.y}
                    ${if display.main or false then "focus-at-startup" else ""}
                    ${
                      if display.vrr == "on" then
                        "variable-refresh-rate"
                      else if display.vrr == "on-demand" then
                        "variable-refresh-rate on-demand=true"
                      else
                        ""
                    }
                    ${
                      if
                        lib.elem display.transform [
                          "90"
                          "270"
                          "flipped-90"
                          "flipped-270"
                        ]
                      then
                        "layout { default-column-width { proportion 1.0; }; }"
                      else
                        ""
                    }
                  }
                '') cfg.displays
              );
            target = ".config/niri/outputs.kdl";
          };
        }
        // lib.optionalAttrs (!localWorkspaces) {
          "niri-workspaces" = {
            text = defaultWorkspaces;
            target = ".config/niri/mine/workspaces.kdl";
          };
        }
        # Edited in place in the checkout, so changes apply without a rebuild.
        // builtins.listToAttrs (
          map (
            file:
            lib.nameValuePair "niri-${file}" {
              source = config.lib.file.mkOutOfStoreSymlink "${config.modules.dotfiles.dir}/modules/wm/niri/${file}.kdl";
              target = ".config/niri/mine/${file}.kdl";
            }
          ) liveFiles
        );

        # config.kdl stays writable (niri and DMS write it), so it can't be a
        # store file; make sure it loads ours, on a fresh machine too.
        home.activation.niriIncludeMine = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          conf="$HOME/.config/niri/config.kdl"
          if ! grep -qs '^include "mine.kdl"' "$conf"; then
            run mkdir -p "$(dirname "$conf")"
            run sh -c "printf '\ninclude \"mine.kdl\"\n' >> \"$conf\""
          fi
        '';
        home.activation.niriWorkspacesHome = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          run ${lib.getExe niri-workspaces-home} || true
        '';

        services.swayidle = {
          enable = true;
          timeouts = [
            {
              timeout = 300;
              command = "niri msg action power-off-monitors";
              resumeCommand = "niri msg action power-on-monitors";
            }
          ];
        };

        systemd.user.services.focus-hold = lib.mkIf cfg.focusHold.enable {
          Unit = {
            Description = "Keeps Niri's focus on held windows (cheat sheet, pinentry, auth dialogs)";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
          };
          Service = {
            ExecStart = "${lib.getExe focus-hold} ${pkgs.writeText "focus-hold.json" (builtins.toJSON cfg.focusHold.rules)}";
            Restart = "on-failure";
            RestartSec = 2;
            # niri comes from the host (/usr/local/bin on the desktop).
            Environment = [
              "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin"
            ];
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };

        # A portal that D-Bus starts before niri has imported WAYLAND_DISPLAY and XDG_CURRENT_DESKTOP never
        # sees the session: screen share hangs with nothing logged until the portal restarts. niri imports
        # its environment before it reports ready, so once the graphical session is up the portals are
        # restarted with it (the same as doing it by hand after every boot).
        systemd.user.services.portals-after-session = {
          Unit = {
            Description = "Restart the desktop portals with the niri session's environment";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            Type = "oneshot";
            ExecStart = "${config.systemd.user.systemctlPath} --user try-restart xdg-desktop-portal-gnome.service xdg-desktop-portal.service";
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };

      }
      (lib.mkIf (cfg.validateReport != null) {
        systemd.user.services.niri-validate = {
          Unit = {
            Description = "Write niri's config validation result to ${cfg.validateReport}";
            # DMS writes its files one after the other at a first login: past the default limit of
            # starts the watch below would fail for good
            StartLimitIntervalSec = 0;
          };
          Service = {
            Type = "oneshot";
            ExecStart = "${lib.getExe niri-validate-report} ${lib.escapeShellArg cfg.validateReport}";
            # niri comes from the host (/usr/local/bin on the desktop).
            Environment = [
              "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin"
            ];
          };
          Install.WantedBy = [ "default.target" ];
        };
        # Directories, not files: the files may be symlinks, and editors replace them. The checkout's
        # niri directory is watched too, as the live files there are only symlinked into ~/.config/niri.
        systemd.user.paths.niri-validate = {
          Unit.Description = "Watch the niri config for changes";
          Path = {
            PathChanged = [
              "%h/.config/niri"
              "%h/.config/niri/mine"
              "%h/.config/niri/dms"
              "${config.modules.dotfiles.dir}/modules/wm/niri"
            ];
            Unit = "niri-validate.service";
          };
          Install.WantedBy = [ "default.target" ];
        };
      })
      (lib.mkIf cfg.screencastAutoselect {
        # The backend's own home-manager module installs these into ~/.nix-profile/share, where neither
        # xdg-desktop-portal nor the session bus looks on a non-NixOS host: the frontend never learns the
        # backend exists. They go to ~/.local/share, which both read.
        xdg.dataFile."xdg-desktop-portal/portals/niri-autoselect.portal".text = ''
          [portal]
          DBusName=${autoselectBus}
          Interfaces=org.freedesktop.impl.portal.ScreenCast
        '';
        xdg.dataFile."dbus-1/services/${autoselectBus}.service".text = ''
          [D-BUS Service]
          Name=${autoselectBus}
          Exec=${lib.getExe niri-autoselect-portal}
          SystemdService=niri-autoselect-portal.service
        '';
        # Replaces niri's own niri-portals.conf (only the first one found is read): its routing plus
        # ScreenCast to the autoselect backend, the gnome picker as the fallback.
        xdg.configFile."xdg-desktop-portal/niri-portals.conf".text = ''
          [preferred]
          default=gnome;gtk;
          org.freedesktop.impl.portal.Access=gtk;
          org.freedesktop.impl.portal.Notification=gtk;
          org.freedesktop.impl.portal.Secret=${cfg.secretPortal};
          org.freedesktop.impl.portal.ScreenCast=niri-autoselect;gnome;
        '';

        systemd.user.services.niri-autoselect-portal = {
          Unit = {
            Description = "ScreenCast portal backend that shares niri's Dynamic Cast Target without a dialog";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
            X-Restart-Triggers = [ "${niri-autoselect-portal}" ];
          };
          Service = {
            Type = "dbus";
            BusName = autoselectBus;
            ExecStart = lib.getExe niri-autoselect-portal;
            Restart = "on-failure";
          };
        };

        systemd.user.services.niri-cast-autotarget = {
          Unit = {
            Description = "Points each new niri Dynamic Cast Target share at the focused monitor";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
          };
          Service = {
            ExecStart = lib.getExe niri-cast-autotarget;
            Restart = "on-failure";
            RestartSec = 2;
            # niri comes from the host (/usr/local/bin on the desktop).
            Environment = [
              "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin"
            ];
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      })
    ]
  );
}
