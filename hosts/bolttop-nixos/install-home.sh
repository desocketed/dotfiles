#!/bin/sh
# Puts this user's setup (home-manager) into a system that nixos-install has just made, and activates
# it once, so the first boot is the configured desktop. After that `just home` is the only way the
# setup changes: the system does not contain it. Run as root:
#
#   sh install-home.sh bolttop-rescue|bolttop NEOMOON [ROOT]
#
#   NEOMOON   Neomoon's `main`, as a bundle or a repository, with the commit that flake.lock names, which
#             may not be published yet. It becomes ~/claude/.bare/neomoon.git
#   ROOT      where the new system is mounted, /mnt unless said
#
# Before the long build it looks at the new system's /etc/shadow and stops unless the user has a
# password there (host.initialHashedPassword, or `passwd`): after the reboot nobody can set one.
# Run from a system where the user has one (the rescue system), the account takes that password.
#
# What it prints, and the installer's journal, stay on the new disk in /var/log/install, root's.
#
# Run it from the checkout that holds the private files (both local.nix). It also puts the checkout
# where hosts/local.nix says it lives (unless it is there), the launcher's repository into
# ~/claude/.bare (unless it is there) and the profile's name into .selected-profile. An existing file
# in the way is kept as <name>.before-install.
#
# STARTER_KIT=<dir> in the environment adds a starter kit for the Manager: its claude/ goes into
# ~/claude, its memory/*.md into the Manager's memory (on the host its Claude state is
# ~/.local/share/claude/claude, mounted as ~/.claude in its container). A file that is there
# already stays as it is.
set -eu

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { echo "install-home: $*" >&2; exit 1; }

[ $# -ge 2 ] && [ $# -le 3 ] || usage
profile=$1
case $profile in bolttop | bolttop-rescue) ;; *) usage ;; esac
source=$(realpath -e "$2") || die "no such bundle or repository: $2"
root=$(realpath -e "${3:-/mnt}")
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)

[ "$(id -u)" = 0 ] || die "run it as root"
[ "$root" != / ] || die "this is for a system that is not running: give its mount point"
[ -e "$root/etc/NIXOS" ] || die "$root holds no installed system: nixos-install first"
[ -e "$repo/hosts/local.nix" ] || die "write $repo/hosts/local.nix first"
kit=${STARTER_KIT:-}
if [ -n "$kit" ]; then
  kit=$(realpath -e "$kit") || die "no such starter kit: $STARTER_KIT"
  [ -d "$kit/claude" ] || [ -d "$kit/memory" ] || die "$kit holds neither claude/ nor memory/"
fi

# Everything large goes to the new disk, not to the installer's RAM: the store, nix's caches, builds
mkdir -p "$root/var/tmp"
work=$(mktemp -d "$root/var/tmp/install-home.XXXXXX")
stage=

# The log, on the new disk at once: the installer's memory is gone with the reboot. A file that
# tail follows, not a pipe: a process left behind would hold a pipe open, and the end with it
logs=$root/var/log/install
mkdir -p "$logs"
chmod 700 "$logs"
echo "install-home: $(date '+%F %T'), $profile" >>"$logs/install-home.log"
from=$(($(wc -c <"$logs/install-home.log") + 1))
tail -c +"$from" -f --pid=$$ "$logs/install-home.log" &
exec >>"$logs/install-home.log" 2>&1
trap 'journalctl -b --no-pager >"$logs/installer-journal.log" 2>&1 || true
  rm -rf "$work" ${stage:+"$stage"}' EXIT
mkdir "$work/cache" "$work/tmp"
export XDG_CACHE_HOME="$work/cache" TMPDIR="$work/tmp"
nx() { nix --extra-experimental-features 'nix-command flakes' --store "$root" "$@"; }

# The repository may be the user's while this runs as root
git -c safe.directory='*' clone --quiet --bare --branch main "$source" "$work/neomoon.git"

cp -a "$repo/." "$work/dotfiles"
rm -rf "$work/dotfiles/.git"
# The launcher that flake.lock names goes into the new store, where Nix finds it by its hash
rev=$(nx eval --raw --impure --expr \
  "(builtins.fromJSON (builtins.readFile $work/dotfiles/flake.lock)).nodes.neomoon.locked.rev")
git -C "$work/neomoon.git" cat-file -e "$rev" || die "$source has not the commit $rev that flake.lock names"
nx flake prefetch "git+file://$work/neomoon.git?ref=main&rev=$rev" 2>"$work/log" || { cat "$work/log" >&2; exit 1; }

config=path:$work/dotfiles#homeConfigurations.$profile
value() { nx eval --raw "$config.config.$1" --apply "${2:-toString}"; }
user=$(value home.username)
home=$(value home.homeDirectory)
dir=$(value modules.dotfiles.dir)
case $dir in "$home"/*) ;; *) die "modules.dotfiles.dir is not below the user's home" ;; esac

# sudo asks for it, and there is no other way to root: empty, locked or missing will not do
hash_in() { awk -F: -v user="$user" '$1 == user { print $2 }' "$1" 2>/dev/null || true; }
case $(hash_in "$root/etc/shadow") in
  '$'?*'$'?*) ;;
  *)
    # Installed from a system where this user has a password (the rescue system): the account keeps
    # it. The hash goes from file to file and is never printed.
    running=$(hash_in /etc/shadow)
    case $running in
      '$'?*'$'?*) ;;
      *)
        die "$user has no password in $root/etc/shadow. Set one, then run this again:
    nixos-enter --root $root -c 'passwd $user'
(host.initialHashedPassword applies only when nixos-install makes the account; host.user must be $user)"
        ;;
    esac
    grep -q "^$user:" "$root/etc/shadow" || die "$root/etc/shadow has no account $user (host.user)"
    cp -p "$root/etc/shadow" "$root/etc/shadow.install-home"
    HASH=$running awk -F: -v OFS=: -v user="$user" '$1 == user { $2 = ENVIRON["HASH"] } { print }' \
      "$root/etc/shadow" >"$root/etc/shadow.install-home"
    mv "$root/etc/shadow.install-home" "$root/etc/shadow"
    echo "install-home: $user keeps the password of the running system"
    ;;
esac

# The system's own settings do not know the Cachix yet (hosts/common.nix writes it into the user's)
substituters='auto?trusted=1'
key=
cache=$(value modules.dotfiles.cachix.name)
if [ -n "$cache" ]; then
  substituters="$substituters https://$cache.cachix.org"
  key=$(value modules.dotfiles.cachix.publicKey)
  [ -z "$key" ] || key="$cache.cachix.org-1:$key"
fi

echo "install-home: building $profile's setup into $root"
generation=$(nx build --no-link --print-out-paths \
  --extra-substituters "$substituters" --extra-trusted-public-keys "$key" \
  "$config.activationPackage")

if [ ! -e "$root$dir" ]; then
  mkdir -p "$(dirname "$root$dir")"
  cp -a "$repo" "$root$dir"
fi
echo "$profile" >"$root$dir/.selected-profile"

bare=$root$home/claude/.bare/neomoon.git
if [ ! -e "$bare" ]; then
  mkdir -p "$(dirname "$bare")"
  cp -a "$work/neomoon.git" "$bare"
  git -C "$bare" remote set-url origin https://github.com/dsktd/neomoon
  git -C "$bare" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
fi

# The kit goes through the new disk, so that the user can copy it from inside the new system.
# Apart from $work, which holds the private files and stays root's
if [ -n "$kit" ]; then
  stage=$(mktemp -d "$root/var/tmp/install-kit.XXXXXX")
  cp -R "$kit/." "$stage"
fi

export INSTALL_USER="$user" INSTALL_HOME="$home" INSTALL_DIR="$dir" INSTALL_GENERATION="$generation"
export INSTALL_KIT="${stage#"$root"}"
# Inside the new system, where nothing runs: a Nix daemon of its own for the activation, which
# installs the packages into the user's profile. Without a session home-manager links the units but
# starts none, so what it would have started is left to a unit of the first login
nixos-enter --root "$root" --command "$(
  cat <<'EOF'
set -eu
export PATH=/run/current-system/sw/bin
user=$INSTALL_USER home=$INSTALL_HOME generation=$INSTALL_GENERATION

# The new system's name, in here only: git looks its machine's name up at every clone, and the
# installer's is not in this /etc/hosts. Ten seconds each where a nameserver does not answer
hostname "$(cat /etc/hostname)"

# What was made as root above, and the directories that lead to it
chown -R "$user:users" "$INSTALL_DIR" "$home/claude/.bare/neomoon.git"
for p in "$INSTALL_DIR" "$home/claude/.bare/neomoon.git"; do
  while [ "$p" != "$home" ]; do p=$(dirname "$p"); chown "$user:users" "$p"; done
done

nix-daemon --option sandbox false >/var/log/install/nix-daemon.log 2>&1 &
daemon=$!
trap 'kill "$daemon" 2>/dev/null || true' EXIT
tries=0
until NIX_REMOTE=daemon nix-store --query --hash "$generation" >/dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -lt 100 ] || { echo "the Nix daemon did not start: /var/log/install/nix-daemon.log" >&2; exit 1; }
  sleep 0.2
done

# The parents of the mount points below the home, made as root by the mounting
for p in Games .cache .local .local/share .local/share/containers; do
  [ ! -d "$home/$p" ] || chown "$user:users" "$home/$p"
done

as_user() {
  runuser -u "$user" -- env -i HOME="$home" USER="$user" LOGNAME="$user" TERM=dumb \
    PATH=/run/current-system/sw/bin NIX_REMOTE=daemon SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    HOME_MANAGER_BACKUP_EXT=before-install "$@"
}

# add FROM TO: the files of FROM into TO, as the user; what is there stays, and is named
add() {
  [ -d "$1" ] || return 0
  as_user mkdir -p "$2"
  (cd "$1" && find . ! -type d) | while IFS= read -r file; do
    if [ -e "$2/$file" ] || [ -L "$2/$file" ]; then echo "install-home: kept the existing $2/${file#./}"; fi
  done
  as_user cp -R --update=none "$1/." "$2"
}
if [ -n "$INSTALL_KIT" ]; then
  chown -R "$user:users" "$INSTALL_KIT"
  # The name Claude gives a project: its directory, anything but letters and digits as `-`
  project=$(printf '%s' "$home/claude" | sed 's/[^A-Za-z0-9]/-/g')
  add "$INSTALL_KIT/claude" "$home/claude"
  add "$INSTALL_KIT/memory" "$home/.local/share/claude/claude/projects/$project/memory"
fi

# A home brought over from another disk may name profiles whose store paths are not on this one
if [ -d "$home/.local/state/nix/profiles" ]; then
  find "$home/.local/state/nix/profiles" -xtype l -delete
fi

as_user "$generation/activate"

# The unit does nothing once `just home` has made another generation, and removes itself
units=$home/.config/systemd/user
as_user mkdir -p "$units/default.target.wants"
as_user tee "$units/home-first-login.service" >/dev/null <<UNIT
[Unit]
Description=Finish the install's home-manager activation, once

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'if [ "\$\$(readlink -f %h/.local/state/home-manager/gcroots/current-home)" = $generation ]; then $generation/activate; fi'
ExecStartPost=/run/current-system/sw/bin/rm -f %h/.config/systemd/user/default.target.wants/home-first-login.service %h/.config/systemd/user/home-first-login.service
UNIT
as_user ln -sfn ../home-first-login.service "$units/default.target.wants/home-first-login.service"
EOF
)"

echo "install-home: done. $user's setup is active at the next boot; its checkout is $dir"
