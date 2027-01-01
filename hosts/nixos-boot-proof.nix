# A new generation has to prove itself: it gets three tries to start, and the boot menu skips one that
# never managed to, in favour of the newest one that is not bad. `just generations` shows which are proved.
# Tested by ./boot-proof-test.nix. Lanzaboote takes systemd-boot's place where host.secureBoot is on:
# nothing is counted there.
{
  config,
  lib,
  ...
}:
let
  cfg = config.host.bootProof;
in
{
  options.host.bootProof = {
    units = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "NetworkManager.service"
        "systemd-logind.service"
        "getty@tty1.service"
      ];
      description = "The units that have to run for a start to count as good.";
    };
    watchdog = lib.mkEnableOption "the hardware watchdog, which resets a machine that hangs";
  };

  config = {
    boot.loader.systemd-boot.bootCounting = {
      enable = true;
      tries = 3;
    };

    # A kernel that gave up starts again, which uses up a try, and does not wait for a hand
    boot.kernelParams = [ "panic=30" ];
    systemd.settings.Manager = lib.mkIf cfg.watchdog {
      RuntimeWatchdogSec = "60s";
      RebootWatchdogSec = "10min";
    };

    # systemd-bless-boot takes the counter off an entry once boot-complete.target is reached
    systemd.services.boot-proof = {
      description = "Check that this generation started well";
      requiredBy = [ "boot-complete.target" ];
      before = [ "boot-complete.target" ];
      after = [ "generation-log.service" ] ++ cfg.units;
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [ config.systemd.package ];
      script = ''
        # Still up after a while, not only started
        sleep 20
        bad=
        for unit in ${lib.escapeShellArgs cfg.units}; do
          systemctl is-active --quiet "$unit" || bad="$bad $unit"
        done
        if [ -n "$bad" ]; then
          echo "not running:$bad" >&2
          exit 1
        fi
        ${config.host.recordGeneration} good /run/booted-system
      '';
    };
  };
}
