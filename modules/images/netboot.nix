{ inputs, self, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      system,
      ...
    }:
    {
      # NixOS installer for PXE (matchbox menu -> pxe.ajgon.casa/nixos), target for nixos-anywhere
      packages = lib.optionalAttrs (system == "x86_64-linux") {
        netboot =
          let
            installer = inputs.nixpkgs.lib.nixosSystem {
              modules = [
                "${inputs.nixpkgs}/nixos/modules/installer/netboot/netboot-minimal.nix"
                {
                  nixpkgs.hostPlatform = system;
                  networking.hostName = "nixos-installer";

                  # the installer profile sets an empty root password; one is needed for ssh password logins
                  users.users.root = {
                    initialHashedPassword = lib.mkForce null;
                    initialPassword = "nixos";
                    openssh.authorizedKeys.keys = self.sshKeys.ajgon;
                  };

                  system.stateVersion = lib.trivial.release;
                }
                (
                  { config, pkgs, ... }:
                  {
                    # callPackage fills makeInitrdNG's `symlinks ? { }` with pkgs.symlinks (a package), which
                    # breaks the build. Same as upstream's fix, drop once NixOS/nixpkgs#603137 is in nixos-unstable.
                    system.build.netbootRamdisk = lib.mkForce (
                      pkgs.makeInitrdNG {
                        inherit (config.boot.initrd) compressor compressorArgs;
                        prepend = [ "${config.system.build.initialRamdisk}/initrd" ];
                        contents = [
                          {
                            source = config.system.build.squashfsStore;
                            target = "/nix-store.squashfs";
                          }
                        ];
                        symlinks = { };
                      }
                    );
                  }
                )
              ];
            };
            inherit (installer.config.system) build;
          in
          pkgs.linkFarm "netboot" [
            {
              name = "bzImage";
              path = "${build.kernel}/${installer.config.system.boot.loader.kernelFile}";
            }
            {
              name = "initrd";
              path = "${build.netbootRamdisk}/initrd";
            }
            {
              name = "netboot.ipxe";
              path = "${build.netbootIpxeScript}/netboot.ipxe";
            }
          ];
      };
    };
}
