{
  self,
  inputs,
  config,
  ...
}:
let
  inherit (config.hosts.work.container) localAddress;
in
{
  # Work box: a systemd-nspawn container on liadtop (hosts.work.container, features-nixos-containers). It reaches only
  # the internet and, through its VPN, the corporate network; the host reaches it over ssh and squid.
  flake.nixosModules.hosts-work-configuration =
    {
      config,
      pkgs,
      ...
    }:
    let
      primaryUser = config.features.nixos.user.name;
      zshSecret = config.sops.secrets."features/home/zsh/extraConfig".path;
    in
    {
      imports = [
        self.nixosModules.hardware-nspawn-container

        self.nixosModules.features-nixos-openconnect
        self.nixosModules.features-nixos-squid
      ];

      sops.secrets."features/home/zsh/extraConfig" = {
        inherit (config.users.users."${primaryUser}") group;
        owner = config.users.users."${primaryUser}".name;
        mode = "0400";
      };

      features = {
        nixos = {
          # nothing from the shared group reaches a work machine; everything comes from the work group
          home-manager.modules = [
            self.homeModules.features-home-atuin
            self.homeModules.features-home-bat
            self.homeModules.features-home-btop
            self.homeModules.features-home-claude-view
            self.homeModules.features-home-direnv
            self.homeModules.features-home-git
            self.homeModules.features-home-gnupg
            self.homeModules.features-home-kubernetes
            self.homeModules.features-home-neovim
            self.homeModules.features-home-shell
            self.homeModules.features-home-ssh
            self.homeModules.features-home-wakatime
            self.homeModules.features-home-yazi
            self.homeModules.features-home-zellij
            self.homeModules.features-home-zsh
          ];

          secrets.useShared = false;

          openconnect = {
            keepaliveHost = "http://10.3.71.36";
          };

          squid = {
            listenAddress = localAddress;
            basicAuth = true;
          };

          system = {
            # nix here talks to liadtop's daemon, which substitutes from its own caches: an untrusted client asking
            # for any other substituter gets none at all (everything builds from source). The container itself
            # never reaches nix.ajgon.casa, liadtop does.
            homelabCache = true;

            trustedRootCertificates = [ (builtins.readFile ../../../assets/ca-work.crt) ];

            extraPackages = [
              pkgs.curl
              pkgs.fd
              pkgs.git
              pkgs.wakatime-cli # otherwise the neovim plugin downloads its own
              pkgs.gnumake
              pkgs.yq-go

              pkgs.gopls.go
              pkgs.delve
              pkgs.golangci-lint
              pkgs.gopls
              pkgs.gotools
              pkgs.nodejs
              pkgs.pnpm

              pkgs.argocd
              pkgs.cilium-cli
              pkgs.fluxcd
              pkgs.hubble
              pkgs.kubernetes-helm
              pkgs.talosctl

              pkgs.sshpass
              (inputs.nixpkgs-legacy.legacyPackages."${pkgs.stdenv.hostPlatform.system}".python311.withPackages
                (python-pkgs: [
                  python-pkgs.ansible
                  python-pkgs.ansible-core
                  python-pkgs.github3-py
                  python-pkgs.jmespath
                  python-pkgs.passlib
                  python-pkgs.pycryptodome
                  python-pkgs.pymysql
                  python-pkgs.pyvmomi
                ])
              )
            ];
          };
        };
      };

      networking = {
        hostName = "work";
        firewall.interfaces.eth0.allowedTCPPorts = [
          22
          3128
        ];
      };

      services = {
        # only on the link to liadtop, never on the VPN
        openssh = {
          openFirewall = false;
          listenAddresses = [
            {
              addr = localAddress;
              port = 22;
            }
          ];
        };

        resolved.settings.Resolve.FallbackDNS = [
          "9.9.9.9"
          "149.112.112.10"
        ];
      };

      # the Projects image on liadtop is owned by idBase + 1000
      users.users."${primaryUser}".uid = 1000;

      # the Projects mount point is created before the user exists, which may leave home owned by root
      systemd.tmpfiles.rules = [
        "z /home/${primaryUser} 0700 ${primaryUser} users -"
      ];

      home-manager.users."${primaryUser}" = {
        sops.secrets."features/home/claude/configs/kubeconfig" = {
          mode = "0600";
          path = "/home/${primaryUser}/.claude/replaces/kube/config";
        };

        home = {
          file.".claude/CLAUDE.md".source = ./claude-context.md;
          sessionVariables.DISABLE_AUTOUPDATER = "1"; # updates come from the flake input
        };

        features.home = {
          # local history only: the sync key would decrypt every host's history
          atuin.sync = false;

          # Claude gets its own kubeconfig, never the user's
          claude-view = {
            package = inputs.claude-code.packages."${pkgs.stdenv.hostPlatform.system}".default;
            replace.".config/kube" = ".claude/replaces/kube";
            hide = [ ".config/sops-nix/secrets/features/home/kubernetes" ];
          };

          gnupg.publicKeys = [ ./work.gpg ];

          # through liadtop (hosts.work.container.proxies), which holds the key
          wakatime = {
            apiUrl = "http://127.0.0.1:8480/api";
            proxyAddsKey = true;
          };

          # no nix access token on a work machine
          nix.accessTokens = false;

          zsh = {
            promptColor = "blue";
            # every interactive shell, so every zellij pane (zellij starts on login and hides the login
            # output); openconnect's tun device is up only while the tunnel is
            extraConfig = ''
              source ${zshSecret}

              if [[ -n "$(ip link show up type tun 2>/dev/null)" ]]; then
                print "VPN Network: \e[32mACTIVE\e[0m"
              else
                print "VPN Network: \e[1;91mDISCONNECTED\e[0m"
              fi
            '';
          };
        };

        programs.ssh.settings."Host *" = {
          ForwardAgent = false;
          IdentitiesOnly = true;
          Port = 22;
          StrictHostKeyChecking = "accept-new";
          SetEnv = {
            TERM = "xterm-256color";
          };
          HostkeyAlgorithms = "+ssh-rsa";
          PubkeyAcceptedAlgorithms = "+ssh-rsa";
        };
      };

      system.stateVersion = "25.11";
    };
}
