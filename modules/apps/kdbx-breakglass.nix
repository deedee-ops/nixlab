_: {
  perSystem =
    { pkgs, ... }:
    {
      apps.kdbx-breakglass = {
        type = "app";
        program = pkgs.writeShellApplication {
          name = "kdbx-breakglass";
          runtimeInputs = [
            pkgs.age
            pkgs.age-plugin-yubikey
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.keepassxc
          ];
          text = ''
            ${builtins.readFile ./kdbx-breakglass.sh}
          '';
        };
      };
    };
}
