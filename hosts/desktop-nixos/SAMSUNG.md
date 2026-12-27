# Installing the main system on the Samsung

The short list; reasons are in [INSTALL.md](INSTALL.md), placeholders as there. Run in `<checkout>`:
steps 1 to 6 on the rescue system, with this change pulled, the rest on the main system.

1. **New subvolumes on the Sabrent, before `just system` mounts them** (only a fresh install makes
   them). Close games and programs, `systemctl --user stop neomoon-host`, `podman ps` shows none.
   `podman info -f '{{.Store.GraphDriverName}}'` says `overlay`; with `btrfs`, `podman system reset`.

       sudo mount --mkdir -o subvolid=5 /dev/disk/by-partlabel/disk-rescue-root /mnt-top
       h=/mnt-top/@home/<user>
       for p in games:Games containers:.local/share/containers cache:.cache; do
         sudo btrfs subvolume create /mnt-top/@${p%:*}
         sudo mv $h/${p#*:} $h/${p#*:}.old
         sudo -u <user> mkdir $h/${p#*:}
         sudo cp -a --reflink=always $h/${p#*:}.old/. /mnt-top/@${p%:*}/
       done
       just system && sudo reboot

   Check `findmnt` on the three paths, a game and Neomoon. Only then delete the three `*.old` (before
   step 6). The old Go and npm caches may go too: `sudo rm -rf ~/go/pkg/mod ~/.npm`.
   **Steam**: in Settings, Storage, add `~/Games/Steam`, make it the default, and move the installed
   games there. The client and its settings stay in `~/.local/share/Steam`.

2. **The disk** ([steps 19 and 20](INSTALL.md#phase-2-the-main-install-on-the-samsung)): `host.disk`
   in `local.nix` is `/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_…4TB_…` with the serial, not a
   `-partN`, `_1` or `nvme-eui.` alias. No `disk-main-*` label exists yet.

3. **Test the new disk** (`d` is that by-id name); any failure or media error means send it back:

       sudo smartctl -a $d          # PASSED, "Media and Data Integrity Errors: 0"
       sudo smartctl -t long $d     # when done: sudo smartctl -l selftest $d, "without error"
       sudo dd if=$d of=/dev/null bs=8M iflag=direct status=progress      # reads all 4 TB
       sudo smartctl -a $d          # still 0 errors; sudo dmesg shows no I/O error

4. **Note what the keys are now**, to compare after the move (a missing path only warns):

       cd ~ && find .ssh .gnupg/private-keys-v1.d .password-store .config/nix/cachix-auth-token \
         .local/state/neomoon/apk -type f -print0 | xargs -0 sha256sum > ~/keys.sha256

5. **Install**: [steps 21 and 22](INSTALL.md#phase-2-the-main-install-on-the-samsung). Read what
   would be wiped before saying yes. Do not skip step 22's `/persist` lines: without the password
   file there is no `sudo` after the reboot.

6. **Move and boot**: [steps 23 to 26](INSTALL.md#phase-2-the-main-install-on-the-samsung), with
   `/data`. Games and containers come along if you snapshot them too, as `/.snapshots/games-move` and
   `containers-move`, and add `games containers` (and `data`) to step 23's loop. Else they are fetched
   and built again. The cache is not moved. Wi-Fi and Bluetooth pairings, if wanted, before rebooting:
   `sudo cp -a` the contents of `/etc/NetworkManager/system-connections` and `/var/lib/bluetooth` to
   the same paths below `/mnt/persist`. Flatpak apps are installed again.

7. **Keyring credential**: [step 15](INSTALL.md#first-boot) again. The moved one was sealed on the
   other system. Type the same password, so that the moved keyring still opens.

8. **Keys** came with `/home` and `~/claude`: `cd ~ && sha256sum -c keys.sha256` says OK on every
   line, then `rm keys.sha256`. The app signing key is
   `~/.local/state/neomoon/apk/net.dsktd.neomoon.keystore` (lost: reinstall the phone app and pair
   again). Make what [step 16](INSTALL.md#first-boot) lists and is missing. SSH host keys are new, in
   `/persist/etc/ssh`; Secure Boot keys, once made, persist.

9. **Turn the copies on.** The Sabrent keeps its old home, claude and data and takes a second set:

       sudo du -shx /home /home/<user>/claude /data /persist
       sudo mount --mkdir -o ro,subvol=@data /dev/disk/by-partlabel/disk-rescue-root /mnt/rescue-data
       df -h /mnt/rescue-data && sudo umount /mnt/rescue-data      # free on the Sabrent

   In `default.nix` uncomment `host.snapshots.enable` and `host.backupToRescue.enable`, commit,
   `just system` ([what they do](INSTALL.md#snapshots-and-backups-off)). Then:

       sudo systemctl start btrbk-btrbk btrbk-claude        # the first send is long
       systemctl list-timers 'btrbk*'                       # both scheduled

10. **Verify each copy.** Neither service failed (`journalctl -u btrbk-btrbk -u btrbk-claude`), and
    `sudo btrbk -c /etc/btrbk/<btrbk|claude>.conf list latest` shows a target for each of `@home`,
    `@data`, `@persist`, `@claude`. Compare each newest copy's checksums with its snapshot; no line
    may print:

        for s in @home @claude @data @persist; do
          new=$(ls -d /mnt/rescue-data/backup-main/$s.* | tail -1)
          sudo rsync -aHAXc --delete --dry-run --itemize-changes /.snapshots/btrbk/${new##*/}/ $new/
        done

    `sudo btrfs subvolume list /` shows nothing below those four (a snapshot would skip it).

11. **Once, boot the rescue system** and open files under `/data/backup-main`; update it (step 26).

Nothing is safe before 10 and 11 pass; only then is step 18's landing disk free. Both disks are in one
machine: keep the signing and GPG keys elsewhere too. **In no copy:** `~/Games`, `~/.cache` and
`~/.local/share/containers` (with Podman volumes: `podman volume ls`). **Still copied:** `~/Downloads`,
`~/.cargo` (not moved: `CARGO_HOME` also holds credentials and programs) and Steam's client.

## The empty root (main install only)

**Wiped at every boot:** everything on `/` itself: what was written by hand in `/etc`, `/var` (but
`/var/log`), `/root`, `/srv`, `/tmp`. `passwd` does not last (step 22 says how to change it).

**Kept:** the other subvolumes (`/home`, `~/claude`, `/data`, `/nix`, `/var/log`, ...) and, in
`/persist`, the list in `./impermanence.nix`: machine id, SSH host keys, password hash, NetworkManager
connections, and `/var/lib` of nixos, systemd, NetworkManager, bluetooth, tpm2-tss, fwupd, flatpak,
containers, power-profiles-daemon, upower and sbctl.

**Find what is missing.** The new root is empty, so before a reboot this lists all that will go:

    sudo find / -xdev -type f | less

After one, the last three roots are still there, the newest `@root-old-1`:

    sudo mount --mkdir -o ro,subvolid=5 /dev/disk/by-partlabel/disk-main-root /mnt-top
    sudo ls /mnt-top/@root-old-1/var/lib

Add the path to `./impermanence.nix`, `just system`, and copy what was there to `/persist/<path>`
before the next reboot; a fourth reboot deletes it. **Expect this in the first weeks**: something
will lose its settings, and each time it is a missing line.
