# Upload what this machine builds to the Cachix cache, which is public, unless it holds something of
# hosts/local.nix or of a machine's own local.nix (names, addresses, the login's password hash).
#   cachix-push add <queue>: Nix's post-build hook (hosts/common.nix), with DRV_PATH and OUT_PATHS:
#     only notes the build, one file in the queue
#   cachix-push work <cache> <token file> <hosts dir> <queue>: the user service works the queue once
#     no build has added to it for a while. What no current profile holds is dropped, also while it
#     uploads: a rebuild has replaced it
# Every doubt ends without an upload. hosts/cachix-push-test.sh tests it.

if [ "$1" = add ]; then
  queue=$2
  # Never made here: the hook may run as root, and the user could not empty root's directory
  [ -d "$queue" ] && [ -n "${DRV_PATH:-}" ] || exit 0
  new=$(mktemp "$queue/.new.XXXXXX")
  printf '%s\n%s\n' "$DRV_PATH" "${OUT_PATHS:-}" >"$new"
  chmod 644 "$new"
  mv -f "$new" "$queue/${DRV_PATH##*/}"
  exit 0
fi

cache=$2 token=$3 hosts=$4 queue=$5
quiet=${CACHIX_PUSH_QUIET:-180}
poll=${CACHIX_PUSH_POLL:-15}
power=${CACHIX_PUSH_POWER:-/sys/class/power_supply}
links=${CACHIX_PUSH_LINKS-/run/current-system $HOME/.local/state/home-manager/gcroots/current-home $HOME/.local/state/nix/profiles/home-manager $HOME/.nix-profile}
logfile=$HOME/.cache/cachix-push.log

log() {
  if [ "$(stat -c %s "$logfile" 2>/dev/null || echo 0)" -gt 262144 ]; then
    tail -n 1000 "$logfile" >"$logfile.tail" && mv "$logfile.tail" "$logfile"
  fi
  printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$logfile"
}

# A laptop with no charger online. A desktop, and a mouse's battery, do not count
on_battery() {
  local supply type battery=1
  for supply in "$power"/*; do
    type=$(cat "$supply/type" 2>/dev/null) || continue
    case $type in
      Mains | USB) [ "$(cat "$supply/online" 2>/dev/null || echo 0)" = 0 ] || return 1 ;;
      Battery) [ "$(cat "$supply/scope" 2>/dev/null)" = Device ] || battery=0 ;;
    esac
  done
  return "$battery"
}

metered() {
  local nmcli
  nmcli=$(command -v nmcli) || nmcli=/run/current-system/sw/bin/nmcli
  [ -x "$nmcli" ] || return 1
  [[ $("$nmcli" -t -f GENERAL.METERED device show 2>/dev/null) == *GENERAL.METERED:yes* ]]
}

# Not now: the queue stays, and the timer comes back. A running build may still be part of a switch,
# whose earlier outputs no profile holds yet
paused() {
  on_battery || metered || pgrep -G nixbld >/dev/null 2>&1
}

# $tmp/closure: all that the current profiles hold, computed again only when a profile link changed.
# Fails when that cannot be told
closure_of=
refresh_closure() {
  local link target targets=()
  for link in $links; do
    if target=$(readlink -e "$link"); then targets+=("$target"); fi
  done
  [ ${#targets[@]} -gt 0 ] || return 1
  [ "${targets[*]}" != "$closure_of" ] || return 0
  nix-store --query --requisites "${targets[@]}" >"$tmp/closure.new" || return 1
  mv "$tmp/closure.new" "$tmp/closure"
  closure_of=${targets[*]}
}

current() { grep -qxF -- "$1" "$tmp/closure"; }

# Every quoted value counts, so that a new setting does too, but for these keys: half of all programs
# hold a timezone. A value under six letters (a role's name) would be found in any large one
private_values() {
  local file harmless='timezone|publicKey|emoji|pronouns|mode|permission_mode|model'
  : >"$tmp/values"
  [ -r "$hosts/local.nix" ] || return 1
  for file in "$hosts"/local.nix "$hosts"/*/local.nix; do
    [ -e "$file" ] || continue
    sed -E "/^[[:space:]]*#/d; s/\\b($harmless)[[:space:]]*=[[:space:]]*\"[^\"]*\"//g" "$file" |
      { grep -oE '"[^"]{6,}"' || true; } | sed 's/^"//; s/"$//' >>"$tmp/values" || return 1
  done
  [ -s "$tmp/values" ]
}

# 0: uploaded, 1: failed, 2: stopped, because no profile holds it any more
upload() {
  local out=$1 pid timer
  CACHIX_AUTH_TOKEN=$(cat "$token") setsid cachix push "$cache" "$out" >"$tmp/upload" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$poll" &
    timer=$!
    wait -n "$pid" "$timer" || true
    kill "$timer" 2>/dev/null || true
    kill -0 "$pid" 2>/dev/null || break
    if refresh_closure && ! current "$out"; then
      # setsid made it the leader of its own group
      kill -TERM -- "-$pid" 2>/dev/null || true
      sleep 2
      kill -KILL -- "-$pid" 2>/dev/null || true
      wait "$pid" || true
      return 2
    fi
  done
  wait "$pid" || return 1
}

# Handles one build of the queue. Its file goes, unless an upload of it is to be tried again
work_entry() {
  local entry=$1 drv='' out tries=0 outs=() there=() wanted=() failed='' mine where found status
  { IFS= read -r drv && read -r -a outs && read -r tries; } <"$entry" || true
  tries=${tries:-0}
  for out in "${outs[@]}"; do
    [ ! -e "$out" ] || there+=("$out")
  done
  if [ ! -r "$drv" ] || [ ${#there[@]} = 0 ]; then
    log "dropped, gone from the store: ${drv##*/}"
    rm -f "$entry"
    return
  fi
  # Settings files, wrappers and whole profiles or systems are made on the spot (preferLocalBuild),
  # in less time than a download takes, and are where the personal values end up
  if grep -qE 'preferLocalBuild[\\":, ]+(1|true)' "$drv"; then
    log "kept here, made on the spot: ${drv##*/}"
    rm -f "$entry"
    return
  fi
  for out in "${there[@]}"; do
    if current "$out"; then wanted+=("$out"); else log "replaced before the upload: $out"; fi
  done
  if [ ${#wanted[@]} -gt 0 ] && ! private_values; then
    log "kept here, no values of local.nix to filter by: ${drv##*/}"
    wanted=()
  fi
  for out in "${wanted[@]}"; do
    # The upload takes along all that OUT needs; what cache.nixos.org signed has nothing of ours
    if ! nix --extra-experimental-features nix-command path-info --recursive --sigs "$out" >"$tmp/paths"; then
      log "failed, no path-info: $out"
      failed=1
      continue
    fi
    mine=$(awk '!/cache\.nixos\.org-1:/ { print $1 }' "$tmp/paths")
    # grep without a file would search the working directory
    if [ -z "$mine" ]; then
      log "nothing of ours to upload: $out"
      continue
    fi
    # 0: found, 1: nothing, 2: something could not be read
    found=0
    # shellcheck disable=SC2086
    where=$(nice -n 19 grep -rlaF -m1 -f "$tmp/values" -- $mine) || found=$?
    if [ "$found" != 1 ] || [ -n "$where" ]; then
      log "kept here: $out ($(printf '%s\n' "$where" | head -n 1 | cut -c1-200) holds a value of local.nix)"
      continue
    fi
    status=0
    upload "$out" || status=$?
    case $status in
      0) log "uploaded: $out" ;;
      2) log "stopped, replaced: $out" ;;
      *)
        log "failed: $out ($(tail -n 1 "$tmp/upload" | cut -c1-200))"
        failed=1
        ;;
    esac
  done
  if [ -z "$failed" ]; then
    rm -f "$entry"
  elif [ $((tries + 1)) -ge 5 ]; then
    log "dropped after 5 failed tries: ${drv##*/}"
    rm -f "$entry"
  else
    # With the old time: a retry is no new build to wait after
    printf '%s\n%s\n%s\n' "$drv" "${outs[*]}" $((tries + 1)) >"$queue/.retry"
    touch -r "$entry" "$queue/.retry"
    mv -f "$queue/.retry" "$entry"
  fi
}

# Without a token, the queue waits for one
[ -r "$token" ] && [ -d "$queue" ] || exit 0
mkdir -p "${logfile%/*}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
shopt -s nullglob
declare -A seen
while :; do
  next='' newest=0
  for entry in "$queue"/*; do
    [ -n "${seen[$entry]:-}" ] || next=${next:-$entry}
    changed=$(stat -c %Y "$entry")
    [ "$changed" -le "$newest" ] || newest=$changed
  done
  [ -n "$next" ] || break
  ! paused || break
  age=$(($(date +%s) - newest))
  if [ "$age" -lt "$quiet" ]; then
    sleep $((quiet - age))
    continue
  fi
  refresh_closure || break
  seen[$next]=1
  work_entry "$next"
done
