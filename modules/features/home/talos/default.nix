_: {
  flake.homeModules.features-home-talos =
    { config, pkgs, ... }:
    {
      # os:operator (`just talos operator-config` in home-ops); the os:admin talosconfig stays in KeePassXC
      sops.secrets."features/home/talos/talosconfig".mode = "0600";

      home = {
        packages = [ pkgs.talosctl ];
        sessionVariables.TALOSCONFIG = config.sops.secrets."features/home/talos/talosconfig".path;
      };
    };
}
