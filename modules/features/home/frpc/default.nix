_: {
  flake.homeModules.features-home-frpc =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.frpc;

      # frps presents an openbao-issued certificate, so trust only the homelab root.
      caFile = pkgs.writeText "homelab-ca.crt" (builtins.readFile ../../../../assets/ca-ec384.crt);

      # frps checks the OIDC ID token; kubelogin caches the refresh token, so the passkey is needed
      # only when that expires
      token = pkgs.writeShellApplication {
        name = "share-token";
        runtimeInputs = [
          pkgs.jq
          pkgs.kubelogin-oidc
        ];
        text = ''
          kubectl-oidc_login get-token \
            --oidc-issuer-url=${lib.escapeShellArg cfg.oidc.issuerUrl} \
            --oidc-client-id=${lib.escapeShellArg cfg.oidc.clientId} \
            --token-cache-dir=${lib.escapeShellArg "${config.xdg.cacheHome}/frp/oidc-login"} |
            jq -er .status.token
        '';
      };

      share = pkgs.writeShellApplication {
        name = "share";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.frp
          pkgs.jq
          pkgs.libnotify
          pkgs.python3
        ];
        text = ''
          FRPC_SERVER_ADDR=${lib.escapeShellArg cfg.serverAddr}
          FRPC_SERVER_PORT=${toString cfg.serverPort}
          FRPC_CA_FILE=${caFile}
          FRPC_TOKEN_COMMAND=${lib.getExe token}
          SHARE_DOMAIN=${lib.escapeShellArg cfg.shareDomain}
          SHARE_SERVER=${./share-server.py}

          ${builtins.readFile ./share.sh}
        '';
      };
    in
    {
      options.features.home.frpc = {
        serverAddr = lib.mkOption {
          type = lib.types.str;
          description = "frps control endpoint, also the name its TLS certificate is checked against";
          default = "frp.ajgon.casa";
        };
        serverPort = lib.mkOption {
          type = lib.types.port;
          description = "frps control port";
          default = 7000;
        };
        shareDomain = lib.mkOption {
          type = lib.types.str;
          description = "Public hostname routed by envoy-external to the frps vhost";
          default = "share.ajgon.casa";
        };
        oidc = {
          issuerUrl = lib.mkOption {
            type = lib.types.str;
            description = "OIDC issuer frps trusts";
            default = "https://id.ajgon.casa";
          };
          clientId = lib.mkOption {
            type = lib.types.str;
            description = "Public OIDC client (PKCE) whose ID token frps accepts";
            default = "090e813c-91fb-41ee-97f4-e7331f6289f7";
          };
        };
      };

      config.home.packages = [ share ];
    };
}
