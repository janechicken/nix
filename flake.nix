{
  description = "janes nix configs";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    # Tracked separately from `nixpkgs` so `nix flake update nixpkgs-t3code`
    # bumps T3 Code without moving the main pin (and rebuilding linux-mahua /
    # mesa-mahua). See overlays/t3code.nix.
    nixpkgs-t3code.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    firefox-addons = {
      url = "gitlab:rycee/nur-expressions?dir=pkgs/firefox-addons";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixcord = {
      url = "github:FlameFlag/nixcord";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-alien = {
      url = "github:thiagokokada/nix-alien";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixwrap.url = "github:rti/nixwrap";
    renix.url = "github:ironfisto/renix?dir=main";
    pi-nix = {
      url = "github:lukasl-dev/pi.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      home-manager,
      firefox-addons,
      nixcord,
      disko,
      nix-alien,
      sops-nix,
      nixwrap,
      pi-nix,
      ...
    }:
    let
      overlayFiles = import ./overlays/default.nix;
      overlay = nixpkgs.lib.composeManyExtensions (
        (map import overlayFiles) ++ [ (import ./overlays/t3code.nix { inherit inputs; }) ]
      );
      # For home-manager, pkgs must already have the overlay applied
      # pkgs with the overlay pre-applied, per system. NixOS configs apply the
      # overlay via nixpkgs.overlays; home-manager needs it baked into pkgs.
      pkgsFor = system: nixpkgs.legacyPackages.${system}.extend overlay;
      mkNixos =
        system: host:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            ./hosts/${host}/configuration.nix
            { nixpkgs.overlays = [ overlay ]; }
          ];
        };
      mkHome =
        system: host:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          extraSpecialArgs = { inherit inputs; };
          modules = [ ./hosts/${host}/home.nix ];
        };
    in
    {
      # nh os switch .
      nixosConfigurations = {
        jane-pc = mkNixos "x86_64-linux" "jane-pc";
        # Snapdragon X2 Plus (Mahua / X2P-42-100) — Lenovo Yoga Slim 7 14Q8Y11
        yogabook = mkNixos "aarch64-linux" "yogabook";
      };

      # nh home switch .
      homeConfigurations = {
        "jane@jane-pc" = mkHome "x86_64-linux" "jane-pc";
        "jane@yogabook" = mkHome "aarch64-linux" "yogabook";
      };
    };
}
