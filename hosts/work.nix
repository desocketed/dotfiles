{ ... }:
{
  imports = [ ./laptop.nix ];

  # The system's niri, on the distro's Mesa (matched to its kernel): a nixGL-wrapped niri
  # from this flake's newer Mesa refuses the host's older amdgpu DRM and renders in software
  modules.niri.package = null;

  modules.emacs.neomacs.enable = true;

  programs.neomoon = {
    enable = true;
    reportRepo = "dsktd/homun-inbox";
    neomacs = true;
    ports = [ { host = 8080; container = 8080; scope = "host"; } ];
    # nm-next trial (Cal 12-15): slot b runs the new tree for the manager, slot a stays on the old one
    editorNext.dev = [ "manager" ];
  };
}
