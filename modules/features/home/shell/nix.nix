{ nixSettings, ... }: {
  flake.homeModules.features-home-nix =
    {
      config,
      lib,
      osConfig ? null,
      ...
    }:
    {
      config = {
        sops.secrets."features/home/shell/nix/accessTokens" = { };
        nix = {
          # on NixOS the system nix.conf already has them, and the daemon rejects restricted ones (keys, buffer
          # size, narinfo ttl) from untrusted users with a warning on every command
          settings = lib.mkIf (osConfig == null) nixSettings;
          extraOptions = ''
            !include ${config.sops.secrets."features/home/shell/nix/accessTokens".path}
          '';
        };
      };
    };
}
