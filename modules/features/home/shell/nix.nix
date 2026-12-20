{ nixSettings, ... }: {
  flake.homeModules.features-home-nix =
    {
      config,
      lib,
      osConfig ? null,
      ...
    }:
    {
      options.features.home.nix.accessTokens = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Add `access-tokens` (GitHub API rate limits) from the `features/home/shell/nix/accessTokens` secret.
        '';
      };

      config = {
        sops.secrets = lib.mkIf config.features.home.nix.accessTokens {
          "features/home/shell/nix/accessTokens" = { };
        };
        nix = {
          # on NixOS the system nix.conf already has them, and the daemon rejects restricted ones (keys, buffer
          # size, narinfo ttl) from untrusted users with a warning on every command
          settings = lib.mkIf (osConfig == null) nixSettings;
          extraOptions = lib.mkIf config.features.home.nix.accessTokens ''
            !include ${config.sops.secrets."features/home/shell/nix/accessTokens".path}
          '';
        };
      };
    };
}
