{ self, ... }:
{
  perSystem =
    {
      config,
      inputs',
      pkgs,
      lib,
      ...
    }:
    {
      apps.bootstrap = {
        type = "app";
        program = pkgs.writeShellApplication {
          name = "bootstrap";
          runtimeInputs = [
            config.packages.secrets
            inputs'.nixos-anywhere.packages.default
          ];
          text = ''
            ${lib.join "\n" (
              lib.mapAttrsToList (name: host: ''
                export CA_BUNDLE_${name}="${host.config.security.pki.caBundle}"
              '') self.nixosConfigurations
            )}
            ${lib.join "\n" (
              lib.mapAttrsToList (name: host: ''
                export CONTAINER_HOST_${name}="${host.host}"
              '') self.containerHosts
            )}

            ${builtins.readFile ./bootstrap.sh}
          '';
        };
      };
    };
}
