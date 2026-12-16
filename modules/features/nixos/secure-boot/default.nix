{ inputs, ... }:
{
  flake.nixosModules.features-nixos-secure-boot =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.secure-boot;
    in
    {
      imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

      options.features.nixos.secure-boot = {
        pkiBundle = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/sbctl";
          description = ''
            sbctl key directory (GUID, keys/{PK,KEK,db}/*.{key,pem}). Seeded before the install from KeePassXC
            `<host>/bootstrap/` entries (attribute `path` under this directory), so the first boot is already
            signed and the keys can be restored after a disaster.
          '';
        };
        configurationLimit = lib.mkOption {
          type = lib.types.int;
          default = 10;
          description = "Generations kept in the boot menu (and on the ESP).";
        };
      };

      config = {
        assertions = [
          {
            assertion = !config.boot.loader.grub.enable;
            message = "features-nixos-secure-boot replaces the boot loader, drop features-nixos-grub";
          }
        ];

        boot = {
          loader.systemd-boot = {
            # lanzaboote installs its own systemd-boot and signed stubs
            enable = lib.mkForce false;
            # no kernel command line edits from the boot menu (init=/bin/sh)
            editor = false;
          };
          lanzaboote = {
            enable = true;
            inherit (cfg) configurationLimit pkiBundle;
            # On the first boot with the firmware in Setup Mode, export the keys (plus Microsoft's, for option ROMs)
            # as signed EFI variables to the ESP and reboot; systemd-boot enrolls them, which enables Secure Boot.
            autoEnrollKeys = {
              enable = true;
              autoReboot = true;
            };
          };
        };

        environment.systemPackages = [ pkgs.sbctl ];
      };
    };
}
