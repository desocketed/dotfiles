# Neomacs with Doom

`modules.emacs.enable` installs Neomacs, `neomacs-doom` (Neomacs running the Doom config in
`modules.emacs.doomDir`; `neomacs-doom sync` installs its packages) and the `neomacs` user service
that `neomacsclient -s neomacs` connects to.

## Leftovers of GNU Emacs on a machine set up before

GNU Emacs is no longer installed, and its Doom's packages and build output are not used any more:
`~/.local/share/doom/local/` and `~/.local/share/doom/synced` can be deleted. Nothing deletes them
for you. Neomacs's own are in `~/.local/share/neomacs-doom/`.
