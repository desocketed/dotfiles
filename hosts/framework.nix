# Cal's own Framework laptop (NixOS): the desktop's personal setup, minus its
# monitors, GPU and devices (headset, Moonlander, container host)
{ pkgs, ... }:
{
  imports = [ ./laptop.nix ];

  modules = {
    # NixOS installs niri, its units and session file
    niri.package = null;
    # No account password yet (keys and autologin only), so a lock would lock Cal
    # out; DMS keeps the desktop's never-lock settings
    swaylock.enable = false;
    dms.enable = true;

    audio.enable = true;
    discord.enable = true;
    music.enable = true;
    settop-play.enable = true;
    pass.enable = true;
    syncthing.enable = true;
    # Neomoon from the container host, through its gateway
    neomoon-remote.enable = true;
    # Over iroh, not the VPN, with this machine's iroh key as the login: the
    # ticket and the key live in ~/.config/neomoon-remote/
    neomoon-remote.tunnel.enable = true;
  };

  # A browser of its own, for a captive portal away from home
  home.packages = [ pkgs.firefox ];
}
