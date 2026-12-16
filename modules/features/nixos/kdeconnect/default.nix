_: {
  flake.nixosModules.features-nixos-kdeconnect =
    { config, lib, ... }:
    let
      cfg = config.features.nixos.kdeconnect;
      ports = {
        from = 1714;
        to = 1764;
      };
      span = sep: "${toString ports.from}${sep}${toString ports.to}";
    in
    {
      options.features.nixos.kdeconnect = {
        allowedSources = lib.mkOption {
          type = lib.types.nullOr (lib.types.listOf lib.types.str);
          default = null;
          example = [ "192.168.2.0/24" ];
          description = ''
            IPv4 networks KDE Connect accepts (discovery, pairing, transfers), on top of `allowedInterfaces`;
            `null` opens it on every network. A source range proves nothing about the network itself: a foreign Wi-Fi
            numbered the same gets in too.
          '';
        };
        allowedInterfaces = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "tailscale0" ];
          description = "Interfaces KDE Connect accepts on whatever the source, when `allowedSources` isn't null";
        };
      };

      config = {
        # actual package is installed per user via home-manager, this only opens TCP/UDP 1714-1764 required for
        # device discovery and pairing
        programs.kdeconnect = {
          enable = true;
          package = null;
          openFirewall = cfg.allowedSources == null;
        };

        networking.firewall = lib.mkIf (cfg.allowedSources != null) (
          {
            interfaces = lib.genAttrs cfg.allowedInterfaces (_: {
              allowedTCPPortRanges = [ ports ];
              allowedUDPPortRanges = [ ports ];
            });
          }
          // (
            if config.networking.nftables.enable then
              {
                extraInputRules = lib.concatMapStrings (source: ''
                  ip saddr ${source} meta l4proto { tcp, udp } th dport ${span "-"} accept
                '') cfg.allowedSources;
              }
            else
              {
                extraCommands = lib.concatMapStrings (source: ''
                  iptables -w -A nixos-fw -s ${source} -p tcp --dport ${span ":"} -j nixos-fw-accept
                  iptables -w -A nixos-fw -s ${source} -p udp --dport ${span ":"} -j nixos-fw-accept
                '') cfg.allowedSources;
              }
          )
        );
      };
    };
}
