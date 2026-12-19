upgrade:
    nix flake update --refresh

# Pin the launcher (programs.neomoon) to its newest published commit; the next switch on each host applies it
bump-neomoon:
    nix flake update neomoon --flake path:{{justfile_directory()}}
    just -f {{justfile()}} check

news profile:
    home-manager news --refresh --flake path:{{justfile_directory()}}#{{profile}}

gc:
    home-manager expire-generations "-7 days"
    nix-store --gc
    nix-store --optimise

# Skips when the profile is already up to date; `force` always switches
switch profile force='':
    {{justfile_directory()}}/switch.sh {{profile}} {{force}}

# Pull the newest published commit whose cache CI is green and switch to it (downloads, no build)
switch-cached profile:
    {{justfile_directory()}}/switch-cached.sh {{profile}}

# Install a login-screen entry for a niri not managed here (modules.niri.package = null);
# needs sudo. bin: the niri binary to start, default the one on PATH.
install-niri-session bin=`command -v niri`:
    printf '[Desktop Entry]\nName=Niri\nComment=A scrollable-tiling Wayland compositor\nExec=%s --session\nType=Application\nDesktopNames=niri\n' '{{bin}}' \
        | sudo tee /usr/share/wayland-sessions/niri.desktop > /dev/null
    @echo "installed /usr/share/wayland-sessions/niri.desktop -> {{bin}} --session"

_no-profile:
    @echo "No profile has been selected."

# Evaluate home configurations without building; warnings fail the check.
check *profiles="framework work desktop":
    repo=$HOME/claude/.bare/neomoon.git; \
    for p in {{profiles}}; do \
        echo "checking $p"; \
        set --; \
        if [ "$p" = desktop ] && rev=$(git -C "$repo" rev-parse --verify -q main 2>/dev/null); then \
            set -- --override-input neomoon "git+file://$repo?ref=main&rev=$rev"; fi; \
        nix eval --raw --option abort-on-warn true --experimental-features 'nix-command flakes' "$@" \
            path:{{justfile_directory()}}#homeConfigurations.$p.activationPackage.drvPath > /dev/null || exit 1; \
    done
