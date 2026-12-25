{
  pkgs,
  config,
  neomoon,
  lib,
  ...
}:
let
  cfg = config.modules.neomoon-remote;

  # Neomacs, the build the desktop runs (modules.emacs.neomacs.package): the
  # new client's wisps need it.
  emacs = lib.getExe config.modules.emacs.neomacs.package;
  # `neomoon-remote --plain` runs this instead, when Neomacs is not at hand.
  plain = lib.getExe pkgs.emacs-pgtk;

  # The tunnel: Emacs runs Neomoon's own iroh client (the one the APK ships)
  # and keeps it up (nm-boot.el); it mirrors the gateway host's node on a
  # loopback port. The iroh connection is the login: the gateway host allows
  # this machine's node id. The key and the host's ticket live in the init
  # directory's nm-remote/iroh/, never in the Nix configuration.
  # `neomoon-remote setup` moves the key and ticket of the old dumbpipe unit
  # (~/.config/neomoon-remote/{secret,ticket}) there once: same node id.
  iroh = neomoon.packages.${pkgs.stdenv.hostPlatform.system}.neomoon-iroh;
  boot = neomoon.packages.${pkgs.stdenv.hostPlatform.system}.neomoon-remote-boot;

  # Its own init directory, apart from Doom: init.el holds the gateway's
  # bootstrap block, which fetches Neomoon's Elisp from the gateway at every
  # start. Over the tunnel `neomoon-remote setup` writes it; otherwise the
  # pairing line does.
  launcher = pkgs.writeShellScriptBin "neomoon-remote" ''
    dir="''${XDG_DATA_HOME:-$HOME/.local/share}/neomoon-remote"
    mkdir -p "$dir"
    touch "$dir/init.el"
    emacs=${emacs}
    if [ "''${1:-}" = --plain ]; then
      emacs=${plain}
      shift
    fi
    ${
      if cfg.tunnel.enable then
        ''
          export PATH=${iroh}/bin:$PATH
          export EMACSLOADPATH=${boot}/share/emacs/site-lisp:''${EMACSLOADPATH:-}
          if [ "''${1:-}" = node ]; then
            cd "$dir/nm-remote/iroh" && exec neomoon-iroh id
          fi
          if [ "''${1:-}" = setup ]; then
            conf="''${XDG_CONFIG_HOME:-$HOME/.config}/neomoon-remote"
            exec "$emacs" --init-directory="$dir" --eval "(progn (require 'nm-boot) (neomoon-boot-tunnel-adopt \"$conf/secret\" \"$conf/ticket\" \"''${2:-laptop}\"))"
          fi
          exec "$emacs" --init-directory="$dir" "$@"
        ''
      else
        ''
          if [ "''${1:-}" = pair ]; then
            # The line copied from the gateway's pairing page
            line=$(mktemp --suffix=.el)
            trap 'rm -f "$line"' EXIT
            ${pkgs.wl-clipboard}/bin/wl-paste --no-newline >"$line"
            grep -q 'homun begin' "$line" || { echo "clipboard holds no Neomoon pairing line" >&2; exit 1; }
            "$emacs" --init-directory="$dir" --load "$line"
          elif grep -q '^(setq homun-conf' "$dir/init.el"; then
            exec "$emacs" --init-directory="$dir" "$@"
          else
            echo "not paired: copy the pairing line, then run neomoon-remote pair" >&2
            exit 1
          fi
        ''
    }
  '';
in
{
  options.modules.neomoon-remote = {
    enable = lib.mkEnableOption "the Neomoon remote client: GNU Emacs on the Neomoon gateway (neomoon-remote pair)";
    tunnel = {
      enable = lib.mkEnableOption ''
        reaching the gateway over iroh instead of pairing over a shared
        network: Emacs runs Neomoon's iroh client with this machine's own key
        (`neomoon-remote setup` once, from ~/.config/neomoon-remote/{secret,ticket}).
        `neomoon-remote node` prints the node id the gateway host has to allow'';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ launcher ];
    xdg.desktopEntries.neomoon-remote = {
      name = "Neomoon (remote)";
      genericName = "Text Editor";
      exec = "neomoon-remote";
      icon = "emacs";
      categories = [
        "Development"
        "TextEditor"
      ];
    };
  };
}
