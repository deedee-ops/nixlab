{ self, ... }:
{
  # shared with the netboot installer (modules/images/netboot.nix)
  flake.sshKeys.ajgon = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOrBLT88ZZ+lO8hHcj+4jqtor79OLhQZcDWF98kkWkfn personal"
    # liadtop's daily YubiKey (touch only); its handle is liadtop's KeePassXC ssh/privateKey override
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIEQJboRblOcX1yyKqhpjg7GRcuY+raFbvS/o/ELGjZm3AAAABHNzaDo= liadtop-nano"
  ];

  flake.nixosModules = {
    hosts-common =
      { config, lib, ... }:
      let
        user = config.features.nixos.user.name;
      in
      {
        imports = [
          self.nixosModules.features-nixos-core

          self.nixosModules.theme
        ];

        features.nixos = {
          docker.username = user;

          home-manager = {
            username = user;
            modules = [
              self.homeModules.features-home

              self.homeModules.theme
            ];
          };

          ssh.authorizedKeys.${user} = self.sshKeys.ajgon;

          system.trustedRootCertificates = [
            (builtins.readFile ../../assets/ca-ec384.crt)
          ];

          user.name = lib.mkDefault "ajgon";
        };
      };

    hosts-common-desktop =
      { config, pkgs, ... }:
      let
        user = config.features.nixos.user.name;
        qrcpPort = 55555;
      in
      {
        imports = [
          self.nixosModules.features-nixos-audio
          self.nixosModules.features-nixos-desktop
          self.nixosModules.features-nixos-rustdesk-client
        ];

        networking.firewall.allowedTCPPorts = [ qrcpPort ];

        # Whonix/Kicksecure generic machine-id: identical on every install, so it can't fingerprint the host.
        environment.etc.machine-id = {
          text = "b08dfa6083e7567a1921a715000001fb\n";
          mode = "0444";
        };

        # Moonlander: hidraw access for WebHID (Oryx, typ.ing) and Keymapp
        hardware.keyboard.zsa.enable = true;

        # YubiKey PIV (age-plugin-yubikey, kdbx-breakglass app)
        services.pcscd.enable = true;

        features.nixos = {
          audio.musicModeOnPlayback = true;

          home-manager.modules = [
            self.homeModules.features-home-console
            self.homeModules.features-home-gui

            self.homeModules.features-home-dosbox
            self.homeModules.features-home-frpc
            self.homeModules.features-home-talos
          ];

          system.trustedRootCertificates = [ (builtins.readFile ../../assets/ca-work.crt) ];

          user.extraDirectories = [ "/mnt" ];
        };

        home-manager.users.${user} = {
          features.home = {
            # homelab work happens on the claude host; the desktops keep only Claude Desktop
            claude.includeDesktop = true;

            dosbox.savePath = "/home/${user}/Sync/retrosaves/dosbox-x";

            gnupg.pinentryPackage = pkgs.pinentry-qt;

            # the admin kubeconfig stays in KeePassXC (break-glass): kubectl logs in through Pocket ID + YubiKey
            kubernetes = {
              oidc = {
                name = "deedee";
                server = "https://deedee.internal:6443";
                certificateAuthority = ../../assets/deedee-kube-ca.crt;
                issuerUrl = "https://id.ajgon.casa";
                clientId = "edd634bd-3a62-4498-8f21-3b1ead10299f";
              };
            };

            niri = {
              launcher = "vicinae";
              terminal = "kitty";
            };

            zsh.qrcp.port = qrcpPort;
          };

          programs.ssh.settings = {
            # private
            "git.ajgon.casa" = {
              ForwardAgent = false;
              HostName = "git.ajgon.casa";
              IdentitiesOnly = true;
              Port = 22;
              User = "git";
            };
            # mandark (internet-facing edge) answers ssh only over the tailnet (home-ops
            # tailscale_ssh_only). Agent forwarding stays off: root there must not get to use it.
            # Same host key either way, so both share one known_hosts entry.
            mandark-nas = {
              # off the tailnet, through the NAS subnet router; the NAS doesn't take tailnet DNS,
              # so the address, not the MagicDNS name (needs TCP forwarding on the TrueNAS sshd)
              ForwardAgent = false;
              HostKeyAlias = "mandark";
              HostName = "100.113.15.15";
              IdentitiesOnly = true;
              Port = 22;
              ProxyJump = "nas";
              User = "ajgon";
            };
            mandark-tnet = {
              ForwardAgent = false;
              HostKeyAlias = "mandark";
              HostName = "mandark";
              IdentitiesOnly = true;
              Port = 22;
              User = "ajgon";
            };
            nas = {
              ForwardAgent = false;
              HostName = "nas.internal";
              IdentitiesOnly = true;
              Port = 22;
              User = "ajgon";
            };

            # public
            "github.com" = {
              ForwardAgent = false;
              HostName = "github.com";
              IdentitiesOnly = true;
              Port = 22;
              User = "git";
            };
          };
        };
      };
  };
}
