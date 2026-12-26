{ self, nixSettings, ... }:
{
  flake.nixosModules = {
    features-nixos-system =
      {
        config,
        pkgs,
        lib,
        ...
      }:
      let
        cfg = config.features.nixos.system;
      in
      {
        options = {
          features.nixos.system = {
            gpu = lib.mkOption {
              type = lib.types.nullOr (
                lib.types.enum [
                  "iHD"
                  "nvidia"
                  "radeon"
                ]
              );
              description = "VA-API driver family of the GPU, used by home-manager modules (default of `features.home.gpu`).";
              default = null;
            };
            extraPackages = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              description = "Extra packages to be installed globally on the system.";
              default = [ ];
            };
            homelabCache = lib.mkOption {
              type = lib.types.bool;
              description = ''
                Substitute from the homelab cache (nix.ajgon.casa, LAN only) as nix-settings.nix says. Off: only
                cache.nixos.org, for hosts that can't (or shouldn't) reach the homelab.
              '';
              default = false;
            };
            trustedRootCertificates = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "A list of trusted root certificates in PEM format.";
              default = [ ];
            };
            huggingfaceEndpoint = lib.mkOption {
              type = lib.types.str;
              description = ''
                Base URL of model downloads (`<endpoint>/<repo>/resolve/<rev>/<path>`): the Hugging Face Hub or an
                HF-compatible mirror. Files are checked against their pinned SHA-256 either way.
              '';
              default = "https://huggingface.co";
              example = "https://hf.ajgon.casa";
            };
          };
        };

        config = {
          # Since 6.18.57 acpi/button is a platform driver, so tiny_power_button (also built by nixpkgs) binds the
          # power button too and sends SIGRTMIN+4 (poweroff) to PID 1 on every notify, including s2idle wakeups.
          boot.blacklistedKernelModules = [ "tiny_power_button" ];

          environment = {
            systemPackages =
              (map (x: x.terminfo) [
                pkgs.alacritty
                pkgs.ghostty
                pkgs.kitty
              ])
              ++ cfg.extraPackages;
          };

          fonts.packages = [
            pkgs.corefonts
            pkgs.vista-fonts
            pkgs.roboto
          ];

          nix = {
            channel.enable = false; # don't use old nix channels

            gc = {
              automatic = true;
              dates = "daily";
              options = "--delete-older-than 30d";
            };

            settings = {
              experimental-features = [
                "nix-command"
                "flakes"
              ];

              use-xdg-base-directories = true;
            }
            # nixpkgs (nixos/modules/config/nix.nix) unconditionally defines
            # substituters/trusted-public-keys with cache.nixos.org, and list
            # options merge by concatenation - so plain values would be appended
            # instead of replacing them. mkForce makes nixSettings authoritative.
            // lib.mapAttrs (_: value: if lib.isList value then lib.mkForce value else value) (
              nixSettings
              // lib.optionalAttrs (!cfg.homelabCache) {
                substituters = [ "https://cache.nixos.org" ];
                trusted-public-keys = [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ];
              }
            );
          };

          nixpkgs.config.allowUnfree = true;

          programs.nix-index-database.comma.enable = true;

          security = {
            # more file descriptors
            pam.loginLimits = [
              {
                domain = "*";
                item = "nofile";
                type = "soft";
                value = "4096";
              }
            ];
            pki.certificates = cfg.trustedRootCertificates;
            sudo = {
              execWheelOnly = true;
              extraConfig = lib.mkAfter ''
                Defaults lecture="never"
              '';
            };
          };

          system = {
            activationScripts = {
              # after binsh: it turns /bin into a symlink to usr/bin and fails if the old /bin holds more than sh
              symlink-bin-bash = lib.stringAfter [ "binsh" ] ''
                ln -sfn /run/current-system/sw/bin/bash /usr/bin/bash
              '';
            };

            autoUpgrade = {
              enable = true;
              flake = "github:deedee-ops/nixlab";
              runGarbageCollection = true;
            };
          };
        };
      };
    features-nixos-core = {
      imports = [
        self.nixosModules.features-nixos-containers
        self.nixosModules.features-nixos-disks
        self.nixosModules.features-nixos-docker
        self.nixosModules.features-nixos-home-manager
        self.nixosModules.features-nixos-locales
        self.nixosModules.features-nixos-secrets
        self.nixosModules.features-nixos-ssh
        self.nixosModules.features-nixos-system
        self.nixosModules.features-nixos-time
        self.nixosModules.features-nixos-user
      ];
    };
    features-nixos-desktop = {
      imports = [
        self.nixosModules.features-nixos-kdeconnect
        self.nixosModules.features-nixos-noctalia-greeter
        self.nixosModules.features-nixos-plymouth
        self.nixosModules.features-nixos-wayland
      ];
    };
  };
}
