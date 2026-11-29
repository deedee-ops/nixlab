_: {
  flake.homeModules.features-home-obsidian =
    { pkgs, lib, ... }:
    let
      # electron >=44.11.5 / >=45.4.0 crashes obsidian at startup ("reading 'origin'") and breaks indexing.
      # Drop once https://github.com/NixOS/nixpkgs/issues/594743 is fixed (PR #595024 pins 43 upstream).
      obsidian = pkgs.obsidian.override { electron = pkgs.electron_43; };
    in
    {
      config = {
        home.packages = [ obsidian ];

        systemd.user.services = lib.mkGuiStartupService { package = obsidian; };
      };
    };
}
