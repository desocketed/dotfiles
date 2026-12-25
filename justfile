# Everything for this repository. The profile (framework, desktop, work) is kept in
# .selected-profile: set it once per machine with `just profile <name>`.

dir := justfile_directory()
flake := "path:" + dir
profile := `cat .selected-profile 2>/dev/null || true`
nix := "nix --extra-experimental-features 'nix-command flakes'"
nh := nix + " run --inputs-from " + flake + " nixpkgs#nh --"

# The machines Neomoon is developed on run the local repository's main, not the published pin
neomoon := `git -C ~/claude/.bare/neomoon.git rev-parse --verify -q main 2>/dev/null || true`
override := if neomoon == "" { "" } else { "--override-input neomoon git+file://" + home_directory() + "/claude/.bare/neomoon.git?ref=main&rev=" + neomoon }

_list:
    @just --justfile '{{justfile()}}' --list --unsorted

# Switch this user's setup (home-manager), no root
home: _selected
    #!/bin/sh
    # The local Neomoon goes into the lock file of a copy: overridden on this one, Nix warns at every
    # step that it does not save that
    set -eu
    copy=$(mktemp -d); trap 'rm -r "$copy"' EXIT
    cp -r --reflink=auto '{{dir}}/.' "$copy"; rm -rf "$copy/.git"
    {{ if profile =~ '^(desktop|framework)$' { nix + " flake lock \"path:$copy\" " + replace(override, "&", "\\&") + " 2> \"$copy/log\" || { cat \"$copy/log\" >&2; exit 1; }; rm \"$copy/log\"" } else { "" } }}
    {{nh}} home switch "path:$copy" -c {{profile}}

# Switch the NixOS system: shows what changes and asks first
system: _selected
    {{nh}} os switch '{{flake}}' -H {{profile}} --ask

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

# Build one of our own packages, e.g. `just build novamix`
build package:
    {{nix}} build --print-build-logs --out-link /tmp/dotfiles-{{package}} '{{flake}}#{{package}}'
    @echo /tmp/dotfiles-{{package}}

# Update the inputs, all of them or the ones named
update *inputs:
    {{nix}} flake update --refresh --flake '{{flake}}' {{inputs}}

# Evaluate every machine's setup without building; a warning fails it
check: (_eval "framework" override) (_eval "desktop" override) (_eval "work" "")

# Remove generations older than a week (the last three stay), then what nothing uses
clean:
    {{nh}} clean all --ask --keep 3 --keep-since 7d --no-gcroots --optimise

# Remember which machine this is
profile name:
    echo {{name}} > '{{dir}}/.selected-profile'

_selected:
    @[ -n '{{profile}}' ] || { echo "which machine is this? just profile framework (or desktop, work)" >&2; exit 1; }

_eval name override:
    @echo "checking {{name}}"
    @{{nix}} eval --raw --option abort-on-warn true --no-write-lock-file {{replace(override, "&", "\\&")}} '{{flake}}#homeConfigurations.{{name}}.activationPackage.drvPath' > /dev/null
