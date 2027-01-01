# Installing bolttop

The machine gets two installs of the same system, each on its own disk:

|        | flake output      | disk                    | partition labels                      | when    |
| ------ | ----------------- | ----------------------- | ------------------------------------- | ------- |
| rescue | `#bolttop-rescue` | Sabrent Rocket 4.0 1 TB | `disk-rescue-ESP`, `disk-rescue-root` | phase 1 |
| main   | `#bolttop`        | Samsung 990 PRO 4 TB    | `disk-main-ESP`, `disk-main-root`     | phase 2 |

The rescue install is the whole desktop plus recovery tools (`./rescue.nix`). It is worked on until
the Samsung arrives and then stays as what the machine boots when the main disk does not. Neither
install names the other's disk, so neither can format or mount it. Neither is encrypted (a decision:
`host.encrypt` in `./disk.nix`; the rescue system must boot with nobody typing).

Each disk is one btrfs pool with eleven subvolumes (the main one twelve, with `@persist`), all in its top level:

| subvolume     | mounted at                             | holds                                                                   |
| ------------- | -------------------------------------- | ----------------------------------------------------------------------- |
| `@root`       | `/`                                    | the system; renewed by a reinstall, on the main install at every boot   |
| `@home`       | `/home`                                | the user's home                                                         |
| `@claude`     | `/home/<user>/claude`                  | the agents' workspace: repositories, worktrees, notes, service state    |
| `@build`      | `/home/<user>/claude/.build`           | build output; never snapshotted, sent or moved                          |
| `@data`       | `/data`                                | backups and recovered files; the user's own directory is `/data/<user>` |
| `@games`      | `/home/<user>/Games`                   | game installs; never snapshotted or sent                                |
| `@containers` | `/home/<user>/.local/share/containers` | rootless Podman's storage; never snapshotted or sent                    |
| `@cache`      | `/home/<user>/.cache`                  | caches; never snapshotted or sent                                       |
| `@nix`        | `/nix`                                 | the store                                                               |
| `@log`        | `/var/log`                             | logs                                                                    |
| `@snapshots`  | `/.snapshots`                          | snapshots (`./backup.nix`)                                              |
| `@persist`    | `/persist`                             | main only: the system state an empty root keeps (`../nixos-impermanence.nix`)  |

`@home`, `@claude` and `@data` are meant to outlive a reinstall. `@claude` is the most important
one and its own subvolume for that: snapshotted more often than home and sent to the rescue disk as
one unit. `@build` is mounted over its `.build` (the path every tool writes to), so those snapshots
and sends never carry build output; it can go to another disk with `host.buildDisk` (a partition
label, `./disk.nix`; the machine boots without that disk). The mount points below the home are
the user's: the service `home-mounts-owner` sets their owner after the mounts at every boot. A disk
installed before `@games`, `@containers` and `@cache` needs them made by hand, in the pool's top
level, before its next `just system`. The checklist for the Samsung is [SAMSUNG.md](SAMSUNG.md).

- **The first install on a disk** is disko's `destroy,format` (steps 7 and 22): everything on that
  disk is lost.
- **Every later reinstall** is `./reinstall-keep-data.sh`, which renews `@root` and leaves `@home`,
  `@claude`, `@data`, `@games`, `@containers` and `@cache` alone: [Reinstalling later](#reinstalling-later-keeping-home-and-data).
  Never run `destroy,format` on a disk whose home, claude or data is wanted.

Placeholders below: `<user>` the login name, `<stick>` the installer's address, `<bolttop>` the
installed system's address, `<checkout>` where `hosts/local.nix` says this repository lives
(`modules.dotfiles.dir`).

## The private files

Gitignored, never committed; they travel inside the checkout. Write them on the installer (or copy
the laptop's `hosts/local.nix` and change it), from the `local.nix.example` beside each.

- `hosts/cachix/local.nix`, optional: the Cachix cache's `name` and `publicKey`, read by both the
  system and the home setup. The token for pushing is not in it (`~/.config/nix/cachix-auth-token`).

- `hosts/bolttop-nixos/local.nix`, one file for both installs: `host.user`, `host.authorizedKeys`,
  `host.initialHashedPassword` (the password's hash: `n run nixpkgs#mkpasswd -- -m yescrypt`),
  optionally `host.name` and `host.rescue.name` (the names on the
  network; defaults `bolttop` and `bolttop-rescue`), `host.rescue.disk` (phase 1), `host.disk`
  (phase 2), optionally `host.buildDisk` and
  `host.rescue.wireguard.{enable,address,privateKeyFile,hub.*}`.
- `hosts/local.nix`, the home profile's: `modules.dotfiles.dir`, `modules.dotfiles.username`,
  `modules.dotfiles.timezone`, `modules.dotfiles.monitors.{main,side}` (the two monitors by make,
  model and serial, from `niri msg outputs`; until then the connector names `DP-1` and `DP-2`),
  `bolttop.threads` to pin Neomoon's Manager container to four cores, `modules.settop-play.*`, `programs.git.settings.user.*`,
  `modules.email.*`, and `programs.neomoon.roleSettings` (the roles' names; a Manager nobody
  attends needs `manager.session.permission_mode`).

## Firmware

1. Enable UEFI boot (CSM off), the AMD fTPM and IOMMU. Leave Secure Boot off.

# Phase 1: the rescue install, on the Sabrent

From the installer stick (`hosts/installer`), over SSH as root. The stick is only a way in: nothing
of it, least of all its WireGuard key, is copied to the installed system.

## The checkout onto the installer

2. On a machine whose checkout has what is to be installed. Neomoon's launcher goes along: the
   desktop's home setup is built from its local `main` (step 11), which may be ahead of the
   published one:

       git -C <checkout> bundle create /tmp/dotfiles.bundle nixnixnix
       git -C ~/claude/.bare/neomoon.git bundle create /tmp/neomoon.bundle main
       scp /tmp/dotfiles.bundle /tmp/neomoon.bundle root@<stick>:/tmp/

3. On the installer:

       git clone -b nixnixnix /tmp/dotfiles.bundle /tmp/dotfiles
       cd /tmp/dotfiles
       git remote set-url origin https://github.com/desocketed/dotfiles
       alias n='nix --experimental-features "nix-command flakes"'

## The disk

4. Look at what is there. NVMe numbers swap between boots: go by model, never by `nvme0`/`nvme1`.

       lsblk -do NAME,SIZE,MODEL,SERIAL
       ls -l /dev/disk/by-id/ | grep -i sabrent
       ls /dev/disk/by-partlabel/ 2>/dev/null
       lspci | grep -iE 'vga|3d'; nproc

   No disk may already carry `disk-rescue-ESP` or `disk-rescue-root` (disko formats and mounts by
   those labels), unless this is a second run and `lsblk -o NAME,PARTLABEL,MODEL` shows them on the
   Sabrent itself.

5. Write `hosts/bolttop-nixos/local.nix` (above). `host.rescue.disk` is the Sabrent's by-id name
   with its serial: the one without `-partN`, and not the `_1` or `nvme-eui.` aliases. Any name
   without "Sabrent" in it is refused at evaluation. Check `host.gpu` in `./default.nix`.

6. **Show what would be wiped, and stop.** The person at the machine reads the model and size and
   says yes before anything else runs:

       d=$(n eval --raw path:.#nixosConfigurations.bolttop-rescue.config.disko.devices.disk.rescue.device); echo "$d"
       lsblk -do NAME,SIZE,MODEL,SERIAL "$(readlink -f "$d")"

   It must say `Sabrent Rocket 4.0 1TB`, 931.5G. Anything else: stop.

7. Partition, format and mount under `/mnt` (disko asks once more before it destroys). The script is
   the system's own; `nix run disko` would first build another one from a second nixpkgs, in RAM. This is
   the first install's step: it wipes the whole disk, `@home`, `@claude` and `@data` included. On a disk
   that already carries this layout use [the reinstall](#reinstalling-later-keeping-home-and-data).

       n run path:.#nixosConfigurations.bolttop-rescue.config.system.build.destroyFormatMount

   Check: `findmnt -R /mnt` shows the eleven subvolumes with `compress=zstd,noatime` (`@claude` at
   `/mnt/home/<user>/claude`, `@build` at its `.build`) and `/mnt/boot`;
   `lsblk -o NAME,SIZE,PARTLABEL,MODEL` shows `disk-rescue-ESP` (2G) and `disk-rescue-root` on the
   Sabrent and nothing new on any other disk.

## The system

8. The hardware file, filesystems left to `./disk.nix` (it serves both installs; commit it later):

       nixos-generate-config --root /mnt --no-filesystems --show-hardware-config \
           > hosts/bolttop-nixos/hardware.nix

9. Install. `path:` matters: it includes the gitignored `local.nix`. The logs of the install stay
   on the new disk, in `/var/log/install` (the installer's memory is gone with the reboot):

       mkdir -p -m 700 /mnt/var/log/install
       nixos-install --flake path:/tmp/dotfiles#bolttop-rescue --no-root-passwd 2>&1 |
           tee /mnt/var/log/install/nixos-install.log

   A pipe hides the exit status: read the last lines before going on. Step 11's script adds its own
   log and the installer's journal there.

10. The password comes from `host.initialHashedPassword` in `local.nix`; step 11's script reads
    `/mnt/etc/shadow` and stops before anything long when the user has none there. Without a hash in
    `local.nix`: `nixos-enter --root /mnt -c 'passwd <user>'`.
11. Write `hosts/local.nix` (above), put the user's home setup into the new system, and reboot
    without the stick:

        sh hosts/bolttop-nixos/install-home.sh bolttop-rescue /tmp/neomoon.bundle
        reboot

    The system that `nixos-install` made does not contain the home setup; `./install-home.sh` adds
    it once (a third argument is the mount point, when it is not `/mnt`). It builds the profile
    into the new disk's store (long where no cache has a package), puts the checkout, the private
    files included, where `hosts/local.nix` says it lives, puts the launcher's repository into
    `~/claude/.bare`, selects the profile and activates the setup as the user. If it fails, fix the
    cause and run it again.

    With a starter kit for the Manager (a directory with `claude/`, copied into `~/claude`, and
    `memory/`, copied into its memory), put it on the installer and name it:
    `STARTER_KIT=/tmp/bolttop-kit sh hosts/bolttop-nixos/install-home.sh …`. No existing file is
    overwritten. The Manager reads its identity at each start, so the kit belongs in before the
    first one. Its memory on the host is under `~/.local/share/claude/claude/` (the Mechanic's
    under `~/.local/share/claude/mechanic/claude/`), not `~/.claude`: inside their containers
    those are `~/.claude`.

## First boot

With step 11's script run, this is all there is to do by hand:

1. **Boot.** The machine logs in on tty1 by itself and starts niri, configured: its binds and
   outputs, the bar, the shell, the user's services. A unit of this first login,
   `home-first-login`, activates the setup a second time for what needs a session (the phone's APK
   build, a `neomacs-doom sync` that failed in the installer) and removes itself;
   `journalctl --user -u home-first-login` shows it.
2. **Claude login.** In a terminal, `neom session attach`: the first time it builds the image
   (minutes) and starts the containers. Log in when Claude asks, with the subscription account (if
   it lands on an API account: `/logout`, `/login`). Detach with `C-p C-q`; do not quit Claude,
   that ends the container. The Mechanic has a login of its own: Neomoon (`neom emacs`) offers
   "Sign in to Claude" for each role that lacks one.
3. **gh login.** `neom session attach --shell`, then `gh auth login` with a fine-grained token for
   the chosen repositories.
4. **Proxy password.** In the same shell, `claude-services proxy-password`.
5. **Pairing.** `neom device add`, and pair the phone with this machine's own app
   (`net.dsktd.neomoon`; the laptop's app stays as it is).

What else still needs a human, none of it before these work:

- the keyring's password (step 15): a secret, typed once, sealed to this machine's TPM;
- DMS's `settings.json` (step 14): DMS writes it only once a setting is changed in it, and until
  then the bar per monitor, the clock and the never-lock settings are not in;
- keys and tokens of your own, which no file of this repository holds (step 16);
- the firmware's boot entry (step 12): its name only, so that two installs can be told apart;
- optional: the WireGuard hub (step 17), the recovered data (step 18), Secure Boot.

Work over SSH (`ssh <user>@<bolttop>`; its host key is new) or at the machine.

12. Name the firmware's boot entry: both installs would be "Linux Boot Manager" there. Find it,
    make one with a name, delete the old one (`XXXX` its number):

        sudo efibootmgr -v        # the "Linux Boot Manager" whose partition is the Sabrent's ESP
        lsblk -o NAME,PARTLABEL   # the number of disk-rescue-ESP on its disk, 1 as a rule
        sudo efibootmgr -c -d "$(readlink -f /dev/disk/by-partlabel/disk-rescue-ESP | sed 's/p[0-9]*$//')" \
            -p 1 -L "NixOS rescue (Sabrent)" -l '\EFI\systemd\systemd-bootx64.efi'
        sudo efibootmgr -b XXXX -B

    Each install also has a "Fallback Linux Boot Manager", behind the first in the order: leave it.
    systemd-boot's own menu already says `rescue` on each of its lines.

13. Check what step 11 left:

        findmnt -no SOURCE ~/claude ~/claude/.build      # ...[/@claude] and ...[/@build]
        stat -c '%U %n' ~/claude ~/claude/.build         # <user>, both
        cat <checkout>/.selected-profile                 # bolttop-rescue
        git -C ~/claude/.bare/neomoon.git log -1 main    # has the commit that flake.lock names
        systemctl --user --failed

14. From now on the setup changes only by `just home`, the system by `just system`:

        cd <checkout>
        just system     # "nothing to switch": the install is that system
        just home

    **On this disk the profile is `bolttop-rescue`, never `bolttop`**: `just system` switches to
    the system of that name. The bar per monitor, the clock and the never-lock settings are patched
    into DMS's `settings.json`, which does not exist at the install: change any setting in DMS so
    that it writes the file, then `just home`.

15. The keyring (oo7) takes its key from a credential sealed to the TPM. Once, as the user, in the
    graphical session:

        mkdir -p ~/.config/credstore.encrypted
        systemd-ask-password -n "Keyring password:" | systemd-creds --user encrypt \
          --name=oo7.keyring-encryption-password - ~/.config/credstore.encrypted/oo7.keyring-encryption-password
        systemctl --user restart oo7-daemon

16. Keys and tokens of your own, for the features that use them: the Cachix push token
    (`~/.config/nix/cachix-auth-token`), `~/.ssh/settop-play` and `~/.ssh/tv-login` for the settop,
    the password store and its GPG key for mail.

17. Optional, the WireGuard hub: as root `umask 077; mkdir -p /etc/wireguard; wg genkey >
/etc/wireguard/hub.key`, give `wg pubkey < /etc/wireguard/hub.key` to the hub as a new peer, set
    `host.rescue.wireguard` in `local.nix`, `just system`. Its own key: not the stick's.

## The recovered data

18. Move what was recovered on 2026-12-25 from its landing disk (the 240 GB SATA SSD, an ext4
    partition labelled `RECOVERED`) into this system's `/data`. It holds two trees: `rescue/claude`,
    the OLD desktop's `~/claude`, and `rescue/home` (ssh, gnupg, a json file). **Neither goes into
    the new `~/claude` or the new home**: this install starts a fresh `~/claude` for new agents
    (step 13), and the old one is kept beside it, to be read. The landing disk is mounted
    read-only and only read:

        lsblk -o NAME,SIZE,MODEL,LABEL,FSTYPE          # RECOVERED, ext4, on the 240 GB SSD
        sudo mount --mkdir -o ro /dev/disk/by-label/RECOVERED /mnt/recovered
        sudo ls -la /mnt/recovered/rescue              # claude, home
        sudo du -sh /mnt/recovered; df -h /data        # it fits
        sudo install -d -m 700 /data/recovered-2026-12-25
        sudo rsync -aHAX --info=progress2 /mnt/recovered/rescue/claude/ /data/recovered-2026-12-25/claude/
        sudo rsync -aHAX --info=progress2 /mnt/recovered/rescue/home/ /data/recovered-2026-12-25/home/
        sudo chmod 700 /data/recovered-2026-12-25/home

    Verify: a second pass that compares every file by checksum and changes nothing. It must print
    no file line (the `chmod` may show as one `.d..p.....  ./` for `home`), and the counts must
    agree, tree by tree:

        for t in claude home; do
          sudo rsync -aHAXc --dry-run --itemize-changes /mnt/recovered/rescue/$t/ /data/recovered-2026-12-25/$t/
          sudo find /mnt/recovered/rescue/$t -type f | wc -l
          sudo find /data/recovered-2026-12-25/$t -type f | wc -l
        done
        sudo ls -la /mnt/recovered /mnt/recovered/rescue   # nothing else there that is wanted
        sudo umount /mnt/recovered

    The files keep the owners they had (numbers of the old system), and the directory is root's,
    mode 700, the keys in `home` with it: read them with `sudo`, and copy what is wanted to
    `/data/<user>`, or single repositories and notes into the new `~/claude`. **Leave the landing
    disk as it is**, unplugged or at least unmounted: it is the second copy until the Samsung
    install is verified (step 25).

# Phase 2: the main install, on the Samsung

The Sabrent is not touched: `#bolttop` declares the Samsung only. Run it from the rescue system
itself, which has everything (the stick works too, as in phase 1).

19. Fit the Samsung, boot the rescue system (the firmware entry of step 12). Then, in `<checkout>`:

        lsblk -do NAME,SIZE,MODEL,SERIAL
        ls -l /dev/disk/by-id/ | grep -i samsung
        ls /dev/disk/by-partlabel/     # disk-rescue-* only: no disk-main-* may exist yet
        findmnt -no SOURCE /           # .../disk-rescue-root, or its device: this system's own disk

20. Set `host.disk` in `hosts/bolttop-nixos/local.nix` to the Samsung's by-id name with its serial.
    Only a `nvme-Samsung_SSD_990_PRO_…4TB_…` name evaluates.

21. **Show what would be wiped, and stop**, as in step 6. The user reads it and says yes:

        alias n='nix --experimental-features "nix-command flakes"'
        d=$(n eval --raw path:.#nixosConfigurations.bolttop.config.disko.devices.disk.main.device); echo "$d"
        lsblk -do NAME,SIZE,MODEL,SERIAL "$(readlink -f "$d")"
        lsblk -o NAME,MOUNTPOINTS "$(readlink -f "$d")"

    It must say `Samsung SSD 990 PRO 4TB`, 3.6T, with nothing mounted. Anything else: stop.

22. Partition, format, mount, install:

        sudo nix --experimental-features "nix-command flakes" run \
            path:.#nixosConfigurations.bolttop.config.system.build.destroyFormatMount
        lsblk -o NAME,SIZE,PARTLABEL,MODEL      # disk-main-* on the Samsung, disk-rescue-* as before
        findmnt -R /mnt
        sudo install -d -m 700 /mnt/persist/passwords
        sudo awk -F: '$1 == "<user>" { print $2 }' /etc/shadow |
            sudo install -m 600 /dev/stdin /mnt/persist/passwords/<user>
        sudo test -s /mnt/persist/passwords/<user> && echo ok      # without it no sudo after the reboot
        sudo mkdir -p -m 700 /mnt/var/log/install
        sudo nixos-install --flake "path:$PWD#bolttop" --no-root-passwd 2>&1 |
            sudo tee /mnt/var/log/install/nixos-install.log

    Then the state the first boot's empty root must find in `/persist`:

        sudo mkdir -p /mnt/persist/etc /mnt/persist/var/lib/nixos
        sudo systemd-machine-id-setup --root=/mnt/persist
        sudo cp -a /mnt/var/lib/nixos/. /mnt/persist/var/lib/nixos/

    The hardware file is phase 1's. The account is made anew at every boot from the hash in
    `/persist/passwords` (`../nixos-impermanence.nix`): to change the password, write another `mkpasswd`
    hash there and run `just system`.

23. Move `/home` and `~/claude`, each as its own subvolume, with Neomoon stopped so that its
    databases are whole: stop the launcher's host service and its containers (`systemctl --user
stop neomoon-host`, then `podman ps` shows none), close the programs that matter. A snapshot
    stops at a subvolume: `@home`'s holds an empty `<user>/claude`, `@claude`'s an empty `.build`,
    which is what the new pool's mounts expect. `sudo btrfs subvolume list /` must show nothing
    nested below `@home` or `@claude` (move such a one by itself, the same way).

        sudo btrfs subvolume snapshot -r /home /.snapshots/home-move
        sudo btrfs subvolume snapshot -r /home/<user>/claude /.snapshots/claude-move
        sudo umount /mnt/home/<user>/.local/share/containers /mnt/home/<user>/.cache /mnt/home/<user>/Games /mnt/home/<user>/claude/.build /mnt/home/<user>/claude /mnt/home
        sudo mount --mkdir -o subvolid=5 /dev/disk/by-partlabel/disk-main-root /mnt-top
        for s in home claude; do
          sudo btrfs send /.snapshots/$s-move | sudo btrfs receive /mnt-top
          sudo btrfs subvolume delete /mnt-top/@$s            # the empty one disko made
          sudo btrfs subvolume snapshot /mnt-top/$s-move /mnt-top/@$s
          sudo btrfs subvolume delete /mnt-top/$s-move
          sudo btrfs subvolume delete /.snapshots/$s-move
        done
        sudo btrfs subvolume list -t /mnt-top                 # @home, @claude, @build and @persist among the twelve
        sudo umount /mnt-top

    Every path here is `/mnt-top/…` or a snapshot: nothing under `/home` itself is deleted. The
    Sabrent keeps its own `/home` and `~/claude` as they were at this moment; they are the copy to
    fall back on. **`@build` is not moved**: the Samsung's stays the empty one disko made, and the
    build output is made again. `@games`, `@containers` and `@cache` are not moved by these lines
    either.

    `/data` goes the same way when the main system is to hold it too (before `/mnt-top` is
    unmounted: `/data` for `/home`, `data-move` for `home-move`, `@data` for `@home`, after
    `sudo umount /mnt/data`). The Sabrent keeps its `/data` either way.

    Then, last, put the home setup into the Samsung's store. The moved home's links name store
    paths of the Sabrent; `./install-home.sh` builds the profile here, links it anew, selects `bolttop` in
    the moved checkout and leaves the Sabrent's home as it is. In `<checkout>`:

        sudo umount -R /mnt
        sudo nix --experimental-features "nix-command flakes" run \
            path:.#nixosConfigurations.bolttop.config.system.build.mount
        sudo sh hosts/bolttop-nixos/install-home.sh bolttop ~/claude/.bare/neomoon.git

24. Reboot. Phase 2's install put its own "Linux Boot Manager" first; pick it, then name it as in
    step 12 with `disk-main-ESP` and `-L "NixOS (Samsung)"`, and check the order: `sudo efibootmgr`
    shows both names, `BootOrder` starts with the Samsung's (`sudo efibootmgr -o XXXX,YYYY`).

25. On the main system, check: `findmnt -no SOURCE /` names `disk-main-root`, and
    `<checkout>/.selected-profile` says `bolttop` (step 23; `just system` goes by it). The
    machine's name is now `host.name`'s, and its SSH host key is another one than the rescue
    system's. Once this system works and `/data` holds what it should, the landing disk of step 18
    is free.

26. Commit the new `hosts/bolttop-nixos/hardware.nix`. The rescue system keeps its own checkout
    with `bolttop-rescue` selected: boot it now and then, `git pull`, `just system`, `just home`, so
    that it is current on the day it is needed.

# Reinstalling later, keeping home and data

For a disk that already carries the layout (its `disk-rescue-root` or `disk-main-root` partition
exists). disko's `destroy` and `format` are not used: they would wipe `@home`, `@claude` and `@data`
with the rest. `./reinstall-keep-data.sh` works on the subvolumes instead.

Run it from another system, never the one being reinstalled: the rescue system for `main`, the main
system or the installer stick for `rescue`. In `<checkout>` (on the stick: the clone of steps 2
and 3, with `local.nix`). It installs what that checkout says, so `git pull` there first:

    sudo sh hosts/bolttop-nixos/reinstall-keep-data.sh main        # or: rescue
    sudo nixos-install --flake "path:$PWD#bolttop" --no-root-passwd   # or: #bolttop-rescue

The script

- refuses unless the partition labelled `disk-main-root` (`disk-rescue-root`) exists, holds btrfs
  with `@root`, `@home` and `@claude`, shares its disk with the matching ESP, and is mounted
  nowhere. It never makes a missing `@claude`: an empty one mounted over a `~/claude` that still
  lived inside `@home` would hide it;
- prints the pool's subvolumes and what it will move, delete, create and keep, then waits for a
  typed `yes`;
- moves `@root` aside as `@root.old-<date>-<time>` in the pool's top level and makes an empty
  `@root`; `--nix` does the same for `@nix` (a clean store; the old system's boot entries on the ESP
  are removed with it), `--log` for `@log`; `--delete` deletes the old ones instead of moving them;
- keeps `@build` as it is, or with `--build` deletes it and makes an empty one (build output is
  never moved aside);
- makes `@data`, `@games` (or any other but `@claude`) when the pool predates it, and never touches
  `@home`, `@claude`, `@data`, `@games`, `@containers`, `@cache` or `@snapshots` otherwise;
- mounts everything under `/mnt` with disko's mount script, which creates and formats nothing,
  and prints the `nixos-install` line.

The home setup lives in the kept `/home` and needs nothing, except after `--nix`: the empty store
has none of it, so before the reboot run `./install-home.sh` as in step 11, with the kept
`/mnt/home/<user>/claude/.bare/neomoon.git` for the launcher.

The main install keeps the state named below in `@persist`, which the script leaves alone; its old
root holds nothing that is wanted.

Without `--nix` the store and its old generations stay: the install adds a generation, and the old
ones remain in the boot menu. The account is made anew with the same name and number, so `/home`,
`~/claude` and `/data/<user>` fit; set its password as in step 10. What lived in the old `@root` is
gone from the new system and is fetched from the one moved aside: the SSH host keys (`etc/ssh`), Secure
Boot's keys (`var/lib/sbctl`: without them a Secure Boot machine does not boot the new install),
`etc/wireguard`, NetworkManager's connections:

    sudo mount --mkdir -o subvolid=5 /dev/disk/by-partlabel/disk-main-root /mnt-top
    ls /mnt-top                                   # @root.old-…
    sudo cp -a /mnt-top/@root.old-…/var/lib/sbctl /mnt/var/lib/     # before the reboot, for example
    sudo btrfs subvolume delete /mnt-top/@root.old-…                # once nothing of it is missed
    sudo umount /mnt-top

# Snapshots and backups (off)

`./backup.nix`, two switches, both off; their lines wait commented in `./default.nix`. Both use
btrbk (one script on a systemd timer that snapshots and also sends; snapper only snapshots and
needs a D-Bus daemon).

- `host.snapshots.enable`: read-only snapshots in `/.snapshots/btrbk`, by two btrbk instances.
  `btrbk`: `@home` and `@data` hourly, all of two days, then daily for 14 days and weekly for 4
  weeks. `claude`: `@claude` every 15 minutes, all of one day, then hourly for a week, daily for 14
  days and weekly for 4 weeks. For both installs. The pool's top level is then mounted at
  `/mnt/pool`.
- `host.backupToRescue.enable`: only the main install, with the first one on. Each run also sends
  the new snapshots to the rescue disk's pool, found by its label `disk-rescue-root` and mounted
  (its `@data` only, `nofail`) at `/mnt/rescue-data`; they land in `backup-main` there, which the
  rescue system sees as `/data/backup-main`, `@claude` as its own subvolume: home and data kept
  daily for 14 days, weekly for 8 weeks, monthly for 6 months, claude hourly for a week besides.
  Without the rescue disk the run fails and the next one catches up.

On the main install `@persist` goes with `@home` and `@data`.

`@build`, `@games`, `@containers` and `@cache` are in neither: they are never snapshotted and never
sent, and a snapshot holds an empty directory where each is mounted.

After turning one on: `just system`, then `sudo systemctl start btrbk-btrbk btrbk-claude` and
`sudo btrbk -c /etc/btrbk/btrbk.conf list snapshots` (`claude.conf` for the other). The first send
copies all of home, claude and data: the Sabrent has 1 TB.

## Secure Boot (once the main system works)

`host.secureBoot` in `./default.nix` counts for both installs: with Secure Boot on in the firmware
an unsigned rescue system no longer boots. Give both the same keys: after step 27, copy
`/var/lib/sbctl` to the rescue system, switch that one too, and only then go on to step 30.

27. `sudo sbctl create-keys`
28. Set `host.secureBoot = true;` in `hosts/bolttop-nixos/default.nix`, then `just system`.
29. `sudo sbctl verify`
30. Reboot into the firmware and put Secure Boot in setup mode by deleting only the Platform Key
    (PK). Not "clear all Secure Boot keys": that also drops the revocation list (dbx).
31. Boot, then `sudo sbctl enroll-keys -m` (`-m` keeps Microsoft's keys).
32. Enable Secure Boot in the firmware. `bootctl status` should show `Secure Boot: enabled`.

## TPM unlock (only with encryption, after Secure Boot)

33. `sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-main-root`
    The passphrase keeps working. Autologin then means a powered-on machine needs no secret at all.
