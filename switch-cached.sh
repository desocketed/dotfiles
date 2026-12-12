#!/bin/sh
# switch-cached.sh <profile>: move this checkout to the newest published commit whose Cachix CI
# run is green, then switch to it, so the switch downloads instead of building. Refuses while the
# newest commit's run is still going or failed, and when tracked files have local changes.
# Gitignored local files (hosts/local.nix, local.el, ...) are left as they are.
set -eu

profile=${1:?usage: switch-cached.sh <profile>}
dir=$(cd "$(dirname "$0")" && pwd)
repo=desocketed/dotfiles
branch=nixnixnix
cd "$dir"

remote=$(git remote -v | awk -v r="$repo" '$2 ~ r && $3 == "(fetch)" { print $1; exit }')
[ -n "$remote" ] || { echo "switch-cached: no remote points at github.com/$repo" >&2; exit 1; }
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "switch-cached: tracked files have local changes; commit or drop them first" >&2
    git status --short --untracked-files=no >&2
    exit 1
fi

git fetch --quiet "$remote" "$branch"
sha=$(git rev-parse "$remote/$branch")

run=$(curl -fsS "https://api.github.com/repos/$repo/actions/runs?head_sha=$sha&per_page=1")
status=$(printf '%s' "$run" | sed -n 's/.*"status": *"\([^"]*\)".*/\1/p' | head -1)
conclusion=$(printf '%s' "$run" | sed -n 's/.*"conclusion": *"\([^"]*\)".*/\1/p' | head -1)
if [ "$status" != completed ] || [ "$conclusion" != success ]; then
    echo "switch-cached: CI for ${sha%"${sha#???????}"} is ${status:-missing}${conclusion:+ ($conclusion)}; not switching yet" >&2
    echo "  https://github.com/$repo/actions" >&2
    exit 1
fi

git reset --quiet --hard "$sha"
echo "switch-cached: at ${sha%"${sha#???????}"}, CI green"
exec "$dir/switch.sh" "$profile"
