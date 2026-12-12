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

current=$(readlink -f "$gen" 2>/dev/null || true)
if [ "$force" != force ] && [ -n "$current" ] && [ -e "$current" ] &&
    [ "$(cat "$stamp" 2>/dev/null || true)" = "$key $current" ]; then
    echo "$profile: up to date"
    exit 0
fi

home-manager switch --experimental-features 'nix-command flakes' --flake "path:$dir#$profile"

current=$(readlink -f "$gen")
mkdir -p "$(dirname "$stamp")"
printf '%s %s\n' "$key" "$current" > "$stamp.tmp.$$"
mv "$stamp.tmp.$$" "$stamp"
