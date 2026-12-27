# `just generations`: the record of hosts/nixos-generations.nix set against the journal. The host's
# own journalctl reads it
{ writeShellApplication, python3 }:
writeShellApplication {
  name = "generations-report";
  text = ''exec ${python3}/bin/python3 -I ${./report.py} "$@"'';
}
