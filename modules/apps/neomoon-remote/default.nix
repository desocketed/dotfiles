{
  pkgs,
  config,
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

  # The tunnel: dumbpipe mirrors the gateway host's iroh node on a loopback
  # port, as plain HTTP (the encryption is iroh's). The iroh connection is the
  # login: the gateway host accepts this machine's node id and no other, so
  # there is no pairing and no device key. Both files stay on this machine,
  # never in the Nix configuration:
  #   secret  this machine's iroh key (made here, 0600; it never leaves)
  #   ticket  where the gateway host's node is (from its neomoon-iroh service)
  conf = ''"''${XDG_CONFIG_HOME:-$HOME/.config}/neomoon-remote"'';
  url = "http://127.0.0.1:${toString cfg.tunnel.port}/";

  # Makes the key when there is none and prints its node id: the Ed25519 public
  # key of the secret, which the gateway host puts on its allowlist.
  node = pkgs.writeShellScript "neomoon-node" ''
    set -eu
    umask 077
    dir=${conf}
    mkdir -p "$dir"
    [ -s "$dir/secret" ] || ${lib.getExe pkgs.openssl} rand -hex 32 >"$dir/secret"
    { printf 302E020100300506032B657004220420; tr -d '\n' <"$dir/secret" | tr a-f A-F; } |
      ${pkgs.coreutils}/bin/basenc --base16 -d |
      ${lib.getExe pkgs.openssl} pkey -inform DER -pubout -outform DER |
      tail -c 32 | ${pkgs.coreutils}/bin/basenc --base16 -w0 | tr A-F a-f
    echo
  '';
  tunnel = pkgs.writeShellScript "neomoon-tunnel" ''
    set -eu
    dir=${conf}
    ${node} >/dev/null
    IROH_SECRET=$(cat "$dir/secret")
    export IROH_SECRET
    exec ${lib.getExe pkgs.dumbpipe} connect-tcp --addr 127.0.0.1:${toString cfg.tunnel.port} "$(cat "$dir/ticket")"
  '';

  # Its own init directory, apart from Doom: init.el holds the gateway's
  # bootstrap block, which fetches Neomoon's Elisp from the gateway at every
  # start. Over the tunnel the gateway serves the whole init.el; otherwise the
  # pairing line writes it.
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
          if [ "''${1:-}" = node ]; then
            exec ${node}
          fi
          if ! grep -qF '(setq nm-boot-conf '"'"'(:url "${url}"' "$dir/init.el"; then
            new=$(mktemp -p "$dir")
            if ${lib.getExe pkgs.curl} -fsS --max-time 60 -o "$new" ${url}client/boot; then
              mv "$new" "$dir/init.el"
            else
              rm -f "$new"
              echo "no answer from the gateway over the tunnel (systemctl --user status neomoon-tunnel)." >&2
              echo "The gateway host must allow this machine's node id:" >&2
              ${node} >&2
              exit 1
            fi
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
        network: a user service runs dumbpipe with this machine's own key
        against the ticket in ~/.config/neomoon-remote/ticket (from the gateway
        host's neomoon-iroh service). `neomoon-remote node` prints the node id
        the gateway host has to allow'';
      port = lib.mkOption {
        type = lib.types.port;
        default = 18443;
        description = "Loopback port the tunnel listens on.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ launcher ];
    systemd.user.services.neomoon-tunnel = lib.mkIf cfg.tunnel.enable {
      Unit = {
        Description = "iroh tunnel to the Neomoon gateway";
        ConditionPathExists = "%E/neomoon-remote/ticket";
      };
      Service = {
        ExecStart = tunnel;
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };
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
