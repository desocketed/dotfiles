{
  config,
  lib,
  pkgs,
  dms,
  crane,
  ...
}:
let
  cfg = config.modules.dms;
  bar-autohide = pkgs.callPackage ../../../pkgs/dms-bar-autohide { craneLib = crane.mkLib pkgs; };
in
{
  options.modules.dms.enable = lib.mkEnableOption "DankMaterialShell, the bar, launcher and notifications in one";

  options.modules.dms.hideEmptyBars = lib.mkOption {
    type = lib.types.attrsOf lib.types.ints.unsigned;
    default = { };
    example = {
      "DP-1" = 0;
      "DP-2" = 0;
    };
    description = ''
      Output name (its connector, or niri's "MAKE MODEL SERIAL") to the index of
      the DMS bar on that output (0 is the first bar in DMS's settings). Each such bar hides itself once the active
      Niri workspace of every output it is on has had no windows for 3 seconds
      (OLED burn-in), and comes out for the pointer at its edge. With a window it
      always shows. Empty turns it off.
    '';
  };

  options.modules.dms.barScreens = lib.mkOption {
    type = lib.types.listOf (lib.types.listOf (lib.types.either lib.types.str lib.types.attrs));
    default = [ ];
    description = ''
      One DMS bar per entry, each on the screens the entry lists (DMS's
      screenPreferences), for hideEmptyBars: DMS hides a whole bar, never one
      screen of it. The single bar on all screens that DMS starts with is copied
      to them, once: bars already set up in DMS's settings are left alone.
      Screens go by model, two of a model being numbered from the left. The first
      bar is also the one a lone screen gets.
    '';
  };

  options.modules.dms.hideNotifications = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "Power status" ];
    description = ''
      Notifications with one of these texts in their title, or as the sender's
      name, are dropped: no popup, nothing in the history. Each is a rule in
      DMS's settings (Notifications, Rules), added when it is not there.
    '';
  };

  options.modules.dms.lock = lib.mkEnableOption ''
    DMS's own lock screen (idle, suspend and logind locks, the launcher's Lock).
    Off, the shell never locks: its lock screen cannot authenticate against Nix's
    PAM on a non-NixOS host'';

  imports = [ dms.homeModules.default ];

  config = lib.mkIf cfg.enable {
    programs.dank-material-shell = {
      enable = true;
      # Started with the graphical session, like mako and waybar
      systemd.enable = true;
      enableCalendarEvents = true;
      # Its Go tests bind a unix socket under the build dir, which is longer
      # than a socket path may be in the sandbox
      # DMS embeds its Qt runtime (dux-qt-base) and draws with GL, so the
      # whole shell needs the host's drivers through nixGL
      package = config.lib.nixGL.wrap (
        dms.packages.${pkgs.stdenv.hostPlatform.system}.dms-shell.overrideAttrs (old: {
          doCheck = false;
          # The desktop never locks (see dmsNeverLock), so the launcher's "Lock" power
          # action only shows a lock screen that cannot be unlocked: drop it
          # (the build's source is only the Go core; the QML lands in $out at install)
          postInstall =
            (old.postInstall or "")
            + lib.optionalString (!cfg.lock) ''
              substituteInPlace $out/share/quickshell/dms/Services/AppSearchService.qml \
                --replace-fail 'const ids = ["lock", ' 'const ids = ['
            '';
        })
      );
    };

    # The desktop never locks: DMS's lock screen cannot authenticate against the
    # Nix PAM here, so turn off every way it locks itself (idle, suspend, logind
    # lock requests, fade, startup). Patches an existing settings.json only.
    home.activation.dmsNeverLock = lib.mkIf (!cfg.lock) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        f="$HOME/.config/DankMaterialShell/settings.json"
        if [ -f "$f" ]; then
          tmp=$(mktemp)
          ${lib.getExe pkgs.jq} '. + {acLockTimeout: 0, batteryLockTimeout: 0, lockBeforeSuspend: false, loginctlLockIntegration: false, fadeToLockEnabled: false, lockAtStartup: false}' "$f" > "$tmp" && $DRY_RUN_CMD mv "$tmp" "$f" || rm -f "$tmp"
        fi
      ''
    );

    # 24-hour clock and imperial weather units (useFahrenheit also switches
    # wind to mph and pressure to inHg). Merged into the settings DMS rewrites.
    home.activation.dmsUnits = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      f="$HOME/.config/DankMaterialShell/settings.json"
      if [ -f "$f" ]; then
        tmp=$(mktemp)
        ${lib.getExe pkgs.jq} '. + {clockFormat: "24h", useFahrenheit: true}' "$f" > "$tmp" && $DRY_RUN_CMD mv "$tmp" "$f" || rm -f "$tmp"
      fi
    '';

    home.activation.dmsHideNotifications = lib.mkIf (cfg.hideNotifications != [ ]) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        f="$HOME/.config/DankMaterialShell/settings.json"
        if [ -f "$f" ]; then
          tmp=$(mktemp)
          ${lib.getExe pkgs.jq} --argjson texts ${lib.escapeShellArg (builtins.toJSON cfg.hideNotifications)} '
            reduce ($texts[] | {field: ("summary", "appName"), pattern: .}) as $r (.;
              if any(.notificationRules[]?; .field == $r.field and .pattern == $r.pattern) then .
              else .notificationRules += [$r + {enabled: true, matchType: "contains", action: "ignore", urgency: "default"}] end)' "$f" > "$tmp" && $DRY_RUN_CMD mv "$tmp" "$f" || rm -f "$tmp"
        fi
      ''
    );

    # A settings file without barConfigs has DMS's default bar: only its widgets need saying,
    # DMS has a fallback for the rest
    home.activation.dmsBarScreens = lib.mkIf (cfg.barScreens != [ ]) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        f="$HOME/.config/DankMaterialShell/settings.json"
        if [ -f "$f" ]; then
          tmp=$(mktemp)
          ${lib.getExe pkgs.jq} --argjson screens ${lib.escapeShellArg (builtins.toJSON cfg.barScreens)} -f ${./bar-screens.jq} "$f" > "$tmp" && $DRY_RUN_CMD mv "$tmp" "$f" || rm -f "$tmp"
        fi
      ''
    );

    # Solid black desktop background: DMS takes "#rrggbb" as a wallpaper path.
    # The "config reloaded" toast is on again (it was off while dms-bar-autohide
    # rewrote the cursor config). Merged into session.json, where DMS keeps them; without
    # that file DMS draws a wallpaper of its own, so it is made when missing. A running DMS
    # does not read the file again and would write over it: it is started again on a change.
    home.activation.dmsBlackBackground = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      f="''${XDG_STATE_HOME:-$HOME/.local/state}/dms/session.json"
      if ! ${lib.getExe pkgs.jq} -e '.wallpaperPath == "#000000" and .perMonitorWallpaper != true and .perModeWallpaper != true' "$f" > /dev/null 2>&1; then
        tmp=$(mktemp)
        { if [ -f "$f" ]; then cat "$f"; else echo '{}'; fi; } \
          | ${lib.getExe pkgs.jq} '. + {wallpaperPath: "#000000", perMonitorWallpaper: false, perModeWallpaper: false, showConfigReloadToast: true}' > "$tmp" \
          && $DRY_RUN_CMD mkdir -p "$(dirname "$f")" \
          && $DRY_RUN_CMD mv "$tmp" "$f" \
          && { $DRY_RUN_CMD ${config.systemd.user.systemctlPath} --user try-restart dms.service || true; } \
          || rm -f "$tmp"
      fi
    '';

    systemd.user.services.dms-bar-autohide = lib.mkIf (cfg.hideEmptyBars != { }) {
      Unit = {
        Description = "Hide DMS bars on outputs whose workspace has no windows";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${lib.getExe bar-autohide} ${pkgs.writeText "dms-bar-autohide.json" (builtins.toJSON cfg.hideEmptyBars)}";
        Restart = "on-failure";
        RestartSec = 2;
        # niri comes from the host (/usr/local/bin on the desktop); dms from the profile.
        Environment = [
          "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin"
        ];
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # DMS runs its own notification server; mako would fight it for the bus name
    modules.notifications.enable = lib.mkForce false;
    modules.waybar.enable = lib.mkForce false;
  };
}
