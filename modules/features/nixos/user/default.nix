_: {
  flake.nixosModules.features-nixos-user =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.user;
    in
    {
      options.features.nixos.user = {
        name = lib.mkOption {
          type = lib.types.str;
          description = "Main non-privileged username";
        };
        extraDirectories = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "Extra directories outside home owner by the user";
          default = [ ];
          example = [ "/mnt/usb" ];
        };
      };
      config = {
        sops.secrets."features/nixos/user/hashedPassword".neededForUsers = true;

        users.users."${cfg.name}" = {
          isNormalUser = true;
          description = "${cfg.name}";
          extraGroups = [
            "dialout"
            "networkmanager"
            "render"
            "video"
            "wheel"
          ];
          shell = pkgs.zsh;
          hashedPasswordFile = config.sops.secrets."features/nixos/user/hashedPassword".path;
        };

        # not trusted-users: a trusted user is root to the nix-daemon (unsigned paths, its own substituters and
        # keys, post-build-hook), so any process of the user could slip a path into the next system build.
        # Deploys build on the target instead (remoteBuild), which needs no trust.
        nix.settings.allowed-users = [ cfg.name ];

        programs.zsh = {
          enable = true;
          enableGlobalCompInit = false;
        };

        system.activationScripts = {
          create-extra-dirs = {
            deps = [ "users" ];
            text = lib.concatStringsSep "\n" (
              builtins.map (extraDir: ''
                mkdir -p ${extraDir} || true
                chown ${cfg.name}:users "${extraDir}"
              '') cfg.extraDirectories
            );
          };
        };
      };
    };
}
