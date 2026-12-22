{
  description = "A NixOS flake for the demo.peer.observer infrastructure definition.";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-26.11";
    infra-library = {
      url = "github:peer-observer/infra-library";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      infra-library,
      disko,
    }:
    let
      infra = import ./infra.nix { inherit nixpkgs infra-library disko; };

      # Systems we have a devShell for
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forSystem =
        system: f:
        f rec {
          inherit system;
          pkgs = import nixpkgs { inherit system; };
        };

      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (system: (forSystem system f));

    in
    {
      formatter = forAllSystems ({ system, ... }: nixpkgs.legacyPackages.${system}.nixfmt-tree);

      nixosConfigurations = (infra-library.lib "x86_64-linux").mkConfigurations infra;

      # a shell with all needed tools
      # enter with `nix develop`
      devShells = forAllSystems (
        { pkgs, system, ... }:
        {
          default = pkgs.mkShell {
            buildInputs = [
              pkgs.nixos-anywhere
              pkgs.nixos-rebuild
              infra-library.packages.${system}.agenix
            ];

            shellHook = ''
              deploy() {
                local host=$1

                # deploy all hosts in parallel, output lines are prefixed with the host
                if [ "$host" = "all" ]; then
                  (
                    set -o pipefail
                    declare -A pids
                    failed=""
                    for h in ${toString (builtins.attrNames self.nixosConfigurations)}; do
                      # background jobs ignore Ctrl-C by default, so reset the INT trap
                      (trap - INT; deploy "$h" 2>&1 | sed -u "s/^/[$h] /") &
                      pids[$h]=$!
                    done
                    for h in "''${!pids[@]}"; do
                      wait "''${pids[$h]}" || failed="$failed $h"
                    done
                    if [ -n "$failed" ]; then
                      echo "deploying failed on:$failed"
                      exit 1
                    fi
                    echo "deployed all hosts"
                  )
                  return
                fi

                echo "deploying $host..."
                nixos-rebuild switch \
                --flake .#$host \
                --target-host $host \
                --build-host $host \
                --sudo \
                --fast \
                --show-trace
              }

              build-vm() {
                local host=$1
                echo "building $host..."
                nixos-rebuild build-vm \
                --flake .#$host \
                --show-trace
              }
              export -f build-vm

              echo "use 'deploy <host> to deploy a host'"
              echo "use 'deploy all' to deploy all hosts in parallel"
              echo "use 'build-vm <host> to build a vm of a host (useful when testing)'"
            '';
          };
        }
      );
    };
}
