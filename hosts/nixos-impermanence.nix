# The root is new at every boot (host.impermanence.enable): the initrd moves @root aside and makes an
# empty subvolume in its place, so the system is what this repository declares plus the state listed
# here, kept in @persist (mounted at /persist by the host's own files). The last three roots stay in
# the pool's top level (@root-old-1 the newest), to fetch what was missed. @home and the other
# subvolumes are not touched. bolttop-nixos/SAMSUNG.md says how to find missing state.
{
  config,
  lib,
  utils,
  ...
}:
let
  cfg = config.host;
  root = config.fileSystems."/".device;
  device = "${utils.escapeSystemdPath root}.device";
in
{
  options.host.impermanence.enable = lib.mkEnableOption "an empty root at every boot, the declared state kept in /persist";

  config = lib.mkIf cfg.impermanence.enable {
    boot.initrd.systemd.services.new-root = {
      description = "Replace the root subvolume with an empty one";
      wantedBy = [ "initrd.target" ];
      requires = [ device ];
      # A resume from hibernation first: it brings back a system that has the pool mounted, and what is
      # changed on the disk before that breaks the filesystem
      after = [
        device
        "systemd-hibernate-resume.service"
      ];
      before = [ "sysroot.mount" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig.Type = "oneshot";
      # A failure before the move boots the old root; a stop between the move and the new one is
      # made good by the next boot. -R: systemd makes subvolumes inside a root
      script = ''
        mkdir -p /run/pool
        mount -t btrfs -o subvolid=5 ${root} /run/pool
        cd /run/pool
        if [ -e @root ]; then
          [ ! -e @root-old-3 ] || btrfs subvolume delete -R @root-old-3
          [ ! -e @root-old-2 ] || mv @root-old-2 @root-old-3
          [ ! -e @root-old-1 ] || mv @root-old-1 @root-old-2
          mv @root @root-old-1
        fi
        btrfs subvolume create @root
        # Here and not through the persistence module: systemd reads it before any mount of its own
        if [ -s @persist/etc/machine-id ]; then
          mkdir @root/etc
          cp -p @persist/etc/machine-id @root/etc/machine-id
        fi
        cd /
        umount /run/pool
      '';
    };

    fileSystems."/persist".neededForBoot = true;

    environment.persistence."/persist" = {
      hideMounts = true;
      directories = [
        "/etc/NetworkManager/system-connections"
        "/var/lib/NetworkManager"
        "/var/lib/bluetooth"
        # uids, gids and the subuid ranges Podman's files are owned by
        "/var/lib/nixos"
        # timers' last runs, random-seed, the key credentials are sealed with, linger, TPM's public key
        "/var/lib/systemd"
        "/var/lib/tpm2-tss"
        "/var/lib/fwupd"
        "/var/lib/flatpak"
        "/var/lib/containers"
        "/var/lib/power-profiles-daemon"
        "/var/lib/upower"
        # Secure Boot's signing keys (bolttop-nixos/default.nix)
        "/var/lib/sbctl"
      ];
    };

    # Read from where they are kept: nothing to mount before sshd makes or reads them
    services.openssh.hostKeys = [
      {
        type = "ed25519";
        path = "/persist/etc/ssh/ssh_host_ed25519_key";
      }
      {
        type = "rsa";
        bits = 4096;
        path = "/persist/etc/ssh/ssh_host_rsa_key";
      }
    ];

    # /etc/shadow goes with the root, so accounts are made at every boot from what is declared. The
    # password's hash is a file of /persist, root's, mode 600 (bolttop-nixos/INSTALL.md step 22); `passwd` does
    # not outlast a reboot
    users.mutableUsers = false;
    users.users.${cfg.user} = {
      initialHashedPassword = lib.mkForce null;
      hashedPasswordFile = "/persist/passwords/${cfg.user}";
    };
  };
}
