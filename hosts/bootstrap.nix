# The smallest home a tty can work in, for the first login of a NixOS host
# (./nixos-first-home.nix), which then applies the host's real one over it. It belongs to no host:
# no local.nix, and the user is whoever builds it (`nix build --impure`). Everything is in
# cache.nixos.org, and the builds left over are home-manager's own few files.
{ modulesPath, pkgs, ... }:
{
  # Its whole locale archive is 220 MB, and the system has the locales the tty uses
  disabledModules = [ "${modulesPath}/config/i18n.nix" ];

  home = {
    username = builtins.getEnv "USER";
    homeDirectory = builtins.getEnv "HOME";
    stateVersion = "24.05";
    packages = [
      # Not pkgs.git, which brings Perl and Python
      pkgs.gitMinimal
      pkgs.just
      pkgs.vim
    ];
    sessionVariables.EDITOR = "vim";
    # Tells this home from a real one, whose activation removes the link
    file.".dotfiles-bootstrap".text = "";
  };

  # Nushell writes these two itself when they are missing, and the real home's activation then
  # refuses to replace the files: as links of this generation they are replaced
  programs.nushell = {
    enable = true;
    settings.show_banner = false;
    loadSessionVariables = true;
    extraEnv = "# The bootstrap home (hosts/bootstrap.nix)";
  };

  # What home-manager brings by default and a tty does not need
  news.display = "silent";
  manual.manpages.enable = false;
  programs.man.enable = false;
  systemd.user.enable = false;
  xdg.mime.enable = false;
}
