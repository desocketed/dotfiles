{
  description = "personal dotfiles";

  inputs = {
    crane.url = "github:ipetkov/crane";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # niri 26.12 and wtype 0.5, from nixpkgs master; drop this once nixos-unstable has niri >= 26.12
    nixpkgs-niri.url = "github:nixos/nixpkgs/b3e6624abfeb3d70eedc1e331b1d35842e24246e";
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
      url = "git+https://github.com/doomemacs/core?shallow=1&submodules=1";
      flake = false;
    };
    nixgl = {
      url = "github:nix-community/nixGL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Only the firmware build (`just build moonlander-firmware`) fetches this; the profiles fetch their
    # one file of the same rev (pkgs/moonlander-keyboard-json.nix, whose hash goes with the rev)
    qmk_firmware = {
      url = "git+https://github.com/qmk/qmk_firmware?rev=8252b6309752f0be6882c387e15989ba51323d8f&shallow=1&submodules=1";
      flake = false;
    };
    # Own nixpkgs: following ours rebuilt DMS (and its deps) on every nixpkgs bump
    dms.url = "github:AvengeMedia/DankMaterialShell";
    # Tally's fork (local patches: 40 shader uniform slots, GC fixes), pinned to
    # the desktop's build; every bump is a Rust build, cached by CI
    neomacs = {
      url = "github:dsktd/neomacs/4abd3115251b4d7c845093f4be621fb1d3de008f";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    # Only a file of it: the speaker correction of the Framework 13 (modules/apps/audio)
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      flake = false;
    };
    # The launcher every host runs: `just update neomoon` moves it to the newest published commit; the
    # bolttop and rivettop run the local repository's main instead (the justfile overrides this input)
    neomoon = {
      url = "github:dsktd/neomoon";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The NixOS installs (hosts/*-nixos): declarative partitioning, and the desktop's Secure Boot
    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The desktop's main install: what of its root outlasts a boot
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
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
              nixgl
              nixos-hardware
              nixpkgs-niri
              neomoon
              zen-browser
              ;
          };
          modules = [
            ./hosts/common.nix
            hostFile
          ];
        };

      # Root's builds (`just system`) fetch what the other machines have built, as the home setup's do
      # (hosts/neomoon-hosts.nix). A Neomoon pin from before the module leaves it out
      fromOtherHosts =
        self:
        nixpkgs.lib.optional (inputs.neomoon ? nixosModules) (
          { lib, options, ... }:
          {
            imports = [ inputs.neomoon.nixosModules.default ];
            programs.neomoon.hosts = import ./hosts/neomoon-hosts.nix { inherit lib options self; };
          }
        );

      mkBolttop =
        install:
        nixpkgs.lib.nixosSystem {
          specialArgs = { inherit (inputs) self; };
          modules = [
            inputs.disko.nixosModules.disko
            inputs.impermanence.nixosModules.impermanence
            inputs.lanzaboote.nixosModules.lanzaboote
            ./hosts/bolttop-nixos
            { host = { inherit install; }; }
          ]
          ++ fromOtherHosts "bolttop";
        };
    in
    {
      # Our own packages, each to build alone (`just build novamix`)
      packages.${system} =
        let
          craneLib = inputs.crane.mkLib pkgs;
        in
        {
          dms-bar-autohide = pkgs.callPackage ./pkgs/dms-bar-autohide { inherit craneLib; };
          generations-report = pkgs.callPackage ./pkgs/generations-report { };
          focus-hold = pkgs.callPackage ./pkgs/focus-hold { inherit craneLib; };
          moonlander-cheatsheet = pkgs.callPackage ./pkgs/moonlander-cheatsheet { };
          moonlander-firmware = pkgs.callPackage ./pkgs/moonlander-firmware.nix {
            qmkSrc = inputs.qmk_firmware;
          };
          moonlander-leds = pkgs.callPackage ./pkgs/moonlander-leds { inherit craneLib; };
          mpris-ha = pkgs.callPackage ./pkgs/mpris-ha { inherit craneLib; };
          niri-autoselect-portal = pkgs.callPackage ./pkgs/niri-autoselect-portal { };
          novamix = pkgs.callPackage ./pkgs/novamix { inherit craneLib; };
        };

      checks.${system} = {
        # No installed niri file may start the unwrapped binary (work host only:
        # the others bring their own niri).
        niri-work = inputs.self.homeConfigurations.work.config.modules.niri.check;
        # A generation that does not start is skipped, in a test machine
        boot-proof = pkgs.testers.runNixOSTest (
          import ./hosts/boot-proof-test.nix { inherit (inputs) self; }
        );
      };

      # The rescue system of a USB stick (hosts/rescue)
      nixosConfigurations.rescue = nixpkgs.lib.nixosSystem {
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/rescue
        ];
      };

      # The NixOS side of the hosts that run NixOS (`just system`)
      # A stick that lets another machine set up the one it is booted on (hosts/installer)
      nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/installer
        ];
      };
      nixosConfigurations.rivettop = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit (inputs) self; };
        modules = [
          # Only for reinstalls: hosts/rivettop-nixos/disk.nix turns its config off
          inputs.disko.nixosModules.disko
          inputs.impermanence.nixosModules.impermanence
          ./hosts/rivettop-nixos
          # What the community found this model needs: panel self-refresh off (it hangs), the fingerprint
          # reader, the light sensor, Framework's own tool
          "${inputs.nixos-hardware}/framework/13-inch/7040-amd"
        ]
        ++ fromOtherHosts "rivettop";
      };

      # One host, two bootable systems, each on its own disk (hosts/bolttop-nixos): the main one, and
      # the same one with the recovery tools on the machine's second disk
      nixosConfigurations.bolttop = mkBolttop "main";
      nixosConfigurations.bolttop-rescue = mkBolttop "rescue";

      homeConfigurations = {
        "rivettop" = mkHost ./hosts/rivettop.nix;
        "work" = mkHost ./hosts/work.nix;
        "bolttop" = mkHost ./hosts/bolttop.nix;
        # The same profile under the rescue install's name: `just system` and `just home` go by one
        # name (.selected-profile), and on that disk it must never be the main system's
        "bolttop-rescue" = mkHost ./hosts/bolttop.nix;
        # What a host's first login applies before its own profile, so the tty works at once
        "bootstrap" = home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          modules = [ ./hosts/bootstrap.nix ];
        };
      };
    };
}
