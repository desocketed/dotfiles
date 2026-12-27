# Windows games on a NixOS host: Proton run by umu (Battle.net first, through the `battlenet`
# command) and the few system settings that are worth having for them. As little X11 as can be:
# the games get no X display. Steam and Lutris come from the host that wants them (the desktop);
# Heroic and gamescope are left out until wanted. Kernels, schedulers and the like are left alone
# until measured.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.host.gaming;

  # nixpkgs has 11-17 here; 11-18 is marked "do not use" upstream and 11-19 fixes Battle.net's
  # folder dialogs. Drop the override once nixpkgs has caught up
  proton-ge = pkgs.proton-ge-bin.overrideAttrs (_: rec {
    version = "GE-Proton11-19";
    toolName = "${version}-x86_64";
    src = pkgs.fetchzip {
      url = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${version}/${version}-x86_64.tar.gz";
      hash = "sha256-Q4C1QvTd1Smnn4cisDpKZkmldcCVGdcdCBLLwsbTXr0=";
    };
  });

  # nixpkgs has the October build; the user asked for this one
  proton-cachyos = pkgs.proton-cachyos-bin.overrideAttrs (_: rec {
    version = "11.0-20261204";
    toolName = "proton-cachyos-${version}-slr-x86_64";
    src = pkgs.fetchzip {
      url = "https://github.com/CachyOS/proton-cachyos/releases/download/cachyos-${version}-slr/proton-cachyos-${version}-slr-x86_64.tar.xz";
      hash = "sha256-U2p6IaV8oX824j2lVS1gv3V2vTn0OmrxgxSj5HFbWBU=";
    };
  });

  # `battlenet <Battle.net-Setup.exe>` once, then `battlenet`. STORE=battlenet is what keeps the
  # login from hanging on its spinner (it turns on writecopy; GE issue 1149). Proton is CachyOS's;
  # BATTLENET_PROTON=ge takes Proton-GE and =wineland the WoW64 build of Proton Wineland, a fork
  # of CachyOS's with more Wayland work (the game's mouselook bug is open, so others to try are
  # worth having). BATTLENET_X11=1 leaves the X display in for a launcher that will not draw
  # without one
  battlenet = pkgs.writeShellScriptBin "battlenet" ''
    export WINEPREFIX="''${WINEPREFIX:-$HOME/Games/battlenet}"
    case "''${BATTLENET_PROTON:-cachyos}" in
      cachyos) export PROTONPATH=${proton-cachyos.steamcompattool} ;;
      ge) export PROTONPATH=${proton-ge.steamcompattool} ;;
      wineland) export PROTONPATH=${pkgs.proton-wineland-wow64-bin.steamcompattool} ;;
      *) echo "battlenet: BATTLENET_PROTON is cachyos, ge or wineland" >&2; exit 2 ;;
    esac
    export GAMEID=umu-default STORE=battlenet
    if [ -z "''${BATTLENET_X11:-}" ]; then
      unset DISPLAY
      export PROTON_ENABLE_WAYLAND=1
    fi
    exec ${lib.getExe' pkgs.umu-launcher "umu-run"} "''${1:-$WINEPREFIX/drive_c/Program Files (x86)/Battle.net/Battle.net Launcher.exe}"
  '';

  # "Install" on curseforge.com opens curseforge://install?addonId=..&fileId=..: WowUp takes it and
  # puts the addon into the game's folder, but its package does not say so to the desktop
  curseforge = pkgs.makeDesktopItem {
    name = "wowup-curseforge";
    desktopName = "WowUp (CurseForge links)";
    exec = "${lib.getExe pkgs.wowup-cf} --no-sandbox %u";
    icon = "wowup-cf";
    noDisplay = true;
    mimeTypes = [ "x-scheme-handler/curseforge" ];
    startupWMClass = "WowUp-CF";
  };
in
{
  options.host.gaming = {
    enable = lib.mkEnableOption "the launchers and settings for Windows games";
    desktop = lib.mkEnableOption "the parts for a machine with its own Radeon card (fan curve, undervolt)";
  };

  config = lib.mkIf cfg.enable {
    programs.gamemode.enable = true;
    # Battle.net itself is a 32-bit program
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };
    users.users.${config.host.user}.extraGroups = [ "gamemode" ];

    environment.systemPackages = with pkgs; [
      battlenet
      wowup-cf
      curseforge
      umu-launcher
      mangohud
      amdgpu_top
    ];

    nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "wowup-cf";
    xdg.mime.defaultApplications."x-scheme-handler/curseforge" = "wowup-curseforge.desktop";

    # Proton uses /dev/ntsync when it is there, and falls back to fsync when not
    boot.kernelModules = [ "ntsync" ];
    boot.kernel.sysctl = {
      # As SteamOS: a program that takes split locks is not slowed down for it
      "kernel.split_lock_mitigate" = 0;
    }
    // lib.optionalAttrs config.zramSwap.enable {
      # Swap is compressed memory, so reaching for it early and a page at a time is cheap
      "vm.swappiness" = 180;
      "vm.page-cluster" = 0;
    };

    # LACT: the card's fan curve and a mild undervolt; overdrive lets it write them
    hardware.amdgpu.overdrive.enable = cfg.desktop;
    services.lact.enable = cfg.desktop;
  };
}
