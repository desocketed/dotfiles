# ./nixos-boot-proof.nix in a test machine: a good generation is marked good, one broken on purpose is
# skipped after three tries, and a machine that hangs starts again
{ self }:
let
  common =
    { pkgs, ... }:
    {
      imports = [
        ./nixos-generations.nix
        ./nixos-boot-proof.nix
      ];
      _module.args.self = self;
      host.bootProof.watchdog = true;
      networking.networkmanager.enable = true;

      virtualisation = {
        useBootLoader = true;
        useEFIBoot = true;
        qemu.options = [
          "-device i6300esb"
          "-action watchdog=reset"
        ];
      };
      boot.kernelModules = [ "i6300esb" ];
      boot.loader.systemd-boot.enable = true;
      boot.loader.efi.canTouchEfiVariables = true;
      boot.loader.timeout = 0;
      system.switch.enable = true;
      nix.enable = true;
      # The same one at every start, as on a real machine
      environment.etc."machine-id".text = "1234567890abcdef1234567890abcdef\n";
    };
in
{
  name = "boot-proof";

  nodes.machine =
    { nodes, ... }:
    {
      imports = [ common ];
      system.extraDependencies = [ nodes.broken.system.build.toplevel ];
    };

  # Its network never comes up
  nodes.broken =
    { lib, ... }:
    {
      imports = [ common ];
      systemd.services.NetworkManager.serviceConfig.ExecStart = lib.mkForce [
        ""
        "/run/current-system/sw/bin/false"
      ];
    };

  testScript =
    { nodes, ... }:
    ''
      good = "${nodes.machine.system.build.toplevel}"
      broken = "${nodes.broken.system.build.toplevel}"

      def runs(system):
          machine.wait_for_unit("multi-user.target")
          machine.succeed(f'test "$(readlink -f /run/booted-system)" = {system}')

      machine.start(allow_reboot=True)
      runs(good)

      with subtest("a good generation loses its counter and is recorded"):
          machine.wait_for_unit("systemd-bless-boot.service")
          machine.fail("ls /boot/loader/entries | grep -F +")
          machine.succeed("grep -P '\\tgood\\t1\\t' /var/log/generations/log.tsv")

      with subtest("a broken one is skipped after three tries"):
          machine.succeed(f"nix-env -p /nix/var/nix/profiles/system --set {broken}")
          machine.succeed(f"{broken}/bin/switch-to-configuration boot")
          for _ in range(3):
              machine.reboot()
              runs(broken)
              machine.wait_until_succeeds("systemctl is-failed boot-proof.service")
          machine.reboot()
          runs(good)
          machine.fail("grep -P '\\tgood\\t2\\t' /var/log/generations/log.tsv")

      with subtest("a machine that hangs starts again"):
          machine.succeed("test -e /dev/watchdog0")
          before = machine.succeed("cat /proc/sys/kernel/random/boot_id")
          # systemd stops at a crash of its own, and nothing feeds the watchdog any more
          machine.execute("kill -SEGV 1", check_return=False)
          machine.connected = False
          machine.connect()
          runs(good)
          assert machine.succeed("cat /proc/sys/kernel/random/boot_id") != before
    '';
}
