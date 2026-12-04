_: {
  flake.homeModules.features-home-rclone =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      config = {
        sops.secrets = lib.genAttrs [ "features/home/rclone/configFile" ] (_: {
          path = "${config.xdg.configHome}/rclone/rclone.conf";
        });
        home.packages = [ pkgs.rclone ];
      };
    };
}
