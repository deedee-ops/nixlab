{ inputs, ... }:
{
  # Unsandboxed Claude Code box: the agent runs as the primary user with passwordless root.
  # Sessions are served via Remote Control (claude.ai/code, Claude desktop and mobile apps),
  # files attached there are downloaded onto this machine.
  flake.nixosModules.hosts-claude-claude =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      username = config.features.nixos.user.name;
      workspace = "/home/${username}/workspace";
      claudePkg = inputs.claude-code.packages."${pkgs.stdenv.hostPlatform.system}".default;
      # RTK.md (the agent-facing notes about rtk) is built into the binary; `rtk init -g` can't write it on the
      # host because it also appends `@RTK.md` to the read-only CLAUDE.md, so render it at build time instead
      rtkInstructions = pkgs.runCommand "rtk-claude-instructions" { } ''
        export HOME=$PWD XDG_CONFIG_HOME=$PWD/.config XDG_DATA_HOME=$PWD/.local/share
        mkdir .claude
        ${lib.getExe pkgs.rtk} init -g --auto-patch --no-trust-filters < /dev/null > /dev/null
        cp .claude/RTK.md $out
      '';
    in
    {
      security.sudo.wheelNeedsPassword = false;

      # run prebuilt binaries fetched by agents (pip/npm wheels, Claude Desktop SSH engine etc.)
      programs.nix-ld.enable = true;

      # start the remote control server at boot, without a login session
      users.users."${username}" = {
        linger = true;
        extraGroups = [ "adbusers" ];
      };

      users.groups.adbusers = { };
      services.udev.extraRules = ''
        SUBSYSTEM=="usb", ENV{ID_DEBUG_APPLIANCE}=="android", GROUP="adbusers", MODE="0660"
      '';

      systemd.tmpfiles.rules = [
        "d ${workspace} 0755 ${username} users -"
      ];

      environment.systemPackages = [
        claudePkg
        # token-saving output filter for the agent's Bash tool, see the HM activation below
        pkgs.rtk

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
            "features/home/claude/configs/talosconfig".mode = "0600";
            # read-only key, see claude-context.md
            "features/home/claude/configs/unifiApiKey" = {
              mode = "0600";
              path = "${config.xdg.configHome}/unifi/api-key";
            };
          };

          home = {
            file = {
              ".claude/CLAUDE.md".text = builtins.readFile ./claude-context.md + "\n@RTK.md\n";
              ".claude/RTK.md".source = rtkInstructions;
            };

            # settings.json stays mutable (Claude Code writes to it), so merge rtk's PreToolUse hook into it;
            # idempotent, no prompts
            activation.rtk-claude-hook = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run --quiet ${lib.getExe pkgs.rtk} init -g --hook-only --auto-patch --no-trust-filters < /dev/null
            '';

            sessionVariables = {
              # set by features-home-telemetry; tools change behaviour under CI (non-interactive modes, different
              # defaults, skipped steps), which surprises the agent - null drops it from the session entirely
              CI = lib.mkForce null;
              # also from features-home-telemetry, but not a telemetry switch - it blocks all Hugging Face downloads
              HF_HUB_OFFLINE = lib.mkForce null;
              # updates come from the flake input
              DISABLE_AUTOUPDATER = "1";
              # the Bash tool otherwise runs the login shell (zsh): no word splitting of `$CMD args` and nomatch
              # aborting on unquoted globs like `--include=*.nix` keep breaking bash-style commands
              CLAUDE_CODE_SHELL = lib.getExe pkgs.bashInteractive;
              # uv defaults to nixpkgs' python, which bypasses nix-ld, so manylinux wheels can't find libz,
              # libstdc++ etc.; uv-managed builds run through nix-ld and get its libraries
              UV_PYTHON_PREFERENCE = "only-managed";
              TALOSCONFIG = config.sops.secrets."features/home/claude/configs/talosconfig".path;
            };

            shellAliases.claude = "claude --dangerously-skip-permissions";
          };

          # One-time setup, over SSH in ${workspace}: run `claude` to log in, trust the directory and accept
          # the bypass permissions warning, then `claude remote-control` to accept the Remote Control prompt.
          systemd.user =
            let
              # remote control re-registers the environment recorded here on start; sessions are bound to the
              # environment, so losing this file orphans every chat in the claude.ai / desktop UI
              pointer = "${config.home.homeDirectory}/.claude/projects/${
                lib.replaceStrings [ "/" ] [ "-" ] workspace
              }/bridge-pointer.json";
              stateDir = "${config.xdg.stateHome}/claude-remote-control";
              pointerBackup = "${stateDir}/bridge-pointer.json";
              debugLog = "${stateDir}/debug.log";
              preStart = pkgs.writeShellScript "claude-remote-control-pre" ''
                mkdir -p ${lib.escapeShellArg (dirOf pointerBackup)}
                if [ ! -e ${lib.escapeShellArg pointer} ] && [ -e ${lib.escapeShellArg pointerBackup} ]; then
                  mkdir -p ${lib.escapeShellArg (dirOf pointer)}
                  cp ${lib.escapeShellArg pointerBackup} ${lib.escapeShellArg pointer}
                fi
                # keep the previous run's log for post-mortems, the debug log is unbounded otherwise
                if [ -e ${lib.escapeShellArg debugLog} ]; then
                  mv ${lib.escapeShellArg debugLog} ${lib.escapeShellArg "${debugLog}.1"}
                fi
              '';
              postStop = pkgs.writeShellScript "claude-remote-control-post" ''
                if [ -e ${lib.escapeShellArg pointer} ]; then
                  cp ${lib.escapeShellArg pointer} ${lib.escapeShellArg pointerBackup}
                fi
              '';
              # --debug-file is passed on to every spawned session, each writes its own debug-<session>.log
              cleanup = pkgs.writeShellScript "claude-remote-control-cleanup" ''
                ${lib.getExe' pkgs.findutils "find"} ${lib.escapeShellArg stateDir} -maxdepth 1 -type f \
                  -name 'debug-*.log' -mtime +14 -delete
              '';
            in
            {
              services.claude-remote-control-cleanup = {
                Unit.Description = "Remove old Claude Code Remote Control session debug logs";
                Service = {
                  Type = "oneshot";
                  ExecStart = "${cleanup}";
                };
              };
              timers.claude-remote-control-cleanup = {
                Timer = {
                  OnCalendar = "daily";
                  Persistent = true;
                };
                Install.WantedBy = [ "timers.target" ];
              };

              services.claude-remote-control = {
                Unit = {
                  Description = "Claude Code Remote Control server";
                  StartLimitIntervalSec = 0;
                };
                Service = {
                  WorkingDirectory = workspace;
                  ExecStartPre = "${preStart}";
                  ExecStopPost = "${postStop}";
                  # login shell, so sessions get the full system PATH (incl. sudo wrapper) and session variables;
                  # the debug log records why registration failed or got a new environment (stdout is discarded)
                  ExecStart = "${lib.getExe pkgs.zsh} -lc 'exec claude remote-control --name claude --permission-mode bypassPermissions --debug-file ${debugLog}'";
                  Restart = "always";
                  RestartSec = 30;
                  # the status UI redraws every second, which would flood the journal; errors still go to stderr
                  StandardOutput = "null";
                  # stop like Ctrl+C - on SIGTERM only the pre-created session is resumed, sessions started from the UI are lost
                  KillSignal = "SIGINT";
                };
                Install.WantedBy = [ "default.target" ];
              };
            };
        };
    };
}
