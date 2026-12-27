# The machines whose Neomoons know each other, by public key: what `nix run
# ~/claude/_tools/neomoon#neomoon-run -- id` prints there (also in ~/claude/.services/remote-run/id).
# Each lets all the others run reading commands on it and read its roles' sessions, and exchanges the
# launcher's commits, its roles' notes and what it has built with Nix with them.
#
# bolttop is one entry for both its installs, as Neomoon takes one id per host: the key is in
# ~/.local/state/neomoon/run, which the move of /home to the main disk takes along. A rescue
# install that has made a key of its own is not known to the others.
{
  lib,
  options,
  self,
}:
let
  ids = {
    rivettop = "71c63009dbeca5689923ed6b7c25f66f7d1e8eca9cf806510c8bef2e82aa94e9";
    bolttop = "b76c3e39c6d5c397d01829798fd2dd99bef461ce27e67be4d2456c819994c0d0";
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
  # The phone is paired with bolttop and reaches rivettop's roles through it. What can pose as
  # the phone on bolttop can write to them too; the user accepted that (2026-12-27)
  // lib.optionalAttrs (known ? devices && self == "rivettop") { devices = true; }
  // lib.optionalAttrs (known ? packages) { packages = true; }
) (removeAttrs ids [ self ])
