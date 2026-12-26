# The NixOS side of the Cachix cache (hosts/desktop-nixos through ../nixos-common.nix, and
# hosts/framework-nixos). The same cache the home setup names, both from ./local.nix. Set here, the
# whole machine reads from it, so the first `just home` of a new install does too: the home setup can
# only add it for the builds after its own
{ config, lib, ... }:
let
  cfg = config.host.cachix;
in
{
  # The name and key, shared with the home setup (./local.nix.example)
  imports = lib.optional (builtins.pathExists ./local.nix) {
    host.cachix = lib.mapAttrs (_: lib.mkDefault) (import ./local.nix);
  };

  options.host.cachix = {
    name = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Cachix cache every build on this machine reads from; unset leaves it out.";
    };
    publicKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Public signing key of that cache, as shown by cachix (the part after the colon).";
    };
  };

  config.nix.settings = lib.mkIf (cfg.name != null && cfg.publicKey != null) {
    extra-substituters = [ "https://${cfg.name}.cachix.org" ];
    extra-trusted-public-keys = [ "${cfg.name}.cachix.org-1:${cfg.publicKey}" ];
  };
}
