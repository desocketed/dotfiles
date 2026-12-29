# The Zen browser, started at login without a window: Mod+Z (niri's binds.kdl) then only has to open
# one. It costs about 250 MB while no window is open
{
  config,
  lib,
  pkgs,
  zen-browser,
  ...
}:
let
  cfg = config.modules.zen;

  # Firefox on Linux ends with its last window; this start-up script makes it stay, as on macOS.
  # Ctrl+Q still quits. The files are put beside the real binary, the only place it reads them
  # from (not beside the wrapper, where the wrapper's own extraPrefs go)
  autoconfig = pkgs.writeText "stay-running.js" ''
    pref("general.config.filename", "stay-running.cfg");
    pref("general.config.obscure_value", 0);
    pref("general.config.sandbox_enabled", false);
  '';
  script = pkgs.writeText "stay-running.cfg" ''
    // The first line is skipped
    Services.startup.enterLastWindowClosingSurvivalArea();
  '';
  unwrapped =
    zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta-unwrapped.overrideAttrs
      (old: {
        postInstall = (old.postInstall or "") + ''
          app=$(echo $out/lib/zen-bin-*)
          chmod u+w $app $app/defaults/pref
          cp ${autoconfig} $app/defaults/pref/stay-running.js
          cp ${script} $app/stay-running.cfg
        '';
      });
  package = import "${zen-browser}/wrap-zen.nix" pkgs.wrapFirefox unwrapped { icon = "zen-browser"; };
in
{
  options.modules.zen.enable = lib.mkEnableOption "the Zen browser, waiting without a window from login on";

  config = lib.mkIf cfg.enable {
    home.packages = [ package ];

    systemd.user.services.zen = {
      Unit = {
        Description = "Zen browser, waiting for its first window";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
        # A switch leaves the open browser alone; a new version comes with the next login
        X-SwitchMethod = "keep-old";
      };
      Service = {
        ExecStart = "${package}/bin/zen-beta --silent";
        Restart = "on-failure";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
