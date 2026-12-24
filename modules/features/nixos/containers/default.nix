{ self, ... }:
{
  flake.nixosModules.features-nixos-containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.containers;
      ifaces = map (name: "ve-${name}") (lib.attrNames cfg);

      # whatever the host can reach that isn't the internet: LANs (home and corporate alike), tailnet, link-local,
      # multicast and broadcast
      private = [
        "0.0.0.0/8"
        "10.0.0.0/8"
        "100.64.0.0/10"
        "127.0.0.0/8"
        "169.254.0.0/16"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "224.0.0.0/3"
      ];
      # nixos-containers' reload, but a failed activation inside (secrets not pushed yet, a broken unit) only gets
      # logged: it mustn't fail the host's switch, which then skips its boot entry. The container runs the new
      # system from its next start anyway.
      reload = pkgs.writeShellScript "reload-container" ''
        /run/current-system/sw/bin/nixos-container run "$INSTANCE" -- \
          bash --login -c "$SYSTEM_PATH/bin/switch-to-configuration test" ||
          echo "activation in container $INSTANCE failed, see above" >&2
      '';
      fwd = "nixos-containers-fwd";
      input = "nixos-containers-in";
      builds = "nixos-containers-nix";
      nixbld = config.ids.uids.nixbld;
      buildUsers = "${toString (nixbld + 1)}-${toString (nixbld + config.nix.nrBuildUsers)}";
      chains = ''
        for chain in FORWARD:${fwd} INPUT:${input}; do
          ip46tables -w -t mangle -D "''${chain%:*}" -j "''${chain#*:}" 2>/dev/null || true
          ip46tables -w -t mangle -F "''${chain#*:}" 2>/dev/null || true
          ip46tables -w -t mangle -X "''${chain#*:}" 2>/dev/null || true
        done
        ip46tables -w -D OUTPUT -m owner --uid-owner ${buildUsers} -j ${builds} 2>/dev/null || true
        ip46tables -w -F ${builds} 2>/dev/null || true
        ip46tables -w -X ${builds} 2>/dev/null || true
      '';
    in
    {
      imports = [ self.nixosModules.features-nixos-containers-proxies ];

      options.features.nixos.containers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              system = lib.mkOption {
                type = lib.types.package;
                description = "The container's NixOS system (`system.build.toplevel`).";
              };
              hostAddress = lib.mkOption {
                type = lib.types.str;
                description = "Host end of the container's veth link.";
              };
              localAddress = lib.mkOption {
                type = lib.types.str;
                description = "Container end of the veth link.";
              };
              idBase = lib.mkOption {
                type = lib.types.ints.unsigned;
                description = ''
                  First host UID/GID of the container's user namespace (a multiple of 65536). Fixed instead of
                  nspawn's "pick", so the host can tell the container's users apart (nix-daemon `allowed-users`).
                '';
              };
              forwardPorts = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                description = ''
                  TCP ports of the container offered on the host's loopback under the same number. Connections go
                  to the container's own 127.0.0.1, so services listening only there work too; nothing else can
                  reach them, and the container still can't reach the host.
                '';
                default = [ ];
                example = [ 44391 ];
              };
              proxies = lib.mkOption {
                type = lib.types.attrsOf (
                  lib.types.submodule {
                    options = {
                      url = lib.mkOption {
                        type = lib.types.strMatching "https?://[^/]+";
                        description = "Where requests go (scheme and host, no path); Host and SNI are always this.";
                        example = "https://wakapi.ajgon.casa";
                      };
                      allow = lib.mkOption {
                        type = lib.types.attrsOf lib.types.str;
                        description = "Path to HTTP method; anything else gets a 403. Empty: the whole site.";
                        default = { };
                        example = {
                          "/api/health" = "GET";
                        };
                      };
                      secretHeaders = lib.mkOption {
                        type = lib.types.attrsOf (
                          lib.types.submodule {
                            options = {
                              secret = lib.mkOption {
                                type = lib.types.str;
                                description = "Host sops secret the header's value comes from.";
                                example = "features/home/wakatime/apiKey";
                              };
                              prefix = lib.mkOption {
                                type = lib.types.str;
                                description = "Put in front of the value, as is.";
                                default = "";
                                example = "Bearer ";
                              };
                              base64 = lib.mkOption {
                                type = lib.types.bool;
                                description = "Send the secret base64-encoded.";
                                default = false;
                              };
                            };
                          }
                        );
                        description = ''
                          Headers set by the proxy, replacing whatever the container sends: credentials which
                          never get into it.
                        '';
                        default = { };
                        example = {
                          X-Api-Key.secret = "features/nixos/containers/apiKey";
                        };
                      };
                    };
                  }
                );
                description = ''
                  Port on the container's loopback to the HTTP(S) site it reaches through the host
                  (features-nixos-containers-proxies). Changes to the set of containers with proxies need
                  `systemctl restart container@<name>`.
                '';
                default = { };
              };
              nixUsers = lib.mkOption {
                type = lib.types.listOf lib.types.ints.unsigned;
                description = "Container UIDs allowed to use the host's nix-daemon (shared with the container).";
                default = [ 1000 ];
              };
            };
          }
        );
        description = ''
          nixlab hosts running here as systemd-nspawn containers (filled from `hosts.<name>.container`). Their root
          is unprivileged on the host, and they reach only the internet (NAT): no LAN, tailnet or host service.
        '';
        default = { };
      };

      config = lib.mkIf (cfg != { }) {
        assertions = [
          {
            assertion = !config.networking.nftables.enable;
            message = "features.nixos.containers isolates the containers with iptables rules";
          }
          {
            assertion = !(config.nix.settings.auto-allocate-uids or false);
            message = "features.nixos.containers restricts nix builds by the nixbld users, which auto-allocate-uids replaces";
          }
        ];

        containers = lib.mapAttrs (_: container: {
          path = container.system;
          autoStart = true;
          privateNetwork = true;
          inherit (container) hostAddress localAddress;
          privateUsers = container.idBase;
          # a fixed range doesn't shift the tree's ownership like "pick" does; chown does it once, on the first start
          extraFlags = [
            "--private-users-ownership=chown"
            # the container's NixOS manages them (time.timeZone, resolved); nspawn's would block its /etc setup
            "--timezone=off"
            "--resolv-conf=off"
          ];
        }) cfg;

        # socket on the host's loopback, proxy started in the container's network namespace on the first
        # connection: no NAT into the container, no firewall opening on either side. The proxy stops with the
        # container (it would hold on to the old namespace), the socket starts it again.
        systemd.sockets = lib.mkMerge (
          lib.mapAttrsToList (
            name: container:
            lib.listToAttrs (
              map (
                port:
                lib.nameValuePair "${name}-port-${toString port}" {
                  description = "Port ${toString port} of container ${name} on the loopback";
                  wantedBy = [ "sockets.target" ];
                  listenStreams = [
                    "127.0.0.1:${toString port}"
                    "[::1]:${toString port}"
                  ];
                  socketConfig.BindIPv6Only = "ipv6-only";
                }
              ) container.forwardPorts
            )
          ) cfg
        );

        systemd.services = lib.mkMerge (
          [
            (lib.mapAttrs' (
              name: _:
              lib.nameValuePair "container@${name}" {
                # switch-to-configuration inside instead of a restart, so sessions (VPN) survive host updates. Changes
                # to the nspawn setup itself need `systemctl restart container@<name>`.
                reloadIfChanged = true;
                serviceConfig.ExecReload = lib.mkForce reload;
                # no isolation rules, no container
                requires = [ "firewall.service" ];
                after = [ "firewall.service" ];
              }
            ) cfg)
          ]
          ++ lib.mapAttrsToList (
            name: container:
            lib.listToAttrs (
              map (
                port:
                lib.nameValuePair "${name}-port-${toString port}" {
                  description = "Proxy port ${toString port} into container ${name}";
                  bindsTo = [ "container@${name}.service" ];
                  after = [ "container@${name}.service" ];
                  path = [ pkgs.util-linux ];
                  # exec keeps the PID, so LISTEN_PID still matches after nsenter
                  script = ''
                    leader=$(${pkgs.systemd}/bin/machinectl show ${name} --property=Leader --value)
                    exec nsenter --net=/proc/"$leader"/ns/net -- \
                      ${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=10min 127.0.0.1:${toString port}
                  '';
                }
              ) container.forwardPorts
            )
          ) cfg
        );

        # nss-mymachines names the container's UIDs vu-<container>-<uid> on the host; the number covers hosts
        # without it
        nix.settings.allowed-users = lib.concatLists (
          lib.mapAttrsToList (
            name: container:
            lib.concatMap (uid: [
              "vu-${name}-${toString uid}"
              (toString (container.idBase + uid))
            ]) container.nixUsers
          ) cfg
        );

        networking = {
          nat = {
            enable = true;
            internalInterfaces = ifaces;
          };

          # NAT needs IPv4 forwarding, which tailscale's ts-forward would then accept towards the tailnet, so the
          # mangle table (ahead of filter, left alone by tailscale) drops all but the containers' internet traffic.
          # IPv6 forwarding stays off; the containers get no IPv6.
          firewall = {
            extraCommands = ''
              ${chains}
              ip46tables -w -t mangle -N ${fwd}
              ip46tables -w -t mangle -N ${input}
              ${lib.concatMapStrings (iface: ''
                ${lib.concatMapStrings (net: ''
                  iptables -w -t mangle -A ${fwd} -i ${iface} -d ${net} -j DROP
                '') private}
                iptables -w -t mangle -A ${fwd} -i ${iface} -j RETURN
                iptables -w -t mangle -A ${fwd} -o ${iface} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
                ip46tables -w -t mangle -A ${fwd} -i ${iface} -j DROP
                ip46tables -w -t mangle -A ${fwd} -o ${iface} -j DROP
                ip46tables -w -t mangle -A ${input} -i ${iface} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
                ip46tables -w -t mangle -A ${input} -i ${iface} -j DROP
              '') ifaces}
              ${lib.optionalString (!config.virtualisation.docker.enable) ''
                # nothing else is routed here (docker would need its own forwarding)
                ip46tables -w -t mangle -A ${fwd} -j DROP
              ''}
              ip46tables -w -t mangle -I FORWARD -j ${fwd}
              ip46tables -w -t mangle -I INPUT -j ${input}

              # Fixed-output builds run in the host's network namespace, so through the shared nix-daemon a container
              # could reach all of the above. The daemon itself (substitution) runs as root and isn't affected; the
              # host's own builds are.
              ip46tables -w -N ${builds}
              iptables -w -A ${builds} -p udp --dport 53 -j RETURN
              iptables -w -A ${builds} -p tcp --dport 53 -j RETURN
              ${lib.concatMapStrings (net: ''
                iptables -w -A ${builds} -d ${net} -j REJECT
              '') private}
              ip6tables -w -A ${builds} -j REJECT
              ip46tables -w -I OUTPUT -m owner --uid-owner ${buildUsers} -j ${builds}
            '';
            extraStopCommands = chains;
          };
        };
      };
    };
}
