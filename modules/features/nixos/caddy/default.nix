_: {
  # HTTPS reverse proxy for one service of the host, with a certificate from the homelab CA (OpenBao, ACME).
  #
  # OpenBao validates `host` by connecting back to it (HTTP-01 on 80, TLS-ALPN-01 on 443): the name has to resolve to
  # this machine, and the NAS has to reach one of the ports.
  flake.nixosModules.features-nixos-caddy =
    { config, lib, ... }:
    let
      cfg = config.features.nixos.caddy;
    in
    {
      options.features.nixos.caddy = {
        host = lib.mkOption {
          type = lib.types.str;
          description = "Name the proxy answers to and gets the certificate for.";
          example = "app.ajgon.casa";
        };
        target = lib.mkOption {
          type = lib.types.str;
          description = "Address of the proxied service.";
          example = "127.0.0.1:8080";
        };
        acmeDirectory = lib.mkOption {
          type = lib.types.str;
          description = "ACME directory URL of the CA; its root has to be in the system trust store.";
          default = "https://bao.ajgon.casa/v1/pki_int/acme/directory";
        };
      };

      config.services.caddy = {
        enable = true;
        openFirewall = true;
        acmeCA = cfg.acmeDirectory;
        # the homelab PKI is EC P-384 only
        globalConfig = "key_type p384";
        virtualHosts.${cfg.host}.extraConfig = "reverse_proxy ${cfg.target}";
      };
    };
}
