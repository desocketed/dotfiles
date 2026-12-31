{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.modules.shell;

  # A frame of the Neomacs daemon (modules/apps/emacs); without one, a Neomacs of its own.
  editor = "neomacsclient -s neomacs -c -a neomacs-doom";

  aliases = {
    e = "neomacsclient -s neomacs -n -a neomacs-doom";
    tmp = "cd $(mktemp -d)";
    tree = "lt";
    watch = "watch -n 1";
    dud = "du -h -d1";
    sd = "sudo systemctl";
    sdu = "systemctl --user";
    j = "journalctl -u";
    ju = "journalctl --user -u";
    open = "xdg-open";
    play = "mpv --hwdec=autosafe";
    dl = "yt-dlp -f bestvideo+bestaudio";
    up = "$HOME/sh/update.sh";
    ipython3 = "ipython3 --no-confirm-exit";
  };

  # `nix# ripgrep jq` is a shell with these packages of nixpkgs, `run# cowsay hello` runs one of them.
  # Programs, as Nushell allows no # in the name of a command of its own
  hashCommand =
    name: command:
    pkgs.writeTextFile {
      name = "${name}-nixpkgs";
      destination = "/bin/${name}#";
      executable = true;
      text = ''
        #!${pkgs.runtimeShell}
        ${command}
      '';
    };
in
{
  options.modules.shell.enable = lib.mkEnableOption "shell (zsh/nushell) and gpg-agent config";

  config = lib.mkIf cfg.enable {
    # mpv resumes where it was quit
    xdg.configFile."mpv/mpv.conf".text = ''
      save-position-on-quit=yes
    '';

    home.packages = with pkgs; [
      zsh-vi-mode
      fd
      agkozak-zsh-prompt
      gcr_4
      nufmt
      (hashCommand "nix" ''exec nix shell "''${@/#/nixpkgs#}"'')
      (hashCommand "run" ''exec nix run "nixpkgs#''${1:?which package?}" -- "''${@:2}"'')
    ];

    programs.fzf.enable = true;
    # fzf 0.74's completion.nu still uses the positional `|spans|` completer that
    # Nushell 0.116 deprecates (a warning on every prompt); zsh keeps fzf, nu uses
    # its own fuzzy completion
    programs.fzf.enableNushellIntegration = false;

    programs.gpg.enable = true;
    services.gpg-agent = {
      enable = true;
      enableSshSupport = true;
      pinentry.package = pkgs.pinentry-gnome3;
      defaultCacheTtl = 60480000;
      maxCacheTtl = 60480000;
      defaultCacheTtlSsh = 60480000;
      maxCacheTtlSsh = 60480000;
      grabKeyboardAndMouse = true;
      extraConfig = ''
        allow-emacs-pinentry
        allow-loopback-pinentry
      '';
    };

    # Exported by hm-session-vars.sh, which zsh sources from .zshenv.
    home.sessionVariables = {
      EDITOR = editor;
      VISUAL = editor;
      TERM = "xterm";
      SSH_AGENT_PID = "";
      SSH_AUTH_SOCK = "$XDG_RUNTIME_DIR/gnupg/S.gpg-agent.ssh";

      # This fixes games taking a long time to launch with Steam. I
      # tried setting this to "1", but that didn't seem to work. Not
      # sure what other values are valid
      STEAMOS = "ANYTHING";
    };

    # Zsh
    programs.fzf.enableZshIntegration = true;
    services.gpg-agent.enableZshIntegration = true;
    programs.zsh = {
      enable = true;
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;
      history.save = 100000;
      history.size = 100000;
      history.share = true;
      shellAliases = aliases;
      initContent = ''
        alias cat=bat
        if [ -e ${config.home.homeDirectory}/.nix-profile/etc/profile.d/nix.sh ] ; then
          source ${config.home.homeDirectory}/.nix-profile/etc/profile.d/nix.sh
        fi

        export PATH="$PATH:$HOME/.local/bin";

        alias ..="cd .."
        alias ...="cd ../.."

        # Go to the project Emacs shows
        ecd() { local dir; dir=$(emacs-dir) && cd "$dir" }

        export PATH=$HOME/.cargo/bin:$PATH

        [[ -f "$HOME/.cargo/env" ]] \
          && source "$HOME/.cargo/env"

        bindkey "^[[1;5C" forward-word
        bindkey "^[[1;5D" backward-word

        source ${pkgs.zsh-vi-mode}/share/zsh-vi-mode/zsh-vi-mode.plugin.zsh
        source ${pkgs.agkozak-zsh-prompt}/share/zsh/site-functions/agkozak-zsh-prompt.plugin.zsh
      '';

      # 2026-01-27
      # warning: The default value of `programs.zsh.dotDir` will change in future versions.
      # You are currently using the legacy default (home directory) because `home.stateVersion` is less than "26.05".
      # To silence this warning and lock in the current behavior, set:
      #   programs.zsh.dotDir = config.home.homeDirectory;
      # To adopt the new behavior (XDG config directory), set:
      #   programs.zsh.dotDir = "${config.xdg.configHome}/zsh";
      dotDir = "${config.xdg.configHome}/zsh";
    };

    # Nushell
    services.gpg-agent.enableNushellIntegration = true;
    programs.nushell = {
      enable = true;
      # Keep the legacy default until home.stateVersion moves to 26.11
      loadSessionVariables = false;
      extraConfig = ''
        # ~/.local/bin holds neom; a shell started from the compositor does not inherit it
        $env.PATH = ($env.PATH | prepend [ "~/.local/bin" "~/.nix-profile/bin" "~/.cargo/bin" ])
        $env.DOTNET_CLI_TELEMETRY_OPTOUT = 1
        # Prompt: HH:MM:SS then the directory on the left, nothing on the right
        $env.PROMPT_COMMAND = {||
          let dir = (pwd | str replace $nu.home-dir "~")
          $"(ansi dark_gray)(date now | format date '%H:%M:%S')(ansi reset) (ansi green_bold)($dir)(ansi reset)"
        }
        $env.PROMPT_COMMAND_RIGHT = ""
        # Go to the project Emacs shows
        def --env ecd [] { cd (emacs-dir | str trim) }
      '';

      settings = {
        show_banner = false;
        # Kitty keyboard protocol: tells apart keys like S-RET and C-i
        use_kitty_protocol = true;
        keybindings = [
          {
            name = "newline_shift_enter";
            modifier = "shift";
            keycode = "enter";
            mode = [
              "emacs"
              "vi_insert"
            ];
            event = {
              edit = "insertnewline";
            };
          }
          # Setting keybindings replaces Nushell's defaults, Tab included, so
          # restate Tab: open the completion menu, or step through it
          {
            name = "completion_menu";
            modifier = "none";
            keycode = "tab";
            mode = [
              "emacs"
              "vi_insert"
            ];
            event = {
              until = [
                {
                  send = "menu";
                  name = "completion_menu";
                }
                { send = "menunext"; }
                { edit = "complete"; }
              ];
            };
          }
        ];
        table.mode = "light";
        completions.algorithm = "fuzzy";
        # Waits for the edit (C-x # in Emacs), so Nushell reads the buffer back;
        # -n returned at once and the edit was lost
        buffer_editor = [
          "neomacsclient"
          "-s"
          "neomacs"
          "-r"
          "-a"
          "neomacs-doom"
        ];
        completions.external = {
          enable = true;
        };
      };
    };

    # just 1.60 ships completions that take `just -f ~/...` over and pass the ~ on as it is. Hidden
    # here, not in config.nu: Nushell loads the packages' completions after that
    xdg.configFile."nushell/autoload/just.nu".text = ''
      hide just
    '';

    programs.bat = {
      enable = true;
      # Languages bat lacks
      syntaxes = {
        nushell.src = ./bat/Nushell.sublime-syntax;
        kdl.src = ./bat/KDL.sublime-syntax;
        just.src = ./bat/Just.sublime-syntax;
      };
      # bat itself takes a justfile for a Makefile
      config.map-syntax = [
        "justfile:Just"
        ".justfile:Just"
        "*.justfile:Just"
      ];
    };

    programs.eza = {
      enable = true;
      icons = "auto";
    };
    programs.zoxide = {
      enable = true;
      enableNushellIntegration = true;
    };
  };
}
