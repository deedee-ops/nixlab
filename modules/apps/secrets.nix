_: {
  perSystem =
    { config, pkgs, ... }:
    {
      packages.secrets = pkgs.writeShellApplication {
        name = "secrets";
        runtimeInputs = [
          pkgs.age
          pkgs.keepassxc
          pkgs.openssh
          pkgs.sops
          pkgs.ssh-to-age
        ];
        # nix comes from PATH, the flake is evaluated by the same nix that runs the app
        text = ''
          exec ${pkgs.lib.getExe pkgs.python3} -I ${./secrets.py} "$@"
        '';
      };

      apps.secrets = {
        type = "app";
        program = config.packages.secrets;
      };
    };
}
