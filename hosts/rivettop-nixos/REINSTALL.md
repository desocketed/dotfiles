# Reinstalling the laptop from scratch

Rebuilds the layout in `./disk.nix`: a 1 GB EFI system partition and btrfs with the subvolumes
`@root`, `@nix`, `@home`, `@persist`, `@log` and `@swap`. **The whole disk is wiped.** Needs a NixOS unstable minimal ISO on a
USB stick, a network and a second drive for the backup.

## Before wiping

1. Back up to the second drive: all of `/home` that matters (`~/claude`, `~/.ssh`), and this
   checkout with its gitignored files (`hosts/local.nix`, `hosts/rivettop-nixos/local.nix`,
   the niri `local.kdl` and `workspaces.kdl`), for example `cp -a <checkout> <drive>/dotfiles`.
   Outside `/home`, take what you do not want to set up again, such as
   `/etc/NetworkManager/system-connections` and `/etc/ssh` (the host keys).

## On the installer

2. In the firmware turn Secure Boot off, then boot the stick. Connect with `nmtui`.
3. Get the checkout into `/tmp/dotfiles` (`lsblk -f` names the backup drive's partition):

       sudo -i
       mount --mkdir /dev/<partition> /media
       cp -a /media/dotfiles /tmp/dotfiles
       cd /tmp/dotfiles

4. Set `host.disk` in `hosts/rivettop-nixos/local.nix` to the laptop's own disk, from
   `ls -l /dev/disk/by-id/ | grep nvme` and `lsblk -o NAME,SIZE,MODEL,SERIAL`.
5. Partition, format and mount under `/mnt`. This wipes `host.disk`: the first command prints
   it, so check it before the second, and again when disko asks to confirm.

   First `ls /dev/disk/by-partlabel/`: no other disk may already carry `disk-main-ESP` or
   `disk-main-root` (the script formats and mounts by those labels).

       alias n='nix --experimental-features "nix-command flakes"'
       n eval --raw path:.#nixosConfigurations.rivettop.config.disko.devices.disk.main.device; echo
       n run path:.#nixosConfigurations.rivettop.config.system.build.destroyFormatMount

   Check before going on: `findmnt -R /mnt` shows `/mnt`, `/mnt/nix` and `/mnt/home` with
   `compress=zstd,noatime`, and `/mnt/boot`.

6. **Regenerate the hardware file.** The committed one names the old filesystems' UUIDs, so a
   system built from it would not boot. Unlike on the desktop, keep the filesystems in it:

       nixos-generate-config --root /mnt --show-hardware-config \
           > hosts/rivettop-nixos/hardware.nix

   It should name `/`, `/nix`, `/home`, `/persist`, `/var/log`, `/swap` and `/boot`, and
   `swapDevices = [ ];`.

7. Install. `path:` matters: it includes the gitignored `local.nix`.

       nixos-install --flake path:/tmp/dotfiles#rivettop --no-root-passwd

8. The root is empty at every boot (`../nixos-impermanence.nix`), so the password and the machine id
   go where they are kept. `mkpasswd` asks for the password; without the file there is no `sudo`:

       install -d -m 700 /mnt/persist/passwords
       n shell nixpkgs#mkpasswd -c mkpasswd -m yescrypt | install -m 600 /dev/stdin /mnt/persist/passwords/<user>
       mkdir -p /mnt/persist/etc /mnt/persist/var/lib/nixos
       systemd-machine-id-setup --root=/mnt/persist
       cp -a /mnt/var/lib/nixos/. /mnt/persist/var/lib/nixos/
9. Copy the checkout to where `hosts/local.nix` says it is (`modules.dotfiles.dir`), then reboot:

       cp -a /tmp/dotfiles /mnt/home/<user>/dotfiles
       nixos-enter --root /mnt -c 'chown -R <user>:users /home/<user>/dotfiles'
       reboot

## First boot

10. Restore `~/claude`, `~/.ssh` and the rest of the backup.
11. `cd ~/dotfiles && just profile rivettop && just system && just home`, then log out and in
    again.
12. Commit the new `hosts/rivettop-nixos/hardware.nix`.

## Notes

- **The ESP is 1 GB.** That is small if Secure Boot with extra signed kernels is ever wanted on
  this laptop. A reinstall is the moment to make it 4 GB: change `espSize` in `./disk.nix`
  before step 5.
- **The declaration holds only the disk layout.** The gitignored local files, `~/claude` and
  everything else in `/home` come from the backup. The swap file does not: NixOS creates it
  again (`swapDevices` in `./default.nix`).
