# The machines whose Neomoons know each other, by public key: what `nix run
# ~/claude/_tools/neomoon#neomoon-run -- id` prints there (also in ~/claude/.services/remote-run/id).
# Each lets all the others run reading commands on it and read its roles' sessions, and exchanges the
# launcher's commits, its roles' notes and what it has built with Nix with them.
{
  lib,
  options,
  self,
}:
let
  ids = {
    rivettop = "71c63009dbeca5689923ed6b7c25f66f7d1e8eca9cf806510c8bef2e82aa94e9";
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
  # The user writes to the roles of one from the other
  // lib.optionalAttrs (known ? words) { words = true; }
  # The phone is paired with the desktop and reaches the laptop's roles through it. What can pose as
  # the phone on the desktop can write to them too; the user accepted that (2026-12-27)
  // lib.optionalAttrs (known ? devices && self == "rivettop") { devices = true; }
  // lib.optionalAttrs (known ? packages) { packages = true; }
) (removeAttrs ids [ self ])
