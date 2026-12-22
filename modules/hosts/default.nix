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
        lib.types.submodule (host: {
          options = {
            deployHostname = lib.mkOption {
              type = lib.types.str;
              description = "Address deploy-rs, bootstrap and `secrets push` connect to.";
              example = "dexter.internal";
            };
            container = lib.mkOption {
              type = lib.types.nullOr (
                lib.types.submodule {
                  options = {
                    host = lib.mkOption {
                      type = lib.types.str;
                      description = "The nixlab host running the container; it updates it with its own system.";
                      example = "liadtop";
                    };
                    hostAddress = lib.mkOption {
                      type = lib.types.str;
                      description = "Host end of the container's veth link.";
                      example = "172.30.255.1";
                    };
                    localAddress = lib.mkOption {
                      type = lib.types.str;
                      description = "Container end of the veth link, reachable from the host only.";
                      example = "172.30.255.2";
                    };
                    proxies = lib.mkOption {
                      type = lib.types.attrsOf lib.types.attrs;
                      description = ''
                        Port on the container's loopback to the site it reaches through its host, see
                        `features.nixos.containers.<name>.proxies`.
                      '';
                      default = { };
                    };
                    idBase = lib.mkOption {
                      type = lib.types.ints.unsigned;
                      description = "First host UID/GID of the container's user namespace (a multiple of 65536).";
                      example = 1879048192;
                    };
                  };
                }
              );
              description = ''
                Run the host as a systemd-nspawn container (features-nixos-containers) instead of on its own
                machine. It gets no deploy-rs node and can't be bootstrapped.
              '';
              default = null;
            };
            interactiveSudo = lib.mkOption {
              type = lib.types.bool;
              description = "Prompt for the sudo password when deploying.";
              default = true;
            };
          };

          config.deployHostname = lib.mkIf (host.config.container != null) (
            lib.mkDefault host.config.container.localAddress
          );
        })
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
      name: host:
      inputs.nixpkgs.lib.nixosSystem {
        modules = [
          inputs.disko.nixosModules.disko
          inputs.home-manager.nixosModules.home-manager
          inputs.nix-index-database.nixosModules.nix-index
          inputs.sops-nix.nixosModules.sops
          inputs.stylix.nixosModules.stylix

          self.nixosModules.hosts-common

          {
            features.nixos.containers = lib.mapAttrs (container: host: {
              system = self.nixosConfigurations.${container}.config.system.build.toplevel;
              inherit (host.container)
                hostAddress
                localAddress
                idBase
                proxies
                ;
            }) (lib.filterAttrs (_: host: host.container.host or null == name) config.hosts);
          }
        ]
        ++ lib.optional (host.container != null) {
          features.nixos.hostProxies = map lib.toInt (lib.attrNames host.container.proxies);
        }
        ++ lib.attrValues (
          lib.filterAttrs (module: _: lib.hasPrefix "hosts-${name}-" module) self.nixosModules
        );
      }
    ) config.hosts;

    # every host's address, also those without a deploy-rs node (bootstrap, secrets push)
    hostnames = lib.mapAttrs (_: host: host.deployHostname) config.hosts;

    # containers: the host running them and their user namespace (bootstrap, secrets push)
    containerHosts = lib.mapAttrs (_: host: { inherit (host.container) host idBase; }) (
      lib.filterAttrs (_: host: host.container != null) config.hosts
    );

    # hosts without sshd (features.nixos.ssh.server.enable = false) are managed from themselves, containers from
    # their host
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
            name: host:
            host.container == null && self.nixosConfigurations.${name}.config.services.openssh.enable
          ) config.hosts
        );
  };
}
