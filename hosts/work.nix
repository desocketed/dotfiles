{ ... }:
{
  imports = [ ./laptop.nix ];

  # The system's niri, on the distro's Mesa (matched to its kernel): a nixGL-wrapped niri
  # from this flake's newer Mesa refuses the host's older amdgpu DRM and renders in software
  modules.niri.package = null;

  modules.emacs.neomacs.enable = true;

  # Non-NixOS, where Nix's swaylock cannot load the host PAM modules and rejects every
  # password: lock with the distro's /usr/bin/swaylock (needs the distro package)
  modules.swaylock.systemBinary = true;

  programs.neomoon = {
    enable = true;
    reportRepo = "dsktd/homun-inbox";
    neomacs = true;
    ports = [ { host = 8080; container = 8080; scope = "host"; } ];
  };
}
