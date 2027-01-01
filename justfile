# Everything for this repository. The profile (rivettop, bolttop, bolttop-rescue, work) is kept in
# .selected-profile: set it once per machine with `just profile <name>`.

dir := justfile_directory()
flake := "path:" + dir
profile := `cat .selected-profile 2>/dev/null || true`
nix := "nix --extra-experimental-features 'nix-command flakes'"
# With git beside it: Nix calls it for the inputs that are git repositories, and not every machine has it
with_git := nix + " shell --inputs-from " + flake + " nixpkgs#gitMinimal nixpkgs#nh nixpkgs#jq -c"
nh := with_git + " nh"
# Our own two inputs, each with its repository where that is on this machine, and the branch that `update` takes
own := "neomoon:claude/.bare/neomoon.git:tested neomacs:claude/neomacs/neomacs:neomoon"

_list:
    @just --justfile '{{justfile()}}' --list --unsorted

# Switch this user's setup (home-manager), no root. It takes in first what was committed on the other computers
home: _selected _committed _others
    #!/bin/sh
    set -eu
    dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
    '{{just_executable()}}' --justfile '{{justfile()}}' _copy "$dir/flake"
    {{nh}} home switch "path:$dir/flake" -c {{profile}}

# Switch the NixOS system: takes in the other computers' commits, shows what changes and asks first
system: _selected _committed _others
    #!/bin/sh
    # nh prints its summary and asks even when the built system is the one that runs
    set -eu
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    '{{just_executable()}}' --justfile '{{justfile()}}' _copy "$dir/flake"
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

# What `just home` and `just system` build: a copy of this checkout at TO. A path: flake has no commit, so the
# copy carries it (hosts/nixos-generations.nix). Without .git (the checkout of a first login) the system says "unknown"
_copy to:
    #!/bin/sh
    set -eu
    # What flake.lock names and GitHub has not yet goes from the repository here into the store, where Nix finds it
    # by its hash. Without the repository it comes from another machine's store
    for own in {{own}}; do
        repo=${own#*:}; repo=$HOME/${repo%:*}
        rev=$({{with_git}} jq -r ".nodes.${own%%:*}.locked.rev" '{{dir}}/flake.lock')
        {{with_git}} git -C "$repo" cat-file -e "$rev^{commit}" 2>/dev/null || continue
        {{with_git}} {{nix}} flake prefetch --json "git+file://$repo?allRefs=1&rev=$rev" > /dev/null
    done
    cp -r --reflink=auto '{{dir}}/.' '{{to}}'
    rm -rf '{{to}}/.git' '{{to}}/.revision'
    if [ -e '{{dir}}/.git' ]; then
        {{with_git}} git -C '{{dir}}' rev-parse HEAD > '{{to}}/.revision'
    fi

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

# Our own two inputs come from their repositories where these are on this machine: Neomoon as its test machine last passed it
# (Neomoon's dev/batch), Neomacs from the branch neomoon. The lock file names them as GitHub will have them. Nix takes
# what is not published yet from the store, here or of another machine of ours, by its hash.
# Update the inputs, all of them or the ones named, and commit the lock file, here only: `just sync` pushes it
update *inputs:
    #!/bin/sh
    set -eu
    set --
    for own in {{own}}; do
        name=${own%%:*} branch=${own##*:}
        repo=${own#*:}; repo=$HOME/${repo%:*}
        case ' {{inputs}} ' in '  ' | *" $name "*) ;; *) continue ;; esac
        rev=$({{with_git}} git -C "$repo" rev-parse -q --verify "$branch" 2>/dev/null) || continue
        echo "$name: $branch of $repo"
        set -- "$@" --override-input "$name" "git+file://$repo?ref=$branch&rev=$rev"
    done
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    {{with_git}} {{nix}} flake update --refresh --flake '{{flake}}' {{inputs}} "$@" --output-lock-file "$tmp/lock"
    {{with_git}} jq -S --slurpfile old '{{dir}}/flake.lock' '.nodes |= with_entries(
        if .value.locked.url // "" | startswith("file:") then
            $old[0].nodes[.key].original as $github
            | .value |= (.original = $github | .locked |= $github + {rev, narHash, lastModified})
        end)' "$tmp/lock" > "$tmp/public"
    cat "$tmp/public" > '{{dir}}/flake.lock'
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

# Evaluate every machine's setup without building; a warning fails it
check:
    #!/bin/sh
    set -eu
    for name in rivettop bolttop bolttop-rescue work; do
        echo "checking $name"
        {{nix}} eval --raw --option abort-on-warn true --no-write-lock-file \
            "{{flake}}#homeConfigurations.$name.activationPackage.drvPath" > /dev/null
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

# Merge what was committed here on the other computers, as Neomoon's link between them brought it (its
# docs/host-commits.md). Changes that do not fit together are left as they were, and nothing is switched
_others:
    #!/bin/sh
    set -eu
    link=$HOME/claude/.services/host-commits/hosts.git
    [ -e '{{dir}}/.git' ] && [ -d "$link" ] || exit 0
    git() { {{with_git}} git -C '{{dir}}' "$@"; }
    git fetch --quiet --prune --no-write-fetch-head "$link" '+refs/dotfiles/*:refs/hosts/*'
    for ref in $(git for-each-ref --format='%(refname)' refs/hosts); do
        ! git merge-base --is-ancestor "$ref" HEAD || continue
        echo "New from ${ref#refs/hosts/}:"
        git log --oneline --no-decorate --no-merges "HEAD..$ref"
        git merge --quiet --no-edit "$ref" && continue
        files=$(git diff --name-only --diff-filter=U)
        git merge --abort
        printf 'its changes and the ones here do not fit together: nothing was merged or switched\n%s\n' "$files" >&2
        exit 1
    done
