{ nixSettings, ... }: {
  flake.homeModules.features-home-nix =
    { config, ... }:
    {
      config = {
        sops.secrets."features/home/shell/nix/accessTokens" = { };
        nix = {
          settings = nixSettings;
          extraOptions = ''
            !include ${config.sops.secrets."features/home/shell/nix/accessTokens".path}
          '';
        };
      };
    };
}
