# dotfiles

NixOS and home-manager setups, run with `just` (`just` alone lists the recipes).

Renamed: the profiles `framework`, `desktop` and `desktop-rescue` are now `rivettop`, `bolttop` and `bolttop-rescue` (`work` keeps its name), so set yours once with `just profile <name>`, move your `local.nix` to `hosts/<name>-nixos/` (`bolttop-nixos` for both bolttop installs) and write `desktop.threads` as `bolttop.threads`.
