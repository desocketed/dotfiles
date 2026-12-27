# The machines whose Neomoons know each other, by public key: what `nix run
# ~/claude/_tools/neomoon#neomoon-run -- id` prints there (also in ~/claude/.services/remote-run/id).
# Each lets all the others run reading commands on it and exchanges the launcher's commits with them.
{
  lib,
  options,
  self,
}:
let
  ids = {
    laptop = "71c63009dbeca5689923ed6b7c25f66f7d1e8eca9cf806510c8bef2e82aa94e9";
    desktop = "b76c3e39c6d5c397d01829798fd2dd99bef461ce27e67be4d2456c819994c0d0";
  };
  # A launcher from before the commits option refuses it
  commits = options.programs.neomoon.hosts.type.getSubOptions [ ] ? commits;
in
lib.mapAttrs (
  _: id:
  {
    inherit id;
    read = true;
  }
  // lib.optionalAttrs commits { commits = true; }
) (removeAttrs ids [ self ])
