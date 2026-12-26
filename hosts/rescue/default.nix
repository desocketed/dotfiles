# The rescue system of a USB stick that also holds other ISOs. It runs from RAM and takes SSH by key through iroh,
# found by the stick's key alone: no relay box, address or open port. Nothing to type there with a network cable; `nmtui` for Wi-Fi.
#
#   nix build .#nixosConfigurations.rescue.config.system.build.stick    what goes on the stick's boot partition
#
# The stick has two partitions:
#   RESCUE (FAT32, EFI)  the tree built here, plus `key` (64 hex digits, the stick's iroh key) and `authorized_keys`
#   ISOS (ext4)          any number of .iso files; the menu lists those that can start from a file (./grub.cfg)
# Both keys are only on the stick, so what is built here holds no secret. Secure Boot has to be off.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  # nixpkgs has a package named symlinks now, which its own initrd builder takes for the argument of that name
  ramdisk = config.system.build.netbootRamdisk.override { symlinks = { }; };
  # 0.39 ends, and every login with it, when one connection attempt cannot be accepted, a stray packet say. Upstream
  # fixed it in 0.40: back to the plain package once nixpkgs has that
  dumbpipe = pkgs.dumbpipe.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      sed -i '/let Ok(connecting) = incoming.accept() else {/{n;s/break;/continue;/}' src/main.rs
      test "$(grep -A1 'let Ok(connecting) = incoming.accept() else {' src/main.rs | grep -c 'continue;')" = 2
    '';
    doCheck = false;
  });
  screen = pkgs.callPackage ../../pkgs/rescue-screen { };
  tools = lib.makeBinPath (
    with pkgs;
    [
      iproute2
      systemd
      tmux
      util-linux
    ]
  );
in
{
  imports = [ (modulesPath + "/installer/netboot/netboot-minimal.nix") ];

  networking.hostName = "rescue";
  networking.networkmanager.enable = true;
  # The minimal profile turns it off above the usual priority: Radeons and many network cards do not work without
  hardware.enableRedistributableFirmware = lib.mkForce true;

  # Mounted for as long as the system runs: sshd reads its keys at every login
  fileSystems."/stick" = {
    device = "/dev/disk/by-label/RESCUE";
    fsType = "vfat";
    options = [
      "ro"
      "umask=077"
      "nofail"
    ];
  };

  # Only root and only by key: the installer's own accounts have no password
  services.openssh = {
    enable = true;
    authorizedKeysFiles = [ "/stick/authorized_keys" ];
    settings = {
      AllowUsers = [ "root" ];
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  systemd.services.call-home = {
    description = "SSH through iroh";
    wantedBy = [ "multi-user.target" ];
    after = [ "sshd.service" ];
    unitConfig = {
      RequiresMountsFor = "/stick";
      StartLimitIntervalSec = 0;
    };
    serviceConfig = {
      Restart = "always";
      RestartSec = 2;
    };
    script = ''
      IROH_SECRET=$(cat /stick/key) exec ${dumbpipe}/bin/dumbpipe listen-tcp --host 127.0.0.1:22
    '';
  };
  # Instead of the installer's, which is about passwords
  services.getty.helpLine = lib.mkForce "`nmtui` for Wi-Fi; Ctrl+Alt+F1 shows what goes on.";

  # The first console shows the connection, the health, the disks, the progress and root's tmux sessions, read only; the
  # others have a shell. kmscon draws it with a real font and all colours; where it cannot, the plain console does
  systemd.services."autovt@tty1".enable = false;
  systemd.services.rescue-screen = {
    description = "What goes on, on the first console";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-user-sessions.service" ];
    unitConfig = {
      OnFailure = "rescue-screen-plain.service";
      StartLimitIntervalSec = 60;
      StartLimitBurst = 3;
    };
    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.kmscon} --vt=tty1 --no-switchvt --term=xterm-256color --login -- ${pkgs.writeShellScript "rescue-screen-fine" ''
        export PATH=${tools} COLORTERM=truecolor
        exec ${lib.getExe screen}
      ''}";
      Restart = "always";
    };
  };
  systemd.services.rescue-screen-plain = {
    description = "What goes on, on the first console without graphics";
    environment = {
      PATH = lib.mkForce tools;
      TERM = "linux";
    };
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      ExecStart = lib.getExe screen;
      StandardInput = "tty";
      StandardOutput = "tty";
      TTYPath = "/dev/tty1";
      TTYReset = true;
      TTYVHangup = true;
      Restart = "always";
      RestartSec = 2;
    };
  };
  fonts.fontconfig.enable = true;
  fonts.fontconfig.defaultFonts.monospace = [ "JetBrains Mono" ];
  fonts.packages = [ pkgs.jetbrains-mono ];

  # A machine that suspends would end the session
  systemd.targets.sleep.enable = false;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # tmux: a dropped connection must not end an install
  environment.systemPackages = with pkgs; [
    ddrescue
    git
    nvme-cli
    smartmontools
    tmux
  ];

  system.build.stick = pkgs.runCommand "rescue-stick" { nativeBuildInputs = [ pkgs.grub2_efi ]; } ''
    mkdir -p $out/EFI/BOOT $out/rescue
    cp ${config.system.build.kernel}/${config.system.boot.loader.kernelFile} $out/rescue/kernel
    cp ${ramdisk}/initrd $out/rescue/initrd
    echo 'set cmdline="init=${config.system.build.toplevel}/init ${toString config.boot.kernelParams}"' > $out/rescue/cmdline.cfg
    cp ${./grub.cfg} $out/EFI/BOOT/grub.cfg
    grub-script-check $out/EFI/BOOT/grub.cfg
    # Holds every module, an ISO's own menu may ask for any; those named are loaded from the start (regexp: the * of grub.cfg)
    grub-mkstandalone --format=x86_64-efi --output=$out/EFI/BOOT/BOOTX64.EFI --locales= --fonts= --themes= \
      --modules="part_gpt part_msdos fat ext2 iso9660 regexp" \
      "boot/grub/grub.cfg=${pkgs.writeText "find-stick.cfg" ''
        search --no-floppy --label RESCUE --set=root
        configfile /EFI/BOOT/grub.cfg
      ''}"
  '';
  system.stateVersion = "27.05";
}
