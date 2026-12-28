#!/bin/sh
# Reinstalls one of the desktop's two systems on a disk that already carries its pool, keeping
# @home, @claude, @data and @games (and @snapshots, @build, @containers, @cache,
# the main install's @persist): only @root is renewed, with --nix, --log and
# --build those as well. The FIRST install on a disk is disko's destroy,format (INSTALL.md), never
# this.
#
#   sudo sh hosts/bolttop-nixos/reinstall-keep-data.sh rescue|main [--nix] [--log] [--build] [--delete]
#
#   --nix      a clean store too: @nix is renewed, and the boot entries of the old one are removed
#   --log      @log is renewed
#   --build    @build (the build output, ~/claude/.build) is made anew, empty: the old one is
#              deleted, never moved aside
#   --delete   the old subvolumes are deleted; without it they are moved aside under a dated name
#              (@root.old-<date>), where /etc and /var/lib of the old system can still be read
#
# Run from another system (the installer stick, or the machine's other install), never from the
# one being reinstalled. Afterwards the pool is mounted under /mnt, ready for nixos-install.
set -eu

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

install=${1:-}; [ $# -gt 0 ] && shift
case $install in
  rescue) output=bolttop-rescue ;;
  main) output=bolttop ;;
  *) usage ;;
esac
renew="@root"; delete=0; nix=0; build=0
for a in "$@"; do
  case $a in
    --nix) renew="$renew @nix"; nix=1 ;;
    --log) renew="$renew @log" ;;
    --build) build=1 ;;
    --delete) delete=1 ;;
    *) usage ;;
  esac
done

# Only the main install has @persist (../nixos-impermanence.nix)
persist=; [ "$install" = main ] && persist=@persist

die() { echo "reinstall-keep-data: $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "run as root"
repo=$(cd "$(dirname "$0")/../.." && pwd)
[ -f "$repo/flake.nix" ] || die "$repo is not the checkout"

# The pool, by the label disko gave its partition: no other partition is ever touched
label=disk-$install-root
esp=disk-$install-ESP
link=/dev/disk/by-partlabel/$label
[ -b "$link" ] || die "no partition labelled $label: a disk without the layout takes the first install (INSTALL.md)"
dev=$(readlink -f "$link")
[ "$(lsblk -dno PARTLABEL "$dev")" = "$label" ] || die "$dev is not labelled $label"
[ -b "/dev/disk/by-partlabel/$esp" ] || die "no partition labelled $esp"
[ "$(lsblk -dno PKNAME "$dev")" = "$(lsblk -dno PKNAME "$(readlink -f "/dev/disk/by-partlabel/$esp")")" ] \
  || die "$label and $esp are on different disks"
[ "$(blkid -o value -s TYPE "$dev")" = btrfs ] || die "$dev holds no btrfs (an encrypted pool is not handled here)"
if findmnt -rno SOURCE,TARGET | sed 's/\[[^]]*\]//' | grep -q "^$dev "; then
  findmnt -rno SOURCE,TARGET | sed 's/\[[^]]*\]//' | grep "^$dev " >&2
  die "$dev is mounted: run this from another system, and unmount /mnt first"
fi

top=$(mktemp -d)
cleanup() { mountpoint -q "$top" && umount "$top"; rmdir "$top" 2>/dev/null || :; }
trap cleanup EXIT
mount -o subvolid=5 "$dev" "$top"

[ -d "$top/@root" ] && [ -d "$top/@home" ] || die "no @root and @home in the pool: not this layout"
# Never made here: an empty @claude mounted over a ~/claude that still lives inside @home would
# hide it
[ -d "$top/@claude" ] || die "no @claude in the pool: it predates the subvolume. Make it by hand (btrfs subvolume create) and move ~/claude out of @home into it first"
stamp=$(date +%Y%m%d-%H%M%S)
for s in $renew; do
  [ -d "$top/$s" ] || continue
  [ ! -e "$top/$s.old-$stamp" ] || die "$s.old-$stamp exists already"
  # A subvolume inside one to be deleted would stop the deletion halfway
  if [ $delete = 1 ] && btrfs subvolume list -o "$top/$s" | grep -q .; then
    btrfs subvolume list -o "$top/$s" >&2
    die "$s has subvolumes inside it: delete them by hand, or run without --delete"
  fi
done

if [ $build = 1 ] && [ -d "$top/@build" ] && btrfs subvolume list -o "$top/@build" | grep -q .; then
  btrfs subvolume list -o "$top/@build" >&2
  die "@build has subvolumes inside it: delete them by hand, or run without --build"
fi

echo "Pool: $dev ($label) on $(lsblk -dno MODEL,SIZE "/dev/$(lsblk -dno PKNAME "$dev")")"
echo "Subvolumes now:"
btrfs subvolume list -t "$top" | sed 's/^/  /'
echo
for s in $renew; do
  if [ ! -d "$top/$s" ]; then echo "CREATED:    $s"
  elif [ $delete = 1 ]; then echo "DELETED:    $s (and a fresh, empty one made)"
  else echo "MOVED ASIDE: $s -> $s.old-$stamp (and a fresh, empty one made)"
  fi
done
[ $nix = 1 ] && echo "DELETED:    the old boot entries on $esp (loader/entries/nixos-*, EFI/nixos)"
if [ $build = 1 ] && [ -d "$top/@build" ]; then
  echo "DELETED:    @build, the build output (and a fresh, empty one made)"
fi
for s in @home @claude @data @games @containers @cache @nix @log @snapshots @build $persist; do
  case " $renew " in *" $s "*) continue ;; esac
  if [ $s = @build ] && [ $build = 1 ] && [ -d "$top/$s" ]; then continue; fi
  if [ -d "$top/$s" ]; then echo "KEPT:       $s"; else echo "CREATED:    $s (missing)"; fi
done
echo
printf 'Type yes to go on: '
read -r answer
[ "$answer" = yes ] || die "nothing changed"

for s in $renew; do
  if [ -d "$top/$s" ]; then
    if [ $delete = 1 ]; then btrfs subvolume delete "$top/$s"; else mv "$top/$s" "$top/$s.old-$stamp"; fi
  fi
done
if [ $build = 1 ] && [ -d "$top/@build" ]; then btrfs subvolume delete "$top/@build"; fi
for s in @root @home @data @games @containers @cache @nix @log @snapshots @build $persist; do
  [ -d "$top/$s" ] || btrfs subvolume create "$top/$s"
done
umount "$top"

# Mounting is disko's, from the same declaration the installed system mounts by; it
# creates and formats nothing
nix --experimental-features "nix-command flakes" run \
  "path:$repo#nixosConfigurations.$output.config.system.build.mount"
[ "$(findmnt -no SOURCE /mnt | sed 's/\[.*//')" = "$dev" ] || die "/mnt is not $dev: do not install"
mountpoint -q /mnt/boot || die "/mnt/boot is not mounted: do not install"

if [ $nix = 1 ]; then
  rm -f /mnt/boot/loader/entries/nixos-*.conf
  rm -rf /mnt/boot/EFI/nixos
fi

echo
findmnt -R /mnt
echo
echo "Mounted. Now:"
echo "  nixos-install --flake path:$repo#$output --no-root-passwd"
[ $nix = 0 ] || echo "and, the store being empty, the home setup: hosts/bolttop-nixos/install-home.sh (INSTALL.md)"
[ $delete = 1 ] || echo "The old system is in the pool's top level as *.old-$stamp (INSTALL.md says how to read and delete it)."
