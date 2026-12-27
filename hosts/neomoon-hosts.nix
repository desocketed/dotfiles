# The machines whose Neomoons know each other, by public key: what `nix run
# ~/claude/_tools/neomoon#neomoon-run -- id` prints there (also in ~/claude/.services/remote-run/id).
# Each lets all the others run reading commands on it and read its roles' sessions, and exchanges the
# launcher's commits and its roles' notes with them.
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
  # A launcher from before one of these options refuses it
  known = options.programs.neomoon.hosts.type.getSubOptions [ ];
in
lib.mapAttrs (
  _: id:
  {
    inherit id;
    read = true;
  }
  // lib.optionalAttrs (known ? commits) { commits = true; }
  // lib.optionalAttrs (known ? messages) { messages = true; }
  // lib.optionalAttrs (known ? sessions) { sessions = true; }
  # TODO: once the laptop's Manager has retired (the user, 2026-12-27), to write to the roles of one from the other:
  # // lib.optionalAttrs (known ? words) { words = true; }
) (removeAttrs ids [ self ])
