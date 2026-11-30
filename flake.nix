{
  description = "A validated homelab inventory in JSON: hosts, sites, networks, services and contracts, with derived relations, known_hosts, a JSON Schema and a lab map";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      example = ./examples/inventory.json;
      inventoryTests = import ./tests/inventory.nix { inherit lib; };
    in
    {
      lib = {
        # The validator and its derived view - see lib/inventory.nix for the
        # arguments.
        mkInventory = args: import ./lib/inventory.nix ({ inherit lib; } // args);
        # What the inventory's services run, read from the configurations.
        mkSoftware = args: import ./lib/software.nix ({ inherit lib; } // args);
        # Field types for extraSpec.
        types = import ./lib/types.nix;
      };

      packages = forSystems (pkgs: {
        inventory-collect = pkgs.callPackage ./collect/package.nix { };
        lab-map = pkgs.callPackage ./lab-map/package.nix { };
      });

      checks = forSystems (
        pkgs:
        let
          own = pkgs.callPackage ./collect/package.nix { };
        in
        {
          # The validator: errors and derived values of good and broken
          # inventories, the example among them.
          inventory-tests =
            if inventoryTests.failures == [ ] then
              pkgs.runCommand "inventory-tests-pass" { } "touch $out"
            else
              throw "inventory tests failed (${toString (builtins.length inventoryTests.failures)} of ${toString inventoryTests.count}):\n${builtins.concatStringsSep "\n" inventoryTests.failures}";
          inventory-collect = import ./tests/inventory-collect.nix {
            inherit pkgs example;
            inventoryCollect = own;
          };
          lab-map = import ./tests/lab-map.nix {
            inherit pkgs example;
            labMap = pkgs.callPackage ./lab-map/package.nix { };
          };
        }
      );

      formatter = forSystems (pkgs: pkgs.nixfmt-tree);
    };
}
