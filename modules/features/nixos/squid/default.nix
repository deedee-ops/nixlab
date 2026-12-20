_: {
  flake.nixosModules.features-nixos-squid =
    {
      config,
      lib,
      ...
    }:
    let
      cfg = config.features.nixos.squid;
      htpasswd = "features/nixos/squid/htpasswd";
    in
    {
      options.features.nixos.squid = {
        listenAddress = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "Address the proxy listens on (port 3128). All addresses if null.";
          default = null;
          example = "172.30.255.2";
        };
        basicAuth = lib.mkOption {
          type = lib.types.bool;
          description = ''
            Allow only users from the `${htpasswd}` secret (htpasswd lines, e.g. `mkpasswd -m yescrypt`).
          '';
          default = false;
        };
      };

      config = {
        sops.secrets.${htpasswd} = lib.mkIf cfg.basicAuth {
          owner = "squid";
          restartUnits = [ "squid.service" ];
        };

        services.squid = {
          enable = true;
          proxyAddress = cfg.listenAddress;
          # extraConfig lands before the module's "allow localnet", so with auth on nobody passes without a login
          extraConfig = ''
            hosts_file /etc/hosts
            shutdown_lifetime 5 seconds
          ''
          + lib.optionalString cfg.basicAuth ''
            auth_param basic program ${config.services.squid.package}/libexec/basic_ncsa_auth ${
              config.sops.secrets.${htpasswd}.path
            }
            auth_param basic realm proxy
            auth_param basic credentialsttl 8 hours
            acl authenticated proxy_auth REQUIRED
            http_access allow authenticated
            http_access deny all
          '';
        };
      };
    };
}
