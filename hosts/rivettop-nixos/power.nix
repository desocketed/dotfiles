# Power on the Framework 13 (Ryzen 7 7840U): the mode follows the charger, and the battery stops at 80 %.
{ lib, pkgs, ... }:
{
  # It ran in the performance mode at 96-100 C with the fan at full speed (2026-12-25)
  systemd.services.power-mode = {
    description = "Balanced on the charger, power-saver on battery";
    wantedBy = [ "multi-user.target" ];
    requires = [ "power-profiles-daemon.service" ];
    after = [ "power-profiles-daemon.service" ];
    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "power-mode";
      RuntimeDirectoryPreserve = true;
      ExecStart = lib.getExe (
        pkgs.writeShellApplication {
          name = "power-mode";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.power-profiles-daemon
          ];
          text = builtins.readFile ./power-mode.sh;
        }
      );
    };
  };
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", KERNEL=="ACAD", ACTION=="change", RUN+="${pkgs.systemd}/bin/systemctl --no-block start power-mode.service"
  '';

  # The laptop's own curve ran the fan at 6900 rpm at 78 C (2026-12-25). This one lets it run warmer:
  # quiet below 80 C, full before the CPU slows itself down at 100 C. It follows the lower of the
  # temperature now and its average, so a short burst makes no noise. Without the service the
  # laptop's own curve is back. Louder for a while: sudo fw-fanctrl use agile, then fw-fanctrl reset
  hardware.fw-fanctrl = {
    enable = true;
    settings = {
      defaultStrategy = "quiet";
      strategies.quiet = {
        movingAverageInterval = 30;
        speedCurve = [
          # never off: a temperature it cannot read counts as 50 C
          {
            temp = 0;
            speed = 15;
          }
          {
            temp = 60;
            speed = 15;
          }
          {
            temp = 70;
            speed = 25;
          }
          {
            temp = 80;
            speed = 38;
          }
          {
            temp = 88;
            speed = 60;
          }
          {
            temp = 95;
            speed = 100;
          }
        ];
      };
    };
  };

  # A battery that is plugged in most of the time ages less when it is not kept full. The laptop's
  # controller holds the limit; before a trip: sudo framework_tool --charge-limit 100 (until the next boot)
  systemd.services.charge-limit = {
    description = "Charge the battery to 80 % at most";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe pkgs.framework-tool} --charge-limit 80";
    };
  };
}
