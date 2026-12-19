#!/bin/sh
# switch.sh <profile> [force]: home-manager switch, skipped when nothing changed since the last
# successful switch of this profile. The key is the narHash of the directory (gitignored local
# files included) plus the hash of flake.lock; the stored state also names the generation that
# switch produced, so a rollback or an expired generation triggers a new switch.
set -eu

profile=${1:?usage: switch.sh <profile> [force]}
force=${2:-}
dir=$(cd "$(dirname "$0")" && pwd)
state=${XDG_STATE_HOME:-$HOME/.local/state}
stamp=$state/dotfiles/switched-$profile
gen=$state/nix/profiles/home-manager

key=$(nix flake metadata --json --experimental-features 'nix-command flakes' "path:$dir" |
    sed -n 's/^{[^{]*"locked":{[^}]*"narHash":"\([^"]*\)".*/\1/p')
[ -n "$key" ] || { echo "switch.sh: no narHash from nix flake metadata" >&2; exit 1; }
key=$key:$(sha256sum "$dir/flake.lock" | cut -d' ' -f1)

# The desktop, where Neomoon is developed, runs the local repository's main, no publish: the
# `neomoon` input is overridden with that commit, and a new commit there is a reason to switch.
# Every other profile builds the published input, so a stale local clone can't pin it.
repo=$HOME/claude/.bare/neomoon.git
set --
if [ "$profile" = desktop ] && rev=$(git -C "$repo" rev-parse --verify -q main 2>/dev/null); then
    set -- --override-input neomoon "git+file://$repo?ref=main&rev=$rev"
    key=$key:$rev
fi

current=$(readlink -f "$gen" 2>/dev/null || true)
if [ "$force" != force ] && [ -n "$current" ] && [ -e "$current" ] &&
    [ "$(cat "$stamp" 2>/dev/null || true)" = "$key $current" ]; then
    echo "$profile: up to date"
    exit 0
fi

# A failed switch hands its log to Neomoon's mechanic as a repair, where Neomoon runs.
log=$state/dotfiles/switch-$profile.log
mkdir -p "$(dirname "$log")"
{ home-manager switch --experimental-features 'nix-command flakes' --flake "path:$dir#$profile" "$@" 2>&1
    echo $? > "$log.rc"; } | tee "$log"
rc=$(cat "$log.rc")
if [ "$rc" != 0 ]; then
    request=$HOME/claude/_tools/neomoon/bin/claude-mechanic-request
    if [ -x "$request" ] || [ -f "$request" ]; then
        python3 "$request" repair "switch-failed: $(uname -n) $profile (exit $rc)" log "$log" ||
            echo "switch.sh: could not file the repair" >&2
        echo "switch.sh: switch failed; the log went to the mechanic as a repair" >&2
    fi
    exit "$rc"
fi

current=$(readlink -f "$gen")
mkdir -p "$(dirname "$stamp")"
printf '%s %s\n' "$key" "$current" > "$stamp.tmp.$$"
mv "$stamp.tmp.$$" "$stamp"
