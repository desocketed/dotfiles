{ pkgs, config, lib, crane, qmk_firmware, ... }:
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
    runtimeInputs = with pkgs; [ wf-recorder slurp wl-clipboard libnotify coreutils ];
    text = builtins.readFile ./screenrecord.sh;
  };
  # Region QR decode to the clipboard (binds.kdl)
  niri-qr = pkgs.writeShellApplication {
    name = "niri-qr";
    runtimeInputs = with pkgs; [ grim slurp zbar wl-clipboard libnotify ];
    text = builtins.readFile ./qr.sh;
  };
  # Moonlander layer cheat sheet, toggled by one key (binds.kdl)
  moonlander-cheatsheet = pkgs.callPackage ../../../pkgs/moonlander-cheatsheet { qmkSrc = qmk_firmware; };
  focus-hold = pkgs.callPackage ../../../pkgs/focus-hold { craneLib = crane.mkLib pkgs; };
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
    paths = [ niri-session wrappedNiri ];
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
  liveFiles =[ "binds" "input" "layout" "misc" "rules" "workspaces" "local" ];
in {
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
        (in ~/.config/systemd/user, running the wrapped binary).
      '';
    };
    check = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      readOnly = true;
      default = if cfg.package == null then null else niriCheck;
      description = "Build fails when an installed niri file reaches the unwrapped binary.";
    };
    displays = lib.mkOption {
      type = import ../displays.nix { inherit lib; };
      default = [ ];
      description = "Physical outputs to configure.";
    };
    focusHold = {
      enable = lib.mkEnableOption "focus hold: focus stays on a window matching a rule while it is open" // { default = true; };
      rules = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            app_id = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Regex searched in the app ID."; };
            title = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Regex searched in the title."; };
          };
        });
        default = [
          { app_id = "^moonlander-cheatsheet$"; }
          { app_id = "pinentry"; }
          # DMS's own polkit agent
          { app_id = "^com\\.danklinux\\.dms$"; title = "^Authentication$"; }
          { app_id = "gcr-prompter"; }
          { app_id = "^org\\.keepassxc\\.KeePassXC$"; title = "^Unlock Database"; }
        ];
        description = "Windows that hold focus; both regexes of a rule must match, an unset one matches anything.";
      };
    };
  };

  imports = [
    ../fuzzel
    ../swaylock
  ];

  config = lib.mkIf cfg.enable {
    modules.fuzzel.enable = lib.mkDefault true;
    modules.swaylock.enable = lib.mkDefault true;

    programs.jq.enable = true;

    home.packages = [
      niri-shake-cursor
    ] ++ lib.optional (cfg.package != null) niriInstalled
    ++ (with pkgs; [
      swaybg
      nirius
      wl-freeze
    ]);

    # Plain files, not systemd.user.services: a switch must not restart the
    # running compositor.
    xdg.configFile = lib.mkIf (cfg.package != null) {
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
      "niri/niri.desktop".source = sessionDesktop;
    };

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
          { name = "wezterm"; path = lib.getExe config.programs.wezterm.package; }
          { name = "emacs"; path = "${config.services.emacs.package}/bin/emacs"; }
          { name = "emacsclient"; path = "${config.services.emacs.package}/bin/emacsclient"; }
          { name = "mpc"; path = lib.getExe pkgs.mpc; }
          { name = "playerctl"; path = lib.getExe pkgs.playerctl; }
          { name = "nu"; path = lib.getExe pkgs.nushell; }
          { name = "screenrecord"; path = lib.getExe niri-screenrecord; }
          { name = "qr"; path = lib.getExe niri-qr; }
          { name = "cheatsheet"; path = lib.getExe moonlander-cheatsheet; }
          { name = "wl-freeze"; path = lib.getExe pkgs.wl-freeze; }
        ];
        target = ".config/niri/bin";
      };
      "niri-outputs" = {
        text = builtins.toString (
          map
            (display: ''
              output "${display.name}" {
                mode "${toString display.mode.width}x${toString display.mode.height}@${toString display.mode.rate}"
                scale ${toString display.scale}
                transform "${display.transform}"
                position x=${toString display.position.x} y=${toString display.position.y}
                ${if display.main or false then "focus-at-startup" else ""}
                ${if lib.elem display.transform [ "90" "270" "flipped-90" "flipped-270" ]
                  then "layout { default-column-width { proportion 1.0; } }"
                  else ""}
              }
            '')
            cfg.displays
        );
        target = ".config/niri/outputs.kdl";
      };
    }
    # Edited in place in the checkout, so changes apply without a rebuild.
    // builtins.listToAttrs (map (file: lib.nameValuePair "niri-${file}" {
      source = config.lib.file.mkOutOfStoreSymlink "${config.modules.dotfiles.dir}/modules/wm/niri/${file}.kdl";
      target = ".config/niri/mine/${file}.kdl";
    }) liveFiles);

    # config.kdl stays writable (niri and DMS write it), so it can't be a
    # store file; make sure it loads ours, on a fresh machine too.
    home.activation.niriIncludeMine = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      conf="$HOME/.config/niri/config.kdl"
      if ! grep -qs '^include "mine.kdl"' "$conf"; then
        run mkdir -p "$(dirname "$conf")"
        run sh -c "printf '\ninclude \"mine.kdl\"\n' >> \"$conf\""
      fi
    '';

    services.swayidle = {
      enable = true;
      timeouts = [{
        timeout = 300;
        command = "niri msg action power-off-monitors";
        resumeCommand = "niri msg action power-on-monitors";
      }];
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
        Environment = [ "PATH=%h/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin" ];
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # services.niri-autoselect-portal.enable = true;
  };
}
