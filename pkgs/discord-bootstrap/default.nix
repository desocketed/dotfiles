# Discord's own Linux download, unpatched, in an FHS environment: the tarball holds a launcher
# (`discord`) and `updater_bootstrap`, which download the client into the user's configuration
# directory on the first start and keep it current from then on. Nothing of the client is in the
# store, so a new version (or the switch to Phoenix) needs no change here.
{
  lib,
  stdenvNoCC,
  fetchurl,
  buildFHSEnv,
  makeDesktopItem,
}:
let
  version = "1.0.177";

  # Only the launcher and the bootstrap (4.7 MB). The address names its version and older ones
  # stay up, so the hash holds; a newer tarball is needed only when this bootstrap stops working
  src = fetchurl {
    url = "https://stable.dl2.discordapp.net/distro/app/stable/linux/x64/${version}/Discord.tar.gz";
    hash = "sha256-Jbi1nC39Gs0EKCrlvOv+bvOttiYSbwblrH+Q/7tcbXQ=";
  };

  desktopItem = makeDesktopItem {
    name = "discord";
    desktopName = "Discord";
    genericName = "Internet Messenger";
    exec = "discord --url -- %u";
    icon = "discord";
    categories = [
      "Network"
      "InstantMessaging"
    ];
    mimeTypes = [ "x-scheme-handler/discord" ];
    startupWMClass = "discord";
  };

  # The tarball as it comes: the binaries keep their /lib64 loader and find their libraries in
  # the FHS environment
  unwrapped = stdenvNoCC.mkDerivation {
    pname = "discord-bootstrap-unwrapped";
    inherit version src;
    dontConfigure = true;
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/opt/Discord $out/share/icons/hicolor/256x256/apps
      cp discord updater_bootstrap launcher.conf discord.png $out/opt/Discord/
      ln -s $out/opt/Discord/discord.png $out/share/icons/hicolor/256x256/apps/discord.png
      ln -s ${desktopItem}/share/applications $out/share/applications
      runHook postInstall
    '';
  };
in
buildFHSEnv {
  pname = "discord-bootstrap";
  inherit version;
  executableName = "discord";

  # The libraries nixpkgs gives its own Discord (pkgs/by-name/di/discord/linux.nix, targetPkgs,
  # FHS form), for the Electron client the bootstrap installs; the bootstrap itself opens only
  # libwayland-client, libxkbcommon and the X11 libraries
  targetPkgs =
    pkgs:
    lib.attrValues {
      inherit (pkgs)
        libcxx
        systemdLibs
        libpulseaudio
        libdrm
        libgbm
        alsa-lib
        atk
        at-spi2-atk
        at-spi2-core
        cairo
        cups
        dbus
        expat
        fontconfig
        freetype
        gdk-pixbuf
        glib
        gtk3
        libglvnd
        libnotify
        libx11
        libxcomposite
        libuuid
        libva
        libxcursor
        libxdamage
        libxext
        libxfixes
        libxi
        libxrandr
        libxrender
        libxtst
        nspr
        nss
        libxcb
        libxkbcommon
        pango
        pciutils
        pipewire
        libxscrnsaver
        libappindicator
        libdbusmenu
        wayland
        speechd-minimal
        # Not in nixpkgs' list: the voice module opens it for screen sharing, and without it asks for
        # plain memory only, which niri does not offer (the share ends at once)
        vulkan-loader
        # Electron opens it to reach the keyring (oo7)
        libsecret
        ;
      cc = lib.getLib pkgs.stdenv.cc.cc;
    };

  # No Wayland flags (nixpkgs adds --ozone-platform=wayland under NIXOS_OZONE_WL): the client is
  # Electron 44, which picks Wayland by itself in a Wayland session, and the same arguments
  # would reach Phoenix, which is not Electron. The keyring does need its flag: Electron chooses one
  # by the desktop's name and has none for niri. The launcher finds updater_bootstrap beside it
  runScript = "${unwrapped}/opt/Discord/discord --password-store=gnome-libsecret";

  extraInstallCommands = ''
    ln -s ${unwrapped}/share $out/share
  '';

  passthru = { inherit unwrapped; };

  meta = {
    description = "Discord's self-updating Linux client, started from its official bootstrap";
    homepage = "https://discord.com";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "discord";
    platforms = [ "x86_64-linux" ];
  };
}
