{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.discord;
  noQuests = cfg.phoenixNoQuests;

  # Loopback proxy that answers Discord's Quest REST endpoints with an empty result (README.md)
  discord-noquests = pkgs.callPackage ../../../pkgs/discord-noquests { };
  stateDir = "${config.xdg.stateHome}/discord-noquests";
  proxy = "http://127.0.0.1:${toString noQuests.port}";

  # `discord` ahead of the distribution's on PATH: the same client, sent through the proxy.
  # No runtimeInputs: the client must not inherit a PATH full of store paths.
  discord-wrapper = pkgs.writeShellApplication {
    name = "discord";
    text = ''
      bundle=${lib.escapeShellArg "${stateDir}/bundle.pem"}
      if [ -s "$bundle" ] && (exec 3<>/dev/tcp/127.0.0.1/${toString noQuests.port}) 2>/dev/null; then
        export HTTPS_PROXY=${proxy} HTTP_PROXY=${proxy} ALL_PROXY=${proxy}
        export https_proxy=${proxy} http_proxy=${proxy} all_proxy=${proxy}
        export NO_PROXY=localhost,127.0.0.1,::1 no_proxy=localhost,127.0.0.1,::1
        # System roots plus the proxy's own CA, which signs for Discord's hosts only
        export SSL_CERT_FILE="$bundle"
        unset SSL_CERT_DIR
      else
        ${lib.getExe pkgs.libnotify} --app-name=Discord --expire-time 8000 \
          "Discord: Quest filter is off" \
          "discord-noquests.service is not running; starting Discord without it." || true
      fi
      exec ${lib.escapeShellArg noQuests.command} "$@"
    '';
  };
in
{
  options.modules.discord = {
    enable = lib.mkEnableOption "Discord as a Firefox app";

    phoenixNoQuests = {
      enable = lib.mkEnableOption ''
        a local proxy that hides Quests from the native Discord client (Phoenix), and a
        `discord` launcher that sends the client through it'';
      port = lib.mkOption {
        type = lib.types.port;
        default = 18474;
        description = "Loopback port of the proxy.";
      };
      command = lib.mkOption {
        type = lib.types.path;
        default = "/usr/bin/discord";
        description = "The distribution's Discord launcher the wrapper execs.";
      };
      systemRoots = lib.mkOption {
        type = lib.types.path;
        default = "/etc/ssl/certs/ca-certificates.crt";
        description = "PEM file of the host's trust roots; the client's bundle is these plus the proxy's CA.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf noQuests.enable {
      home.packages = [ discord-wrapper ];

      systemd.user.services.discord-noquests = {
        Unit.Description = "Loopback proxy that hides Discord Quests";
        Service = {
          ExecStart = lib.escapeShellArgs [
            (lib.getExe discord-noquests)
            "--listen"
            "127.0.0.1:${toString noQuests.port}"
            "--state-dir"
            stateDir
            "--system-roots"
            noQuests.systemRoots
          ];
          Restart = "on-failure";
          RestartSec = 2;
          # The CA key and the bundle are the owner's only
          UMask = "0077";
          NoNewPrivileges = true;
        };
        Install.WantedBy = [ "default.target" ];
      };

      xdg.desktopEntries.discord-phoenix = {
        name = "Discord (Phoenix, no Quests)";
        comment = "The native Discord client behind the Quest filter";
        genericName = "Internet Messenger";
        exec = lib.getExe discord-wrapper;
        icon = "discord";
        type = "Application";
        categories = [
          "Network"
          "InstantMessaging"
        ];
      };
    })

    (lib.mkIf cfg.enable {

      # /* Hide Tab bar with only one Tab - [110] */
      # #tabbrowser-tabs .tabbrowser-tab:only-of-type,
      # #tabbrowser-tabs .tabbrowser-tab:only-of-type + #tabbrowser-arrowscrollbox-periphery {
      #   display:none !important;
      # }
      # #tabbrowser-tabs, #tabbrowser-arrowscrollbox {min-height:0!important;}

      # #TabsToolbar:not(:hover)
      # #alltabs-button {display:none !important;}

      xdg.desktopEntries.discord = {
        name = "Discord (Firefox/Nix)";
        comment = "Discord as a Firefox app";
        genericName = "Internet Messenger";
        exec = "firefox-nightly -P Discord --name discord --no-remote";
        icon = "discord";
        type = "Application";
        categories = [
          "Network"
          "InstantMessaging"
        ];
      };
      home.file."discord-firefox.desktop" = {
        executable = true;
        target = ".local/share/applications/discord-firefox.desktop";
        text = ''
          [Desktop Entry]
          Name=Discord (Firefox/Nix)
          StartupWMClass=discord
          Comment=All-in-one voice and text chat for gamers that's free, secure, and works on both your desktop and phone.
          GenericName=Internet Messenger
          Exec=/usr/bin/firefox-nightly -P Discord --name discord --no-remote
          Icon=discord
          Type=Application
          Categories=Network;InstantMessaging;
          Path=/usr/bin
        '';
      };
    })
  ];
}
