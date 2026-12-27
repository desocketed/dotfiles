# Each NixOS generation names its commit (./nixos-common.nix), in the boot menu and in
# `nixos-rebuild list-generations`.
{
  config,
  lib,
  self,
  ...
}:
let
  # A git flake knows its commit. The `path:` flake of `just system` does not: that recipe writes it
  # into the copy it builds. Any other build from a path (nixos-install) says "unknown"
  written = self + "/.revision";
  revision =
    self.rev or self.dirtyRev
      or (if builtins.pathExists written then lib.trim (builtins.readFile written) else "unknown");

  short =
    if revision == "unknown" then
      revision
    else
      builtins.substring 0 7 revision + lib.optionalString (lib.hasSuffix "-dirty" revision) "-dirty";

in
{
  system.configurationRevision = revision;
  system.nixos.label = lib.concatStringsSep "-" (
    lib.sort (a: b: a < b) config.system.nixos.tags ++ [ short ]
  );
}
