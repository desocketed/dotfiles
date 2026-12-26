#!/usr/bin/env bash
# Tests of cachix-push.sh with a temporary HOME and fake nix-store, nix, cachix, nmcli and pgrep:
# bash hosts/cachix-push-test.sh
# The checks are evaluated, hence their single quotes
# shellcheck disable=SC2016
set -u
script=$(dirname "$(readlink -f "$0")")/cachix-push.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
fails=0

fake() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$root/bin/$1"
  chmod +x "$root/bin/$1"
}
mkdir "$root/bin"
fake nix-store 'cat "$T/closure"'
fake nix 'for last; do :; done; printf "%s\t\t\n" "$last"'
fake nmcli 'echo "GENERAL.METERED:$(cat "$T/metered" 2>/dev/null || echo no)"'
fake pgrep '[ -e "$T/building" ]'
# Notes each upload; $T/slow: seconds it takes, in a child process; $T/fail: it fails
fake cachix 'echo "$3" >>"$T/pushed"
if [ -e "$T/slow" ]; then sleep "$(cat "$T/slow")" & echo $! >"$T/child"; wait; echo "$3" >>"$T/finished"; fi
[ ! -e "$T/fail" ] || { echo "no network" >&2; exit 1; }'

# A fresh machine: a token, a local.nix, an empty queue, one profile, on mains
setup() {
  echo "- $1"
  T=$root/$1
  queue=$T/home/.local/state/cachix-push/queue
  mkdir -p "$queue" "$T/store" "$T/hosts" "$T/power/AC" "$T/power/BAT" "$T/profile"
  echo Mains >"$T/power/AC/type"
  echo 1 >"$T/power/AC/online"
  echo Battery >"$T/power/BAT/type"
  echo secret-token >"$T/token"
  echo 'username = "hunter-of-secrets";' >"$T/hosts/local.nix"
  : >"$T/closure"
  : >"$T/pushed"
}
run() {
  env T="$T" HOME="$T/home" PATH="$root/bin:$PATH" CACHIX_PUSH_QUIET="${quiet:-0}" CACHIX_PUSH_POLL=1 \
    CACHIX_PUSH_POWER="$T/power" CACHIX_PUSH_LINKS="$T/profile $T/missing" "$@"
}
work() { run bash -euo pipefail "$script" work cache "$T/token" "$T/hosts" "$queue"; }
# A build of $1 whose output holds $2, noted as the hook does; current unless $3 is "old"
build() {
  echo "drv" >"$T/store/$1.drv"
  echo "${2:-nothing}" >"$T/store/$1"
  [ "${3:-}" = old ] || echo "$T/store/$1" >>"$T/closure"
  run env DRV_PATH="$T/store/$1.drv" OUT_PATHS="$T/store/$1" bash -euo pipefail "$script" add "$queue"
}
check() {
  if ! eval "$2"; then
    echo "  FAILED: $1"
    fails=$((fails + 1))
  fi
}
queued() { find "$queue" -type f | wc -l; }
logged() { grep -q "$1" "$T/home/.cache/cachix-push.log" 2>/dev/null; }

setup queue-and-coalesce
build a
build a
build b
check "one entry per build" '[ "$(queued)" = 2 ]'
check "readable by others, as root may write it" '[ "$(stat -c %a "$queue/a.drv")" = 644 ]'
check "the hook only queues" '[ ! -s "$T/pushed" ]'
# shellcheck disable=SC2034 # read by the checks, which eval their condition
start=$(date +%s)
quiet=3 work
check "waited for quiet" '[ $(($(date +%s) - start)) -ge 2 ]'
check "both uploaded" '[ "$(wc -l <"$T/pushed")" = 2 ] && logged "uploaded: $T/store/b"'
check "queue empty" '[ "$(queued)" = 0 ]'

setup no-queue
rmdir "$queue"
build a
check "the hook makes no directory" '[ ! -e "$queue" ]'

setup replaced-before
build a nothing old
build b
work
check "only the current one" '[ "$(cat "$T/pushed")" = "$T/store/b" ]'
check "logged" 'logged "replaced before the upload: $T/store/a"'
check "dropped" '[ "$(queued)" = 0 ]'

setup gone
build a
rm "$T/store/a"
work
check "dropped unseen" '[ "$(queued)" = 0 ] && [ ! -s "$T/pushed" ]'

setup replaced-during
build a
echo 30 >"$T/slow"
(sleep 2 && : >"$T/closure" && ln -sfn "$T/store" "$T/profile.new" && rmdir "$T/profile" && mv -T "$T/profile.new" "$T/profile") &
# shellcheck disable=SC2034 # read by the checks, which eval their condition
start=$(date +%s)
work
wait
check "stopped early" '[ $(($(date +%s) - start)) -lt 15 ]'
check "upload was running" '[ -s "$T/pushed" ] && [ ! -e "$T/finished" ]'
check "its whole group killed" '! kill -0 "$(cat "$T/child")" 2>/dev/null'
check "logged" 'logged "stopped, replaced: $T/store/a"'
check "dropped" '[ "$(queued)" = 0 ]'

setup private-value
build a "x hunter-of-secrets y"
work
check "not uploaded" '[ ! -s "$T/pushed" ]'
check "logged" 'logged "kept here: $T/store/a"'
check "dropped" '[ "$(queued)" = 0 ]'

setup no-local-nix
build a
rm "$T/hosts/local.nix"
work
check "not uploaded" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 0 ]'

setup made-on-the-spot
build a
echo '"preferLocalBuild":"1"' >"$T/store/a.drv"
work
check "not uploaded" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 0 ]'

setup battery
build a
echo 0 >"$T/power/AC/online"
work
check "queue left" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 1 ]'
rm -r "$T/power/BAT"
work
check "a desktop uploads" '[ -s "$T/pushed" ]'

setup metered
build a
echo "yes (guessed)" >"$T/metered"
work
check "queue left" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 1 ]'

setup building
build a nothing old
: >"$T/building"
work
check "queue left while a build runs" '[ "$(queued)" = 1 ]'

setup no-token
build a
rm "$T/token"
work
check "queue left" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 1 ]'

setup no-profile
build a
rmdir "$T/profile"
work
check "queue left" '[ ! -s "$T/pushed" ] && [ "$(queued)" = 1 ]'

setup retried
build a
: >"$T/fail"
work
check "one try per run, stays queued" '[ "$(wc -l <"$T/pushed")" = 1 ] && [ "$(queued)" = 1 ]'
check "logged with the reason" 'logged "failed: $T/store/a (no network)"'
work && work && work
check "still queued after 4" '[ "$(queued)" = 1 ]'
work
check "dropped after 5" '[ "$(queued)" = 0 ] && logged "dropped after 5 failed tries"'
check "5 tries" '[ "$(wc -l <"$T/pushed")" = 5 ]'

setup long-log
build a
mkdir -p "$T/home/.cache"
seq 100000 >"$T/home/.cache/cachix-push.log"
work
check "log capped" '[ "$(wc -l <"$T/home/.cache/cachix-push.log")" -le 1001 ]'

echo "$fails failed"
[ "$fails" = 0 ]
