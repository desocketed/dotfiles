# dotfiles

NixOS and home-manager setups of three machines. `just` alone lists the recipes; the `justfile` says what each does.

## Layout

- `flake.nix`: the inputs, our packages, and one `homeConfigurations` and `nixosConfigurations` entry per profile.
- Profiles: `rivettop` (laptop), `bolttop` (desktop), `bolttop-rescue` (the desktop's second disk, the same home profile) and
  `work` (not NixOS, home-manager only). `.selected-profile` says which one a machine is.
- `hosts/<name>.nix`: a machine's home profile. `hosts/common.nix` is in all of them, `hosts/laptop.nix` in rivettop and work.
- `hosts/<name>-nixos/`: its NixOS side, on `hosts/nixos-common.nix`. `INSTALL.md` and `REINSTALL.md` there are for reinstalls.
- `modules/{apps,desktop,dotfiles,shell,wm}`: home-manager modules, options under `modules.*`. A new one goes into its folder's
  `default.nix`.
- `pkgs/`: our own packages, each also in `packages` of `flake.nix`.
- `local.nix` (in `hosts/` and `hosts/*-nixos/`) is gitignored: user names, serials, keys. Never commit or quote it;
  `local.nix.example` shows its form.

## Changing it

- A setting goes into a module or a host file, never into a script or a manual step.
- Look at `git status` first: leave changes that are not yours, and commit only your own files.
- Doom's and niri's files are linked into this checkout, so an edit there applies without a rebuild.
- Format Nix with `nixfmt`. Commit messages are `<area or host>: <what is so now>`.

## Checking a change

- `just check` evaluates every machine's profile without building; a warning fails it. It does not cover the NixOS systems.
- `just build <package>` builds one of our packages.

## The user runs these on the host

- `just home`: this user's setup. On bolttop and rivettop it takes Neomoon from the local repository's `main`, on bolttop
  Neomacs from its checkout too.
- `just system`: NixOS. It shows the changes and asks first.
- `just ready` on bolttop, after both: builds rivettop's profiles too, with stubs for its `local.nix`, and leaves a mark with
  the commits. `just take` on rivettop: fetches the mark and the builds from bolttop, shows what is new, asks, and switches
  home and system to it. Nothing goes over GitHub. A checkout with commits of its own is refused: `just sync` first. Both are
  `hosts/ready.nu`, tested by `nu hosts/ready-test.nu`.
- `just sync`: takes in what others pushed, rebases and pushes.
- `just update [<input>]`: moves the inputs. `just changes`, `just generations` and `just clean`: what the last system switch
  changed, how each generation did, and removing old ones.
