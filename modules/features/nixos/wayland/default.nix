_: {
  flake.nixosModules.features-nixos-wayland =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.nixos.wayland;
      keepassxcPackages = map (user: user.programs.keepassxc.package) (
        builtins.filter (user: user.programs.keepassxc.enable) (
          builtins.attrValues config.home-manager.users
        )
      );
    in
    {
      options.features.nixos.wayland = {
        compositor = lib.mkOption {
          type = lib.types.enum [ "niri" ];
          description = "Compositor to use.";
          default = "niri";
          example = "niri";
        };
      };
      config = {
        environment = {
          systemPackages = [
            pkgs.wl-clipboard
            # https://github.com/nix-community/home-manager/issues/3113
            pkgs.dconf
          ]
          # polkit reads actions from the system profile only: without it Quick Unlock's
          # org.keepassxc.KeePassXC.unlockDatabase is unknown and every attempt fails
          ++ map (
            package:
            pkgs.linkFarm "keepassxc-polkit-action" {
              "share/polkit-1/actions/org.keepassxc.KeePassXC.policy" =
                "${package}/share/polkit-1/actions/org.keepassxc.KeePassXC.policy";
            }
          ) keepassxcPackages;
        };

        security.pam.services.login = { };

        services.gnome.gnome-keyring.enable = lib.mkForce (keepassxcPackages == [ ]);

        programs = lib.mkMerge [
          { "${cfg.compositor}".enable = true; }
          # niri-session 26.04 runs a blanket `systemctl --user import-environment`, which systemd warns is
          # deprecated on every login. Backport upstream main (dbus-update-activation-environment --systemd sets
          # both environments); patched in a symlink copy so niri isn't rebuilt from source. Drop once nixpkgs
          # ships it.
          (lib.mkIf (cfg.compositor == "niri") {
            niri.package = pkgs.runCommand pkgs.niri.name { inherit (pkgs.niri) meta passthru; } ''
              cp -rs ${pkgs.niri} $out
              chmod -R u+w $out
              rm $out/bin/niri-session
              substitute ${pkgs.niri}/bin/niri-session $out/bin/niri-session \
                --replace-fail 'systemctl --user import-environment' ':' \
                --replace-fail 'dbus-update-activation-environment --all' 'dbus-update-activation-environment --systemd --all'
              chmod +x $out/bin/niri-session
            '';
          })
        ];
      };
    };
}
