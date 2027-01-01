# Fixed entries in Lutris for Battle.net, World of Warcraft and Guild Wars 2, with their Proton pinned by flake.lock
# (the user, 2026-12-31, the first two copied from the entries they made in the GUI). Only how the game is run is
# declared: its files, prefix, add-ons and settings are not touched, and entries made in Lutris stay beside these, on
# the same files. A game is installed by hand, into its prefix.
# Lutris replaces a game's file when its settings are saved in the GUI: that holds until the next switch.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.lutris;
  yaml = pkgs.formats.yaml { };
  folder = "${config.home.homeDirectory}/Games";

  # The name Lutris and Steam show for it, the folder's in compatibilitytools.d
  proton = "proton-wineland-nix";

  # The user's choice (2026-12-31): newer than nixpkgs has it, until nixpkgs has caught up
  wineland =
    let
      packaged = pkgs.proton-wineland-wow64-bin;
      version = "11.0-20261231";
      build = "proton-wineland-${version}-x86_64_wow64";
    in
    if lib.versionAtLeast packaged.version version then
      packaged
    else
      packaged.overrideAttrs {
        inherit version;
        toolName = build;
        src = pkgs.fetchzip {
          url = "https://github.com/nanomatters/proton-salkim/releases/download/wineland-${version}/${build}.tar.xz";
          hash = "sha256-nmVpmex/zSuM3PBhoCBxPrjR01DcHgQQ+/fGSdAM2ms=";
        };
      };

  # What is started by Battle.net, in its prefix
  battlenet = exe: {
    prefix = "${folder}/battlenet";
    exe = "Program Files (x86)/Battle.net/${exe}";
    # Helpers that outlive the game: Lutris does not wait for them
    system.exclude_processes = ''Agent.exe "Battle.net Helper.exe"'';
    wine.overrides.locationapi = "d";
  };

  # Lutris finds a game by its row in the database; the row names the file of its settings
  games = {
    battlenet-nix = battlenet "Battle.net Launcher.exe" // {
      name = "Battle.net (Nix)";
      slug = "battlenet";
      year = 1996;
      wayland = "";
    };
    world-of-warcraft-forever-nix = battlenet "Battle.net.exe" // {
      name = "World of Warcraft: Forever (Nix)";
      slug = "world-of-warcraft-forever";
      year = 2026;
      args = ''--exec="launch WoWF"'';
      wayland = "1";
    };
    guild-wars-2-nix = {
      name = "Guild Wars 2 (Nix)";
      slug = "guild-wars-2";
      year = 2012;
      prefix = "${folder}/guild-wars-2";
      exe = "Program Files/Guild Wars 2/Gw2-64.exe";
      args = "-maploadinfo"; # the load percentage and time on loading screens (the user, 2027-01-01)
      wayland = ""; # not tried with it yet
    };
  };

  # Lutris's site has this cover in WebP only, which Lutris as nixpkgs packages it cannot show
  cover =
    pkgs.runCommand "world-of-warcraft-forever.jpg" { nativeBuildInputs = [ pkgs.imagemagick ]; }
      ''
        magick ${
          pkgs.fetchurl {
            url = "https://lutris.net/media/igdb/world-of-warcraf-forever-cover.webp";
            sha256 = "1a87698449900ab9bcf5a772e05180b30cdc3b510c2b6d8e8d438c237b8a41a9";
          }
        } -quality 92 $out
      '';

  settings = game: {
    inherit (game) name slug year;
    game_slug = game.slug;
    version = "Nix";
    game = {
      inherit (game) prefix;
      arch = "win64";
      exe = "drive_c/${game.exe}";
    }
    // lib.optionalAttrs (game ? args) { inherit (game) args; };
    system = {
      env = {
        DXVK_HUD = "compiler";
        DXVK_STATE_CACHE_PATH = game.prefix;
        PROTON_ENABLE_WAYLAND = game.wayland;
        PROTON_USE_WOW64 = "1";
        STAGING_SHARED_MEMORY = "1";
        __GL_SHADER_DISK_CACHE = "1";
        __GL_SHADER_DISK_CACHE_PATH = game.prefix;
        __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
      };
    }
    // game.system or { };
    wine = {
      version = proton;
      battleye = false;
      eac = false;
      fsr = false;
    }
    // game.wine or { };
  };

  text = s: "'${lib.replaceStrings [ "'" ] [ "''" ] s}'";
  rows = pkgs.writeText "lutris-games.sql" (
    lib.concatStrings (
      lib.mapAttrsToList (file: game: ''
        INSERT INTO games (name, slug, configpath, installed, installed_at)
          SELECT ${text game.name}, ${text game.slug}, ${text file}, 1, strftime('%s', 'now')
          WHERE NOT EXISTS (SELECT 1 FROM games WHERE configpath = ${text file});
        UPDATE games SET name = ${text game.name}, slug = ${text game.slug}, runner = 'wine', platform = 'Windows',
          year = ${toString game.year}, directory = ${text game.prefix}, installed = 1
          WHERE configpath = ${text file};
      '') games
    )
  );
in
{
  options.modules.lutris.enable = lib.mkEnableOption "fixed Lutris entries for Battle.net, World of Warcraft and Guild Wars 2";

  config = lib.mkIf cfg.enable {
    xdg.dataFile."Steam/compatibilitytools.d/${proton}".source = wineland.steamcompattool;
    # By the game's slug, so the user's own entry shows it too
    xdg.dataFile."lutris/coverart/${games.world-of-warcraft-forever-nix.slug}.jpg" = {
      source = cover;
      force = true; # in the place of the one that Lutris downloaded
    };

    xdg.configFile = lib.mapAttrs' (
      file: game:
      lib.nameValuePair "lutris/games/${file}.yml" {
        source = yaml.generate "${file}.yml" (settings game);
        force = true; # what the GUI saved in its place goes
      }
    ) games;

    # Without a database Lutris has never run here: the rows come with the switch after its first start.
    # A failure (Lutris is writing) never stops the switch
    home.activation.lutrisGames = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      lutrisDb=${lib.escapeShellArg "${config.xdg.dataHome}/lutris/pga.db"}
      if [ -e "$lutrisDb" ]; then
        run ${lib.getExe pkgs.sqlite} -bail -cmd '.timeout 5000' "$lutrisDb" 'BEGIN;' '.read ${rows}' 'COMMIT;' ||
          warnEcho "Lutris's list of games was not changed: close Lutris and switch again"
      fi
    '';
  };
}
