# What each NixOS generation is and how it does (./nixos-common.nix). The system names its commit in
# the boot menu and in `nixos-rebuild list-generations`; every boot and every switch adds one line to
# /var/log/generations/log.tsv, which `just generations` sets against the journal.
{
  config,
  lib,
  pkgs,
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

  # record <boot|switch|good> <system>: time, event, generation, store name, revision, boot id
  record = pkgs.writeShellScript "record-generation" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
      ]
    }
    umask 022
    log=/var/log/generations/log.tsv
    profiles=/nix/var/nix/profiles
    event=$1
    system=$(readlink -f "$2")
    boot=$(cat /proc/sys/kernel/random/boot_id)

    # The unit also starts on the switch that brings it, after that switch wrote its own line
    if [ "$event" = boot ] && [ -e "$log" ] && grep -qF -- "$boot" "$log"; then
      exit 0
    fi

    # The profile's own link if it is this system (several generations can be), else the newest that is
    generation=-
    for link in $(ls -v "$profiles"/system-*-link 2>/dev/null) "$profiles/$(readlink "$profiles/system" || true)"; do
      if [ "$(readlink -f "$link")" = "$system" ]; then
        number=''${link##*/system-}
        generation=''${number%-link}
      fi
    done

    mkdir -p "''${log%/*}"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$event" "$generation" \
      "''${system##*/}" ${lib.escapeShellArg revision} "$boot" >>"$log"
    # On disk at once: a crash is what the record is there to show
    sync "$log" "''${log%/*}"
  '';
in
{
  options.host.recordGeneration = lib.mkOption {
    type = lib.types.path;
    internal = true;
    readOnly = true;
    default = record;
    description = "Adds a line to the record (./nixos-boot-proof.nix has one too).";
  };

  config.system.configurationRevision = revision;
  config.system.nixos.label = lib.concatStringsSep "-" (
    lib.sort (a: b: a < b) config.system.nixos.tags ++ [ short ]
  );

  # NIXOS_ACTION is switch-to-configuration's: the activation of a boot has none
  config.system.activationScripts.generationLog = ''
    case ''${NIXOS_ACTION-} in
      switch | test)
        ${record} switch "$systemConfig" || echo "generation log: the switch was not recorded" >&2
        ;;
    esac
  '';

  config.systemd.services.generation-log = {
    description = "Record the booted NixOS generation";
    wantedBy = [ "multi-user.target" ];
    # Active until shutdown, so that no switch runs it again
    restartIfChanged = false;
    unitConfig.RequiresMountsFor = "/var/log";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${record} boot /run/booted-system";
    };
  };
}
