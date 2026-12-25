{ self, ... }:
{
  # Box fully controlled by an unsandboxed AI agent (hosts claude, hermes): it runs as the primary user with passwordless
  # root. Holds everything that doesn't depend on the harness: tooling, homelab access, offsite backup of the home.
  flake.nixosModules.features-nixos-agent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.agent;
      username = config.features.nixos.user.name;
      home = "/home/${username}";
      # each host has its own copies in its own KeePassXC group, never in `shared`
      secretsPrefix = "features/home/${cfg.harness}/configs";
      # independent repositories, half an hour apart: one region failing doesn't affect the other
      backupRegions = {
        eu = "*:00";
        us = "*:30";
      };
      forEachRegion = f: lib.mapAttrs' f backupRegions;
    in
    {
      options.features.nixos.agent = {
        harness = lib.mkOption {
          type = lib.types.str;
          example = "claude";
          description = "Name of the agent harness, names its secrets `features/home/<harness>/configs/*`.";
        };
        workspace = lib.mkOption {
          type = lib.types.str;
          default = "${home}/workspace";
          defaultText = lib.literalExpression ''"/home/''${config.features.nixos.user.name}/workspace"'';
          description = "Directory the agent works in.";
        };
        backup = {
          readyFile = lib.mkOption {
            type = lib.types.str;
            example = ".claude/.credentials.json";
            description = ''
              File relative to the home that exists only once the harness is set up or restored. Backups are skipped
              without it: a freshly bootstrapped box must not push an empty home as the latest snapshot.
            '';
          };
          exclude = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "workspace/project/build" ];
            description = "Big or regenerable paths relative to the home, on top of the common ones.";
          };
        };
      };

      config = {
        security.sudo.wheelNeedsPassword = false;

        # run prebuilt binaries fetched by agents (pip/npm wheels, Claude Desktop SSH engine etc.)
        programs.nix-ld.enable = true;

        # start the agent's user services at boot, without a login session
        users.users."${username}" = {
          linger = true;
          extraGroups = [ "adbusers" ];
        };

        users.groups.adbusers = { };
        services.udev.extraRules = ''
          SUBSYSTEM=="usb", ENV{ID_DEBUG_APPLIANCE}=="android", GROUP="adbusers", MODE="0660"
        '';

        systemd.tmpfiles.rules = [
          "d ${cfg.workspace} 0755 ${username} users -"
          # big or regenerable files that must not go offsite
          "d ${home}/scratch 0755 ${username} users -"
        ];

        features.nixos = {
          system.homelabCache = true;

          # passwordless sudo makes the docker group no extra privilege here; kind/dind tests want the root daemon
          docker.rootless = false;

          home-manager.modules = [
            self.homeModules.features-home-bat
            self.homeModules.features-home-btop
            self.homeModules.features-home-direnv
            self.homeModules.features-home-git
            self.homeModules.features-home-kubernetes
            self.homeModules.features-home-shell
            self.homeModules.features-home-ssh
            self.homeModules.features-home-yazi
            self.homeModules.features-home-zellij
            self.homeModules.features-home-zsh
          ];

          # the box is fully controlled by an agent, so it must never receive shared secrets: every secret its
          # modules use (e.g. its own ssh key with per-repo forgejo access) comes from its own KeePassXC group
          secrets = {
            useShared = false;
            # no-scope GitHub token (API rate limits only), one copy for every host
            sharedAllow = [ "features/home/shell/nix/accessTokens" ];
          };
        };

        environment.systemPackages = [
          # languages and build tooling
          (pkgs.python3.withPackages (
            python-pkgs: with python-pkgs; [
              beautifulsoup4
              httpx
              jsonschema
              matplotlib
              numpy
              pandas
              pillow
              pip
              pyyaml
              requests
            ]
          ))
          pkgs.cargo
          pkgs.cmake
          pkgs.gcc
          pkgs.gdb
          pkgs.gnumake
          pkgs.hyperfine
          pkgs.nodejs
          pkgs.pkg-config
          pkgs.pnpm
          pkgs.rustc
          pkgs.uv

          # go - toolchain taken from gopls, so `go` matches the version gopls/golangci-lint/govulncheck are
          # built with (nixpkgs' default `go` lags behind, and these refuse modules newer than their own toolchain)
          pkgs.gopls.go
          pkgs.delve
          pkgs.gofumpt
          pkgs.golangci-lint
          pkgs.gopls
          pkgs.gotestsum
          pkgs.gotools
          pkgs.govulncheck

          # linters and formatters
          pkgs.actionlint
          pkgs.ansible-lint
          pkgs.check-jsonschema
          pkgs.commitizen
          pkgs.deadnix
          # also on PATH for home-ops' lint-secrets hook, which calls a bare `gitleaks` outside devenv
          pkgs.gitleaks
          pkgs.hadolint
          pkgs.markdownlint-cli2
          pkgs.nixfmt
          pkgs.ruff
          pkgs.shfmt
          pkgs.statix
          pkgs.yamlfmt
          pkgs.yamllint
          pkgs.zizmor

          # general cli
          pkgs.fd
          pkgs.file
          pkgs.gh
          pkgs.git
          pkgs.git-lfs
          pkgs.htop
          pkgs.just
          pkgs.lsof
          pkgs.minijinja
          pkgs.nix-diff
          pkgs.p7zip
          pkgs.prek
          pkgs.pv
          pkgs.rsync
          pkgs.shellcheck
          pkgs.sqlite
          pkgs.strace
          pkgs.tree
          pkgs.unzip
          pkgs.xxd
          pkgs.yq-go
          pkgs.zip

          # documents and media
          pkgs.chromium
          pkgs.ffmpeg
          pkgs.imagemagick
          pkgs.pandoc
          pkgs.poppler-utils

          # network
          pkgs.dnsutils
          pkgs.ethtool
          pkgs.iw
          pkgs.mtr
          pkgs.iperf3
          pkgs.nmap
          pkgs.socat
          pkgs.tcpdump
          pkgs.wirelesstools

          # hardware
          pkgs.android-tools
          pkgs.dmidecode
          pkgs.lm_sensors
          pkgs.lshw
          pkgs.nvme-cli
          pkgs.pciutils
          pkgs.smartmontools
          pkgs.usbutils

          # homelab
          pkgs.cilium-cli
          pkgs.crane
          pkgs.fluxcd
          pkgs.hubble
          pkgs.kind
          pkgs.kubeconform
          pkgs.kubernetes-helm
          pkgs.kustomize
          # promtool
          pkgs.prometheus.cli
          pkgs.regclient
          pkgs.renovate
          pkgs.talosctl

          # secrets - decrypting this host's sops file (/var/lib/nixlab) with the host ssh key
          pkgs.age
          pkgs.sops
          pkgs.ssh-to-age
        ];

        home-manager.users."${username}" =
          { config, lib, ... }:
          {
            sops.secrets = {
              "${secretsPrefix}/talosconfig".mode = "0600";
              # read-only key, see the host's *-context.md
              "${secretsPrefix}/unifiApiKey" = {
                mode = "0600";
                path = "${config.xdg.configHome}/unifi/api-key";
              };
            };

            home.sessionVariables = {
              # set by features-home-telemetry; tools change behaviour under CI (non-interactive modes, different
              # defaults, skipped steps), which surprises the agent - null drops it from the session entirely
              CI = lib.mkForce null;
              # also from features-home-telemetry, but not a telemetry switch - it blocks all Hugging Face downloads
              HF_HUB_OFFLINE = lib.mkForce null;
              # uv defaults to nixpkgs' python, which bypasses nix-ld, so manylinux wheels can't find libz,
              # libstdc++ etc.; uv-managed builds run through nix-ld and get its libraries
              UV_PYTHON_PREFERENCE = "only-managed";
              TALOSCONFIG = config.sops.secrets."${secretsPrefix}/talosconfig".path;
            };
          };

        # Offsite copy of the agent's home for a full loss of the site; the VM image itself is backed up by PBS on the
        # NAS. Everything else on the box comes from this flake and KeePassXC. Restore steps: the host's RESTORE.md
        sops.secrets = {
          # encrypts both repositories
          "features/backups/password" = { };
        }
        # RESTIC_REPOSITORY=rest:https://<user>:<password>@<id>.repo.borgbase.com
        // forEachRegion (region: _: lib.nameValuePair "features/backups/repo-borgbase-${region}/env" { });

        services.restic.backups = forEachRegion (
          region: onCalendar:
          lib.nameValuePair "home-borgbase-${region}" {
            environmentFile = config.sops.secrets."features/backups/repo-borgbase-${region}/env".path;
            passwordFile = config.sops.secrets."features/backups/password".path;
            initialize = true;

            # the whole home minus excludes, so state in new places is not missed
            paths = [ home ];
            exclude = [
              "${home}/scratch"
              "${home}/core.*"
              "${home}/.cache"
              "${home}/.npm"
              "${home}/.config/ansible/tmp"
              "${home}/.config/krew"
              "${home}/.local/share/go"
              "${home}/.local/share/uv"
            ]
            ++ map (path: "${home}/${path}") cfg.backup.exclude
            ++ [
              # rendered by sops-nix on each host
              "${home}/.config/sops-nix"
              # sockets of live ssh logins
              "${home}/.ssh/agent"
              "__pycache__"
              ".devenv"
              ".direnv"
              ".venv"
              "node_modules"
            ];
            extraBackupArgs = [
              "--exclude-caches"
              "--exclude-if-present=.nobackup"
              "--one-file-system"
              "--skip-if-unchanged"
            ];

            # no pruneOpts: the repositories are append-only (BorgBase rejects deletes), so the agent can't destroy its
            # own backups; old snapshots are pruned by hand from a trusted machine

            timerConfig = {
              # hourly keeps logins fresh (the Claude one and its Remote Control pointer go stale in hours)
              OnCalendar = onCalendar;
              RandomizedDelaySec = "5m";
              Persistent = true;
            };
          }
        );

        systemd.services = forEachRegion (
          region: _:
          lib.nameValuePair "restic-backups-home-borgbase-${region}" {
            unitConfig.ConditionPathExists = "${home}/${cfg.backup.readyFile}";
            serviceConfig = {
              # 3 = snapshot saved, but some file vanished while reading (sessions write all the time)
              SuccessExitStatus = [ 3 ];
              Nice = 10;
              IOSchedulingClass = "idle";
            };
          }
        );
      };
    };
}
