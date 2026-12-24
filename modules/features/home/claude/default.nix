{ inputs, ... }:
{
  flake.homeModules.features-home-claude =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.home.claude;
      # no Cowork: it pulls a custom QEMU build that isn't in any cache we use
      claudePkg = inputs.claude-desktop.packages."${pkgs.stdenv.hostPlatform.system}".default.override {
        withCowork = false;
      };
    in
    {
      options.features.home.claude.includeDesktop = lib.mkOption {
        type = lib.types.bool;
        description = "Install the official Claude Desktop app (Linux beta).";
        default = false;
      };

      config = lib.mkIf cfg.includeDesktop {
        home.packages = [ claudePkg ];

        systemd.user.services = lib.mkGuiStartupService { package = claudePkg; };
      };
    };
}
