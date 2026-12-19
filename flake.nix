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
      url = "github:dsktd/neomacs/ee54f38c10";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    # Desktop niri follows upstream main instead of the nixpkgs release
    niri = {
      url = "github:niri-wm/niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The launcher every host runs: `just bump-neomoon` moves it to the newest published commit; a host
    # the desktop runs the local repository's main instead (switch.sh overrides this input)
    neomoon = {
      url = "github:dsktd/neomoon";
      inputs.nixpkgs.follows = "nixpkgs";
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
              neomoon
              qmk_firmware
              ;
          };
          modules = [
            ./hosts/common.nix
            hostFile
          ];
        };
    in
    {
      packages.${system} = {
        moonlander-firmware = pkgs.callPackage ./pkgs/moonlander-firmware.nix {
          qmkSrc = inputs.qmk_firmware;
        };
        focus-hold = pkgs.callPackage ./pkgs/focus-hold {
          craneLib = inputs.crane.mkLib pkgs;
        };
        mpris-ha = pkgs.callPackage ./pkgs/mpris-ha {
          craneLib = inputs.crane.mkLib pkgs;
        };
        dms-bar-autohide = pkgs.callPackage ./pkgs/dms-bar-autohide {
          craneLib = inputs.crane.mkLib pkgs;
        };
      };

      # No installed niri file may start the unwrapped binary (work host only:
      # the others bring their own niri).
      checks.${system}.niri-work = inputs.self.homeConfigurations.work.config.modules.niri.check;

      homeConfigurations = {
        "framework" = mkHost ./hosts/framework.nix;
        "work" = mkHost ./hosts/work.nix;
        "desktop" = mkHost ./hosts/desktop.nix;
      };
    };
}
