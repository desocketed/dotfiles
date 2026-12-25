{
  description = "personal dotfiles";

  inputs = {
    crane.url = "github:ipetkov/crane";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    emacs-overlay = {
      url = "github:nix-community/emacs-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    doomemacs = {
      url = "git+https://github.com/doomemacs/core?submodules=1";
      flake = false;
    };
    nixgl = {
      url = "github:nix-community/nixGL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    qmk_firmware = {
      url = "git+https://github.com/qmk/qmk_firmware?rev=8252b6309752f0be6882c387e15989ba51323d8f&submodules=1";
      flake = false;
    };
    # Own nixpkgs: following ours rebuilt DMS (and its deps) on every nixpkgs bump
    dms.url = "github:AvengeMedia/DankMaterialShell";
    # Tally's fork (local patches: 40 shader uniform slots, GC fixes), pinned to
    # the desktop's build; every bump is a Rust build, cached by CI
    neomacs = {
      url = "github:dsktd/neomacs/184f11ffd04d96d36cdfa3114785cb23eb7df81d";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    # Only a file of it: the speaker correction of the Framework 13 (modules/apps/audio)
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      flake = false;
    };
    # Desktop niri follows upstream main instead of the nixpkgs release
    niri = {
      url = "github:niri-wm/niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The launcher every host runs: `just update neomoon` moves it to the newest published commit; the
    # desktop and the framework run the local repository's main instead (the justfile overrides this input)
    neomoon = {
      url = "github:dsktd/neomoon";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Zen is not in nixpkgs: the community flake repackages the upstream release binaries
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
  };

  outputs =
    {
      nixpkgs,
      nur,
      home-manager,
      emacs-overlay,
      doomemacs,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      mkHost =
        hostFile:
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          extraSpecialArgs = {
            inherit
              nixpkgs
              nur
              emacs-overlay
              doomemacs
              ;
            inherit (inputs)
              crane
              dms
              neomacs
              niri
              nixgl
              nixos-hardware
              neomoon
              qmk_firmware
              zen-browser
              ;
          };
          modules = [
            ./hosts/common.nix
            hostFile
          ];
        };
    in
    {
      # Our own packages, each to build alone (`just build novamix`)
      packages.${system} =
        let
          craneLib = inputs.crane.mkLib pkgs;
          qmkSrc = inputs.qmk_firmware;
        in
        {
          dms-bar-autohide = pkgs.callPackage ./pkgs/dms-bar-autohide { inherit craneLib; };
          focus-hold = pkgs.callPackage ./pkgs/focus-hold { inherit craneLib; };
          moonlander-cheatsheet = pkgs.callPackage ./pkgs/moonlander-cheatsheet { inherit qmkSrc; };
          moonlander-firmware = pkgs.callPackage ./pkgs/moonlander-firmware.nix { inherit qmkSrc; };
          moonlander-leds = pkgs.callPackage ./pkgs/moonlander-leds { inherit craneLib qmkSrc; };
          mpris-ha = pkgs.callPackage ./pkgs/mpris-ha { inherit craneLib; };
          niri-autoselect-portal = pkgs.callPackage ./pkgs/niri-autoselect-portal { };
          novamix = pkgs.callPackage ./pkgs/novamix { inherit craneLib; };
        };

      # No installed niri file may start the unwrapped binary (work host only:
      # the others bring their own niri).
      checks.${system}.niri-work = inputs.self.homeConfigurations.work.config.modules.niri.check;

      # The NixOS side of the hosts that run NixOS (`just system`)
      nixosConfigurations.framework = nixpkgs.lib.nixosSystem {
        modules = [ ./hosts/framework-nixos ];
      };

      homeConfigurations = {
        "framework" = mkHost ./hosts/framework.nix;
        "work" = mkHost ./hosts/work.nix;
        "desktop" = mkHost ./hosts/desktop.nix;
      };
    };
}
