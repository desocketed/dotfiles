{ ... }:
{
  imports = [ ./laptop.nix ];

  modules.emacs.neomacs.enable = true;

  programs.neomoon = {
    enable = true;
    reportRepo = "dsktd/homun-inbox";
    neomacs = true;
    ports = [ { host = 8080; container = 8080; scope = "host"; } ];
  };
}
