# Everything for this repository. The profile (rivettop, bolttop, bolttop-rescue, work) is kept in
# .selected-profile: set it once per machine with `just profile <name>`.

dir := justfile_directory()
flake := "path:" + dir
profile := `cat .selected-profile 2>/dev/null || true`
nix := "nix --extra-experimental-features 'nix-command flakes'"
# With git beside it: Nix calls it for the inputs that are git repositories, and not every machine has it
with_git := nix + " shell --inputs-from " + flake + " nixpkgs#gitMinimal nixpkgs#nh -c"
nh := with_git + " nh"

_list:
    @just --justfile '{{justfile()}}' --list --unsorted

# Switch this user's setup (home-manager), no root. `just take` names the Neomoon, else it is the local one
home neomoon='': _selected _committed
    #!/bin/sh
    set -eu
    neomoon='{{neomoon}}'
    case '{{profile}}' in
        bolttop | bolttop-rescue | rivettop)
            [ -n "$neomoon" ] || neomoon=$('{{just_executable()}}' --justfile '{{justfile()}}' _neomoon) ;;
    esac
    # On the machine Neomoon is developed on: what is new, and what is not tested yet
    checkout=$HOME/claude/_tools/neomoon batch=
    if [ -n "$neomoon" ] && [ "${neomoon#*ref=tested&}" != "$neomoon" ]; then batch=$checkout/dev/batch; fi
    if [ -n "$batch" ]; then
        echo "Neomoon: $("$batch" status)"
        if git -C "$checkout" rev-parse -q --verify refs/heads/installed > /dev/null; then
            "$batch" changes installed "${neomoon##*rev=}" | sed 's/^/  new: /'
        fi
    fi
    # Where Neomoon 2.0 runs, its sessions get the same commit, before the switch: a role that restarts needs it
    if [ -n "$neomoon" ] && [ -d "$HOME/.local/state/neomoon-v2/generations/roots" ]; then
        repo=${neomoon#git+file://}
        neomoon-v2-add "${repo%%\?*}" "${neomoon##*rev=}"
    fi
    copy=$(mktemp -d); trap 'rm -rf "$copy"' EXIT
    '{{just_executable()}}' --justfile '{{justfile()}}' _home-flake "$copy/flake" "$neomoon"
    {{nh}} home switch "path:$copy/flake" -c {{profile}}
    [ -z "$batch" ] || git -C "$checkout" update-ref refs/heads/installed "${neomoon##*rev=}"

# What `just home` builds: a copy of this checkout at TO, with the Neomoon named and, on bolttop, the local Neomacs
_home-flake to neomoon:
    #!/bin/sh
    set -eu
    neomacs=
    case '{{profile}}' in
        bolttop | bolttop-rescue) neomacs=$('{{just_executable()}}' --justfile '{{justfile()}}' _neomacs) ;;
    esac
    cp -r --reflink=auto '{{dir}}/.' '{{to}}'; rm -rf '{{to}}/.git'
    '{{just_executable()}}' --justfile '{{justfile()}}' _lock '{{to}}' '{{neomoon}}' "$neomacs"

# Put a Neomoon and a Neomacs, where they are named, into the lock file of the copy COPY: overridden on
# this checkout's, Nix warns at every step that it does not save that
_lock copy neomoon neomacs:
    #!/bin/sh
    set -eu
    neomoon='{{neomoon}}' neomacs='{{neomacs}}'
    set -- ${neomoon:+--override-input neomoon "$neomoon"} ${neomacs:+--override-input neomacs "$neomacs"}
    [ $# -gt 0 ] || exit 0
    log=$(mktemp); trap 'rm "$log"' EXIT
    {{with_git}} {{nix}} flake lock 'path:{{copy}}' "$@" 2> "$log" || { cat "$log" >&2; exit 1; }

# Switch the NixOS system: shows what changes and asks first; without a change it says so
system: _selected _committed
    #!/bin/sh
    # nh prints its summary and asks even when the built system is the one that runs
    set -eu
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    '{{just_executable()}}' --justfile '{{justfile()}}' _system-flake "$dir/flake"
    {{nh}} os build "path:$dir/flake" -H {{profile}} --diff never -o "$dir/system"
    new=$(readlink -f "$dir/system")
    # A profile made for another disk (bolttop on the rescue disk, or the other way round) would
    # boot into a root it cannot mount: its root device must be the one mounted at / now
    want=$(awk '$2 == "/" { print $1 }' "$new/etc/fstab")
    case $want in
        /dev/*)
            have=$(findmnt -no SOURCE / | sed 's/\[.*//')
            if [ "$(readlink -f "$want")" != "$(readlink -f "$have")" ]; then
                echo "{{profile}} expects its root on $want, but / is on $have: this profile is for another disk." >&2
                echo "Pick this machine's profile with \`just profile <name>\`; nothing was switched." >&2
                exit 1
            fi
            ;;
    esac
    if [ "$new" = "$(readlink -f /run/current-system)" ] && [ "$new" = "$(readlink -f /nix/var/nix/profiles/system)" ]; then
        echo "nothing to switch: this system is already running and is the one that boots"
        exit 0
    fi
    # A root on another subvolume than the running one (hosts/nixos-impermanence.nix turned on or off)
    # cannot be switched to while running: only the next boot has it
    verb=switch
    subvol=$(awk '$2 == "/" { print $4 }' "$new/etc/fstab" | tr , '\n' | sed -n 's|^subvol=/*||p')
    if [ -n "$subvol" ] && [ "$subvol" != "$(findmnt -no FSROOT / | sed 's|^/||')" ]; then
        verb=boot
        echo "the root moves to the subvolume $subvol: this system starts with the next reboot"
    fi
    {{nh}} os "$verb" "path:$dir/flake" -H {{profile}} --ask

# What `just system` builds: a copy of this checkout at TO. A path: flake has no commit, so the copy carries
# it (hosts/nixos-generations.nix). Without .git (the checkout of a first login) the system says "unknown"
_system-flake to:
    #!/bin/sh
    set -eu
    cp -r --reflink=auto '{{dir}}/.' '{{to}}'
    rm -rf '{{to}}/.git' '{{to}}/.revision'
    if [ -e '{{dir}}/.git' ]; then
        {{with_git}} git -C '{{dir}}' rev-parse HEAD > '{{to}}/.revision'
    fi

# On bolttop, after `just home` and `just system`: build rivettop's setup too and mark this state as ready for it
ready: _selected _committed
    nu '{{dir}}/hosts/ready.nu' ready '{{profile}}'

# On rivettop: fetch what bolttop has ready, show what is new, ask, then switch home and system to it
take: _selected _committed
    nu '{{dir}}/hosts/ready.nu' take '{{profile}}'

# What exactly the last system switch changed: packages, then every file under /etc line by line
changes:
    #!/bin/sh
    new=$(readlink -f /run/current-system)
    # the newest generation that is another system: a switch without changes makes none
    for link in $(ls -dv /nix/var/nix/profiles/system-*-link | tac); do
        old=$(readlink -f "$link"); [ "$old" = "$new" ] || break
    done
    [ "$old" != "$new" ] || { echo "there is no earlier system to compare"; exit 0; }
    echo "from $link"
    {{nix}} store diff-closures "$old" "$new"
    diff -NrU0 "$old/etc/" "$new/etc/" 2>/dev/null | sed "s|$old/||g; s|$new/||g"

# How each NixOS generation has done: hours running, unclean ends, failed units, kernel errors
generations:
    {{nix}} run '{{flake}}#generations-report'

# Build one of our own packages, e.g. `just build novamix`
build package:
    {{nix}} build --print-build-logs --out-link /tmp/dotfiles-{{package}} '{{flake}}#{{package}}'
    @echo /tmp/dotfiles-{{package}}

# Update the inputs, all of them or the ones named, and commit the lock file, here only: `just sync` pushes it
update *inputs:
    #!/bin/sh
    set -eu
    {{with_git}} {{nix}} flake update --refresh --flake '{{flake}}' {{inputs}}
    [ -e '{{dir}}/.git' ] || exit 0
    [ -n "$({{with_git}} git -C '{{dir}}' status --short -- flake.lock)" ] || { echo "nothing new"; exit 0; }
    {{with_git}} git -C '{{dir}}' commit -m "flake: the inputs as of $(date +%F)" -- flake.lock

# Take in what others pushed, put the local commits on top and push them. Never forced; a conflict undoes it all
sync:
    #!/bin/sh
    set -eu
    cd '{{dir}}'
    branch=$(git symbolic-ref -q --short HEAD) || { echo "no branch is checked out (a rebase under way?): see git status" >&2; exit 1; }
    remote=$(git config "branch.$branch.remote")
    ref=$(git config "branch.$branch.merge")
    # Looked at before the remote branch here moves: a rewritten one would bring its old commits back
    git fetch -q --refmap= "$remote" "$ref"
    if ! git merge-base --is-ancestor '@{upstream}' FETCH_HEAD; then
        echo "$remote's $branch was rewritten (a forced push): nothing changed here, sort it out by hand" >&2
        exit 1
    fi
    git fetch -q "$remote"
    if ! git rebase -q --autostash '@{upstream}'; then
        files=$(git diff --name-only --diff-filter=U)
        git rebase --abort 2>/dev/null || true
        printf 'the local commits do not fit on top of %s: undone, nothing pushed\n%s\n' "$remote" "$files" >&2
        exit 1
    fi
    if [ "$(git rev-parse HEAD)" = "$(git rev-parse '@{upstream}')" ]; then
        echo "up to date, nothing to push"
        exit 0
    fi
    git log --oneline '@{upstream}..'
    git push "$remote" "HEAD:$ref"

# Evaluate every machine's setup without building, with the local Neomoon and the published one; a
# warning fails it
check:
    #!/bin/sh
    set -eu
    neomoon=$('{{just_executable()}}' --justfile '{{justfile()}}' _neomoon)
    check() {
        echo "checking $1${2:+ with the local Neomoon}"
        {{nix}} eval --raw --option abort-on-warn true --no-write-lock-file \
            ${2:+--override-input neomoon "$2"} \
            "{{flake}}#homeConfigurations.$1.activationPackage.drvPath" > /dev/null
    }
    # As the machines with a local Neomoon build them (bolttop-rescue is bolttop's profile)
    if [ -n "$neomoon" ]; then
        check rivettop "$neomoon"
        check bolttop "$neomoon"
    fi
    # The published pin: work, and what a fresh machine without a local clone builds
    for name in rivettop bolttop bolttop-rescue work; do
        check "$name" ""
    done

# Remove generations older than a week (the last three stay), then what nothing uses
clean:
    {{nh}} clean all --ask --keep 3 --keep-since 7d --no-gcroots --optimise

# Remember which machine this is
profile name:
    echo {{name}} > '{{dir}}/.selected-profile'

_selected:
    @[ -n '{{profile}}' ] || { echo "which machine is this? just profile rivettop (or bolttop, bolttop-rescue, work)" >&2; exit 1; }

# A switch is always to a commit. Without .git (the checkout of a first login) there is nothing to ask
_committed:
    #!/bin/sh
    set -eu
    [ -e '{{dir}}/.git' ] || exit 0
    changes=$({{with_git}} git -C '{{dir}}' status --short)
    [ -z "$changes" ] || { printf 'not committed yet, nothing was switched:\n%s\n' "$changes" >&2; exit 1; }

# The machines Neomoon is developed on run the local repository, not the published pin: what passed in the test
# machine (Neomoon's dev/batch), or main where nothing is tested
_neomoon:
    #!/bin/sh
    set -eu
    branch=main
    ! {{with_git}} git -C "$HOME/claude/.bare/neomoon.git" rev-parse -q --verify refs/heads/tested > /dev/null 2>&1 || branch=tested
    '{{just_executable()}}' --justfile '{{justfile()}}' _local claude/.bare/neomoon.git "$branch"

# The desktop runs our Neomacs from its checkout, where the branch neomoon is the last tested build;
# the pin on GitHub, which the other machines build, follows when that is pushed
_neomacs: (_local "claude/neomacs/neomacs" "neomoon")

# The flake reference of a branch of a local repository, or nothing (and a line saying so) where there
# is none. Never nothing without saying so: the published one may not build these profiles
_local repo branch:
    #!/bin/sh
    set -eu
    repo=$HOME/{{repo}}
    if [ ! -e "$repo" ]; then
        echo "no local repository at $repo: using the published pin of flake.lock" >&2
        exit 0
    fi
    rev=$({{with_git}} git -C "$repo" rev-parse --verify {{branch}}) || { echo "cannot read {{branch}} of $repo" >&2; exit 1; }
    echo "git+file://$repo?ref={{branch}}&rev=$rev"
