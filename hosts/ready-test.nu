# Tests of ready.nu and its recipes: `nu hosts/ready-test.nu`. Two made-up machines with a clone each of made-up
# dotfiles and a made-up Neomoon; nix, nix-store, nh and neomoon-run are fakes, so nothing is built or switched.
# Needs just and git.

const DIR = path self ..

# Two paths that are in any store: what the fake nix has built for rivettop
def built [name: string]: nothing -> string {
    which $name | get path.0 | path expand | path split | first 4 | path join
}

def fake [dir: path, name: string, text: string] {
    $"#!/bin/sh\nset -eu\n($text)" | save $"($dir)/($name)"
    chmod +x $"($dir)/($name)"
}

def commit [repo: path, file: string] {
    $file | save --append $"($repo)/($file)"
    ^git -C $repo add --all
    ^git -C $repo commit --quiet --message $file
}

def head [repo: path, ref: string = HEAD]: nothing -> string { ^git -C $repo rev-parse $ref }

# RECIPE on the machine NAME, ANSWER typed: its output and how it ended
def just-on [t: path, name: string, recipe: string, answer: string = "n"] {
    let home = $"($t)/($name)"
    with-env {HOME: $home, USER: tester, XDG_STATE_HOME: $"($home)/state", T: $t, READY_SYSTEM: $"($t)/runs-system", PATH: ($env.PATH | prepend $"($t)/bin")} {
        let r = $"($answer)\n" | ^just --justfile $"($home)/dotfiles/justfile" $recipe | complete
        {exit_code: $r.exit_code, stdout: $"($r.stdout)($r.stderr)"}
    }
}

def --env setup []: nothing -> path {
    let t = mktemp --directory
    mkdir $"($t)/bin" $"($t)/src/hosts/rivettop-nixos" $"($t)/moon" $"($t)/store/home" $"($t)/store/system"
    for name in [justfile .gitignore hosts/ready.nu] { cp $"($DIR)/($name)" $"($t)/src/($name)" }
    '{"nodes": {"root": {"inputs": {"neomacs": "n"}}, "n": {"locked": {"rev": "4abd3115251b4d7c845093f4be621fb1d3de008f"}}}}' | save $"($t)/src/flake.lock"
    for repo in [src moon] {
        ^git init --quiet --initial-branch main $"($t)/($repo)"
        commit $"($t)/($repo)" first
    }
    "x" | save $"($t)/src/hosts/rivettop-nixos/default.nix"
    commit $"($t)/src" second
    for name in [bolttop rivettop] {
        let home = $"($t)/($name)"
        mkdir $"($home)/claude/.bare" $"($home)/.local/state/home-manager/gcroots" $"($home)/state"
        ^git clone --quiet $"($t)/src" $"($home)/dotfiles"
        ^git clone --quiet --bare $"($t)/moon" $"($home)/claude/.bare/neomoon.git"
        $name | save $"($home)/dotfiles/.selected-profile"
        '"private-value"' | save $"($home)/dotfiles/hosts/local.nix"
    }
    ln -s $"($t)/store/home" $"($t)/bolttop/.local/state/home-manager/gcroots/current-home"
    ln -s $"($t)/store/system" $"($t)/runs-system"

    # `nix shell ... -c` runs the command; a build gives what there is, and fails where $T/broken says so
    fake $"($t)/bin" nix $"case \" $* \" in
*\" shell \"*\) while [ \"$1\" != -c ]; do shift; done; shift; exec \"$@\" ;;
*\" flake lock \"*\) echo \"lock $*\" >> $T/log; exit 0 ;;
esac
link= last=; for a; do [ \"$last\" != --out-link ] || link=$a; last=$a; done
case $last in
*bolttop.activationPackage\) out=$T/store/home ;;
*bolttop.config*\) out=$T/store/system ;;
*\) [ ! -e $T/broken ] || { echo 'does not build' >&2; exit 1; }
    copy=${last#path:}; copy=${copy%%#*}
    ! grep -rq private-value \"$copy\" || echo LEAK >> $T/log
    grep -q tester \"$copy/hosts/local.nix\" && grep -q tester \"$copy/hosts/rivettop-nixos/local.nix\"
    case $last in *activationPackage\) out=(built nu) ;; *\) out=(built git) ;; esac ;;
esac
[ -z \"$link\" ] || ln -s $out $link
echo $out
"
    fake $"($t)/bin" nix-store "echo \"got $2\" >> $T/log; ln -sfn $2 $4; echo $4\n"
    fake $"($t)/bin" nh "echo \"nh $*\" >> $T/log\n[ \"$1\" != os ] || [ \"$2\" != build ] || { mkdir -p $T/new/etc; : > $T/new/etc/fstab; ln -sfn $T/new \"${9}\"; }\n"
    # As the real one: all three files, or a reason and none
    fake $"($t)/bin" neomoon-run "[ ! -e $T/off ] || { echo \"Error: $2: it does not answer: is it on?\" >&2; exit 1; }
[ -e $T/$2/state/neomoon/ready/mark.json ] || { echo 'Error: there is no ready mark there' >&2; exit 1; }
cp $T/$2/state/neomoon/ready/*.* $3; cp $T/$2/state/neomoon/ready/mark.json $3\n"
    $t
}

def check [what: string, ok: bool, got: any = ""] {
    if not $ok { error make --unspanned {msg: $"FAILED: ($what)\n($got)"} }
    print $"ok: ($what)"
}

def log [t: path]: nothing -> string { if ($"($t)/log" | path exists) { open --raw $"($t)/log" } else { "" } }

def main [] {
    $env.GIT_CONFIG_GLOBAL = "/dev/null"
    for who in [AUTHOR COMMITTER] { load-env {$"GIT_($who)_NAME": t, $"GIT_($who)_EMAIL": t@example.com} }
    let t = setup
    let bolt = $"($t)/bolttop"
    let rivet = $"($t)/rivettop"
    let ready = $"($bolt)/state/neomoon/ready"
    let before = head $"($rivet)/dotfiles"

    let r = just-on $t rivettop take y
    check "without a mark nothing is taken" ($r.exit_code != 0 and $r.stdout =~ "no ready mark") $r.stdout
    let r = just-on $t rivettop ready
    check "only bolttop leaves a mark" ($r.exit_code != 0 and $r.stdout =~ "only bolttop") $r.stdout

    commit $"($bolt)/dotfiles" news
    commit $"($t)/moon" moon-news
    ^git -C $"($bolt)/claude/.bare/neomoon.git" fetch --quiet $"($t)/moon" main:main main:installed
    let installed = head $"($t)/moon"
    commit $"($t)/moon" tested-later
    ^git -C $"($bolt)/claude/.bare/neomoon.git" fetch --quiet $"($t)/moon" main:main main:tested
    "x" | save $"($bolt)/dotfiles/stray"
    let r = just-on $t bolttop ready
    check "a dirty tree is refused" ($r.exit_code != 0 and $r.stdout =~ "not committed" and not ($ready | path exists)) $r.stdout
    rm $"($bolt)/dotfiles/stray"

    rm $"($t)/runs-system"
    ln -s $"($t)/store/home" $"($t)/runs-system"
    let r = just-on $t bolttop ready
    check "a commit that does not run is refused" ($r.exit_code != 0 and $r.stdout =~ "just system" and not ($ready | path exists)) $r.stdout
    rm $"($t)/runs-system"
    ln -s $"($t)/store/system" $"($t)/runs-system"

    touch $"($t)/broken"
    let r = just-on $t bolttop ready
    check "a build that fails leaves no mark" ($r.exit_code != 0 and not ($ready | path exists)) $r.stdout
    rm $"($t)/broken"

    let r = just-on $t bolttop ready
    check "the mark is left" ($r.exit_code == 0 and ($"($ready)/mark.json" | path exists)) $r.stdout
    check "no value of a local.nix gets into rivettop's build" ((log $t) !~ LEAK)
    let mark = open $"($ready)/mark.json"
    check "it names what runs" ($mark.dotfiles == (head $"($bolt)/dotfiles") and $mark.neomoon == $installed and $mark.home == (built nu) and $mark.system == (built git)) $mark

    touch $"($t)/broken"
    just-on $t bolttop ready
    check "a later failure keeps the mark" ((open $"($ready)/mark.json") == $mark)
    rm $"($t)/broken"

    touch $"($t)/off"
    let r = just-on $t rivettop take y
    check "a host that is off is said" ($r.exit_code != 0 and $r.stdout =~ "nothing was switched" and $r.stdout =~ "is it on") $r.stdout
    rm $"($t)/off"

    cp $"($ready)/neomoon.bundle" $"($t)/kept"
    "other" | save --append $"($ready)/neomoon.bundle"
    let r = just-on $t rivettop take y
    check "a bundle that is not the mark's is refused" ($r.exit_code != 0 and $r.stdout =~ "not the one of the mark") $r.stdout
    cp $"($t)/kept" $"($ready)/neomoon.bundle"

    let r = just-on $t rivettop take n
    check "it shows what is new and asks" ($r.exit_code != 0 and $r.stdout =~ "news" and $r.stdout =~ "moon-news" and $r.stdout =~ '\[y/N\]') $r.stdout
    check "no refusal and no `n` switched or moved a branch" ((head $"($rivet)/dotfiles") == $before and (log $t) !~ "nh ") (log $t)

    commit $"($rivet)/dotfiles" own-work
    let r = just-on $t rivettop take y
    check "commits of its own are named and stop it" ($r.exit_code != 0 and $r.stdout =~ "own-work" and (log $t) !~ "nh ") $r.stdout
    ^git -C $"($rivet)/dotfiles" reset --quiet --hard $before

    let main = head $"($rivet)/claude/.bare/neomoon.git" main
    let r = just-on $t rivettop take y
    check "a yes brings the dotfiles to the mark" ($r.exit_code == 0 and (head $"($rivet)/dotfiles") == $mark.dotfiles) $r.stdout
    check "home is switched with the mark's Neomoon" ((log $t) =~ $"taken/neomoon.git\\?ref=ready&rev=($mark.neomoon)" and (log $t) =~ "nh home switch") (log $t)
    check "and the system too" ((log $t) =~ "nh os (switch|boot)") (log $t)
    check "Neomoon's checkout on rivettop stays" ((head $"($rivet)/claude/.bare/neomoon.git" main) == $main)
    rm --recursive --force $t
}
