# The ready mark: bolttop says which commits it runs and has built rivettop's packages for (`just ready`), and
# rivettop goes to exactly those (`just take`). Neomoon carries the mark and its two git bundles between them
# (its docs/host-packages.md, "The ready mark"). hosts/ready-test.nu tests it.
#
# mark.json: time, the commits `dotfiles`, `neomoon` and `neomacs` (the one that flake.lock pins, which rivettop builds),
# the store paths `home` and `system`, and for each bundle in `files` its size and sha256.
#
# rivettop's local.nix never leaves it, so the paths are of its profiles with stubs in its place: what depends on
# the real one is built on rivettop itself.

const MAKER = "bolttop"
const TAKER = "rivettop"
const NIX = [--extra-experimental-features 'nix-command flakes']
const DIR = path self ..

def state []: nothing -> path {
    $env.XDG_STATE_HOME? | default ($env.HOME | path join .local state) | path join neomoon
}

def stop [why: string] {
    print --stderr $why
    exit 1
}

def recipe [...args: string] { ^just --justfile ($DIR | path join justfile) ...$args }

# The commit that a reference to a local Neomoon names
def commit-of [ref: string]: nothing -> string { $ref | parse --regex 'rev=(?<rev>[0-9a-f]{40})$' | get rev.0 }

def build [what: string]: nothing -> path {
    ^nix ...$NIX build --no-link --print-out-paths $what | str trim
}

# Build WHAT, kept by the link LINK. One build at a time where Neomoon keeps the order
def build-kept [what: string, link: path] {
    let turn = if (which neom-turn | is-empty) { [] } else { [neom-turn --] }
    let words = [...$turn nix ...$NIX build --out-link $link $what]
    run-external ...$words
}

# REV of REPO with its history as the bundle FILE, by way of a repository of its own: containers write
# the config of REPO, and a fetch is what git does not let that run anything for
def bundle [repo: path, rev: string, file: path] {
    let bare = mktemp --directory
    ^git init --quiet --bare $bare
    ^git -C $bare fetch --quiet $repo $"($rev):refs/heads/ready"
    ^git -C $bare bundle create --quiet $file refs/heads/ready
    rm --recursive $bare
}

# The commits of REPO in RANGE, a line each, at most 30
def commits [repo: path, range: string]: nothing -> string {
    let lines = ^git -C $repo log --oneline --no-decorate --no-show-signature $range | lines
    $lines | first 30 | append (if ($lines | length) > 30 { [$"... ($lines | length) in all"] } else { [] }) | str join "\n"
}

# On bolttop, after `just home` and `just system`: build rivettop's setup for what runs here and leave the mark
def "main ready" [profile: string] {
    if $profile != $MAKER { stop $"only ($MAKER) leaves a mark, this is ($profile)" }
    let rev = ^git -C $DIR rev-parse HEAD
    # The one that `just home` installed: what is tested moves on by itself
    let neomoon = recipe _local claude/.bare/neomoon.git installed
    if ($neomoon | is-empty) { stop "the mark needs the local Neomoon" }
    let tmp = mktemp --directory
    try {
        print "Is this commit what runs here?"
        recipe _home-flake $"($tmp)/home" $neomoon
        let home = build $"path:($tmp)/home#homeConfigurations.($MAKER).activationPackage"
        recipe _system-flake $"($tmp)/system"
        let system = build $"path:($tmp)/system#nixosConfigurations.($MAKER).config.system.build.toplevel"
        for it in [
            [built runs recipe];
            [$home ($env.HOME | path join .local state home-manager gcroots current-home) home]
            [$system ($env.READY_SYSTEM? | default /run/current-system) system]
        ] {
            if $it.built != ($it.runs | path expand) {
                error make --unspanned {msg: $"($MAKER) does not run this commit: `just ($it.recipe)` first"}
            }
        }

        print $"Building ($TAKER)'s setup"
        # A clone has only what is committed: no local.nix of this machine gets into the build
        let copy = $"($tmp)/($TAKER)"
        ^git clone --quiet --no-checkout $DIR $copy
        ^git -C $copy checkout --quiet --detach $rev
        rm --recursive --force $"($copy)/.git"
        let here = $DIR | path expand | to json
        $"{ modules.dotfiles = { dir = ($here); username = ($env.USER | to json); homeDirectory = ($env.HOME | to json); }; }\n"
        | save $"($copy)/hosts/local.nix"
        $"{ host.user = ($env.USER | to json); host.authorizedKeys = [ ]; }\n" | save $"($copy)/hosts/($TAKER)-nixos/local.nix"
        $"($rev)\n" | save $"($copy)/.revision"
        # The system goes by flake.lock, as `just system` does; only the home has the local Neomoon
        build-kept $"path:($copy)#nixosConfigurations.($TAKER).config.system.build.toplevel" $"($tmp)/built-system"
        recipe _lock $copy $neomoon ""
        build-kept $"path:($copy)#homeConfigurations.($TAKER).activationPackage" $"($tmp)/built-home"

        bundle $DIR $rev $"($tmp)/dotfiles.bundle"
        bundle ($neomoon | parse 'git+file://{repo}?{_}' | get repo.0) (commit-of $neomoon) $"($tmp)/neomoon.bundle"
        let lock = open --raw $"($copy)/flake.lock" | from json
        let mark = {
            time: (date now | format date "%F %H:%M")
            dotfiles: $rev
            neomoon: (commit-of $neomoon)
            neomacs: ($lock.nodes | get $lock.nodes.root.inputs.neomacs | get locked.rev)
            home: ($"($tmp)/built-home" | path expand)
            system: ($"($tmp)/built-system" | path expand)
            files: ([dotfiles.bundle neomoon.bundle] | each {|name|
                let file = $"($tmp)/($name)"
                [$name {size: (ls --directory $file | get size.0 | into int), sha256: (open --raw $file | hash sha256)}]
            } | into record)
        }

        # The old mark goes first and the new one comes last, in one step: whoever asks in between is told that there is none
        let ready = state | path join ready
        ^mkdir -p -m 700 $ready
        rm --force $"($ready)/mark.json"
        for name in [home system] { ^nix-store --realise ($mark | get $name) --add-root $"($ready)/($name)" o> /dev/null }
        for name in [dotfiles.bundle neomoon.bundle] { mv --force $"($tmp)/($name)" $ready }
        $mark | to json | save $"($ready)/.mark.new"
        mv --force $"($ready)/.mark.new" $"($ready)/mark.json"
        print $"Ready for ($TAKER): dotfiles ($rev | str substring 0..6), Neomoon ($mark.neomoon | str substring 0..6)"
    } catch {|e|
        rm --recursive --force $tmp
        stop $"no new mark: ($e.msg)"
    }
    rm --recursive --force $tmp
}

# On rivettop: fetch bolttop's mark and packages, show what is new, ask, and switch home and system to it
def "main take" [profile: string] {
    if $profile != $TAKER { stop $"only ($TAKER) takes the mark, this is ($profile)" }
    let tmp = mktemp --directory
    let taken = state | path join taken
    let neomoon_repo = $taken | path join neomoon.git
    let mark = try {
        if (^git -C $DIR symbolic-ref -q HEAD | complete).exit_code != 0 { error make --unspanned {msg: "no branch is checked out here"} }
        # It asks the unit on a socket that no container can write, and says why when there is nothing
        let got = ^neomoon-run ready $MAKER $tmp | complete
        if $got.exit_code != 0 { error make --unspanned {msg: ($got.stderr | str trim | str replace 'Error: ' '')} }
        let mark = open $"($tmp)/mark.json"
        for name in [dotfiles neomoon neomacs] {
            if ($mark | get $name) !~ '^[0-9a-f]{40}$' { error make --unspanned {msg: $"the mark's ($name) is no commit"} }
        }
        for name in [home system] {
            if ($mark | get $name) !~ '^/nix/store/[0-9a-z]{32}-[0-9A-Za-z+._?=-]+$' { error make --unspanned {msg: $"the mark's ($name) is no store path"} }
        }
        for name in [dotfiles.bundle neomoon.bundle] {
            if (open --raw $"($tmp)/($name)" | hash sha256) != ($mark.files | get $name | get sha256) {
                error make --unspanned {msg: $"($name) is not the one of the mark"}
            }
        }

        # Only objects: no branch moves before the answer
        ^git -C $DIR fetch --quiet --no-write-fetch-head $"($tmp)/dotfiles.bundle" refs/heads/ready
        let own = commits $DIR $"($mark.dotfiles)..HEAD"
        if ($own | is-not-empty) {
            error make --unspanned {msg: $"this checkout has commits that ($MAKER)'s ready state has not \(`just sync` brings them there):\n($own)"}
        }
        # Neomoon's commits go into a repository that no container writes. Built from there, the checkout in ~/claude stays as it is
        if not ($neomoon_repo | path exists) { ^git init --quiet --bare --initial-branch ready $neomoon_repo }
        ^git -C $neomoon_repo fetch --quiet --force $"($tmp)/neomoon.bundle" refs/heads/ready:refs/heads/ready
        if (^git -C $neomoon_repo rev-parse refs/heads/ready) != $mark.neomoon { error make --unspanned {msg: "neomoon.bundle is not at the mark's commit"} }

        print $"Downloading what ($MAKER) has built"
        for name in [home system] { ^nix-store --realise ($mark | get $name) --add-root ($taken | path join $name) o> /dev/null }
        $mark
    } catch {|e|
        rm --recursive --force $tmp
        stop $"nothing was switched: ($e.msg)"
    }
    rm --recursive --force $tmp

    print $"\n($MAKER) was ready at ($mark.time). New in the dotfiles:"
    print (commits $DIR $"HEAD..($mark.dotfiles)" | default --empty "nothing")
    let main = $env.HOME | path join claude .bare neomoon.git
    if ($main | path exists) {
        ^git -C $neomoon_repo fetch --quiet --force $main main:refs/heads/here
        print "\nNeomoon, against main here:"
        print (commits $neomoon_repo here..ready | default --empty "nothing new")
        let own = commits $neomoon_repo ready..here
        if ($own | is-not-empty) { print $"\nIn Neomoon's main here and NOT in what ($MAKER) has ready:\n($own)" }
    }
    print --no-newline "\nSwitch home and system to it? [y/N] "
    if (^head -n 1 | str trim) not-in [y yes] { stop "nothing was switched" }

    ^git -C $DIR merge --quiet --ff-only $mark.dotfiles
    recipe home $"git+file://($neomoon_repo)?ref=ready&rev=($mark.neomoon)"
    recipe system
}

def main [] { stop "see: just ready, just take" }
