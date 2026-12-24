_: {
  # Host side of a container's proxies: the only way it reaches anything private. A Caddy on the host listens on one
  # unix socket per proxy, in a directory bind-mounted into the container (hardware-nspawn-container turns each one
  # back into a port on the container's loopback). HTTP on purpose: a TCP forward to a shared ingress would let the
  # container pick any SNI/Host and reach everything behind it.
  flake.nixosModules.features-nixos-containers-proxies =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      containers = lib.filterAttrs (
        _: container: container.proxies != { }
      ) config.features.nixos.containers;
      user = "container-proxy";
      runDir = "/run/${user}";

      # one per injected header of a proxy; `id` names its systemd credential and (as env) Caddy's variable
      headers =
        port: proxy:
        lib.imap0 (
          i: name:
          proxy.secretHeaders.${name}
          // {
            inherit name;
            id = "${port}-${toString i}";
            env = "HEADER_${port}_${toString i}";
          }
        ) (lib.attrNames proxy.secretHeaders);
      allHeaders = proxies: lib.concatLists (lib.mapAttrsToList headers proxies);

      upstream = port: proxy: ''
        reverse_proxy ${proxy.url} {
          header_up Host {upstream_hostport}
          ${lib.concatMapStringsSep "\n" (
            header: ''header_up ${header.name} "${header.prefix}{env.${header.env}}"''
          ) (headers port proxy)}
        }
      '';

      site = name: port: proxy: ''
        http://:${port} {
          bind unix/${runDir}/${name}/${port}.sock|0666
          ${
            if proxy.allow == { } then
              upstream port proxy
            else
              lib.concatStrings (
                lib.imap0 (i: path: ''
                  @allow${toString i} {
                    method ${proxy.allow.${path}}
                    path ${path}
                  }
                  handle @allow${toString i} {
                    # the matcher ignores case and encoding: send the listed path, not what came in
                    rewrite * ${path}
                    ${upstream port proxy}
                  }
                '') (lib.attrNames proxy.allow)
              )
              + ''
                handle {
                  respond 403
                }
              ''
          }
        }
      '';

      caddyfile =
        name: proxies:
        pkgs.writeText "Caddyfile-${name}" (
          ''
            {
              admin off
              auto_https off
              persist_config off
            }
          ''
          + lib.concatStrings (lib.mapAttrsToList (site name) proxies)
        );
    in
    {
      config = lib.mkIf (containers != { }) {
        users = {
          users.${user} = {
            isSystemUser = true;
            group = user;
          };
          groups.${user} = { };
        };

        sops.secrets = lib.mkMerge (
          lib.mapAttrsToList (
            name: container:
            lib.genAttrs (map (header: header.secret) (allHeaders container.proxies)) (_: {
              restartUnits = [ "${name}-proxy.service" ];
            })
          ) containers
        );

        # other users of the host can't get past the parent; the container gets its own directory bind-mounted
        systemd.tmpfiles.rules = [
          "d ${runDir} 0750 root ${user} -"
        ]
        ++ map (name: "d ${runDir}/${name} 0755 ${user} ${user} -") (lib.attrNames containers);

        containers = lib.mapAttrs (name: _: {
          bindMounts."/var/lib/host-proxy" = {
            hostPath = "${runDir}/${name}";
            isReadOnly = true;
          };
        }) containers;

        systemd.services = lib.mapAttrs' (
          name: container:
          lib.nameValuePair "${name}-proxy" {
            description = "Proxies of container ${name}";
            wantedBy = [ "multi-user.target" ];
            after = [
              "network.target"
              "systemd-tmpfiles-setup.service"
            ];
            environment = {
              XDG_CONFIG_HOME = "/tmp";
              XDG_DATA_HOME = "/tmp";
            };
            script = ''
              ${lib.concatStrings (
                map (header: ''
                  ${header.env}="$(tr -d '\n' < "$CREDENTIALS_DIRECTORY/${header.id}"${lib.optionalString header.base64 " | base64 -w0"})"
                  export ${header.env}
                '') (allHeaders container.proxies)
              )}
              rm -f ${runDir}/${name}/*.sock
              exec ${lib.getExe pkgs.caddy} run --adapter caddyfile --config ${caddyfile name container.proxies}
            '';
            serviceConfig = {
              User = user;
              Group = user;
              LoadCredential = map (header: "${header.id}:${config.sops.secrets.${header.secret}.path}") (
                allHeaders container.proxies
              );
              Restart = "on-failure";
              CapabilityBoundingSet = "";
              NoNewPrivileges = true;
              PrivateDevices = true;
              PrivateTmp = true;
              ProtectHome = true;
              ProtectSystem = "strict";
              ReadWritePaths = [ "${runDir}/${name}" ];
            };
          }
        ) containers;
      };
    };
}
