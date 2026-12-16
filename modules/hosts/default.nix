{
  self,
  inputs,
  lib,
  config,
  ...
}:
{
  options = {
    hosts = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            deployHostname = lib.mkOption {
              type = lib.types.str;
              description = "Address deploy-rs, bootstrap and `secrets push` connect to.";
              example = "dexter.internal";
            };
            interactiveSudo = lib.mkOption {
              type = lib.types.bool;
              description = "Prompt for the sudo password when deploying.";
              default = true;
            };
          };
        }
      );
      description = ''
        NixOS hosts. Each one is built from `hosts-common` and every `hosts-<name>-*` NixOS module.
      '';
      default = { };
    };

    flake.deploy.nodes = lib.mkOption {
      type = lib.types.attrs;
      description = "A mapper for deploy-rs.";
      default = { };
    };
  };

  config.flake = {
    nixosConfigurations = lib.mapAttrs (
      name: _:
      inputs.nixpkgs.lib.nixosSystem {
        modules = [
          inputs.disko.nixosModules.disko
          inputs.home-manager.nixosModules.home-manager
          inputs.nix-index-database.nixosModules.nix-index
          inputs.sops-nix.nixosModules.sops
          inputs.stylix.nixosModules.stylix

          self.nixosModules.hosts-common
        ]
        ++ lib.attrValues (
          lib.filterAttrs (module: _: lib.hasPrefix "hosts-${name}-" module) self.nixosModules
        );
      }
    ) config.hosts;

    # every host's address, also those without a deploy-rs node (bootstrap, secrets push)
    hostnames = lib.mapAttrs (_: host: host.deployHostname) config.hosts;

    # hosts without sshd (features.nixos.ssh.server.enable = false) are managed from themselves
    deploy.nodes =
      lib.mapAttrs
        (
          name: host:
          let
            nixosConfig = self.nixosConfigurations.${name};
          in
          {
            hostname = host.deployHostname;
            inherit (host) interactiveSudo;
            profiles.system = {
              sshUser = nixosConfig.config.features.nixos.user.name;
              # the deploying user isn't trusted by the target's nix-daemon, so it can't copy built (unsigned) paths;
              # derivations are content-addressed and copy fine, the target builds them or substitutes from the cache
              remoteBuild = true;
              user = "root";
              path =
                inputs.deploy-rs.lib.${nixosConfig.config.nixpkgs.hostPlatform.system}.activate.nixos
                  nixosConfig;
            };
          }
        )
        (
          lib.filterAttrs (
            name: _: self.nixosConfigurations.${name}.config.services.openssh.enable
          ) config.hosts
        );
  };
}
