{ self, ... }:
{
  perSystem =
    { inputs', lib, ... }:
    {
      # Upstream's flake stamps every build as 0.0.0, so plugins with a minimum Hermes version refuse to install
      # (NousResearch/hermes-agent issue 144616): take the version from the release tag the input is pinned to.
      packages.hermes-agent = inputs'.hermes-agent.packages.default.override {
        version = lib.removePrefix "v" (lib.importJSON ../../../../flake.lock)
        .nodes.hermes-agent.original.ref;
      };
    };

  # Hermes Agent (Nous Research): CLI plus the gateway (messaging platforms, cron jobs) as a user service.
  #
  # Only upstream's package is used, not its home-manager module: that one runs the gateway with NoNewPrivileges (no
  # sudo) and a minimal PATH, and its managed mode makes Hermes refuse `hermes setup` / `hermes config set`. Here
  # config.yaml and .env in ~/.hermes stay mutable and belong to Hermes.
  #
  # One-time setup: `hermes setup` (decline its offer to install a gateway service), then `touch ~/.hermes/.env` (logins
  # without an API key don't write it, see readyFile) and `systemctl --user start hermes-agent`.
  flake.homeModules.features-home-hermes =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.home.hermes;
    in
    {
      options.features.home.hermes = {
        package = lib.mkOption {
          type = lib.types.package;
          description = "Hermes Agent package to install.";
          default = self.packages."${pkgs.stdenv.hostPlatform.system}".hermes-agent;
          defaultText = lib.literalMD "the `hermes-agent` flake input, with its release version";
        };
        instructions = lib.mkOption {
          type = lib.types.path;
          description = ''
            Markdown file with the identity and the user-level instructions (SOUL.md). Not AGENTS.md: that one loads
            only in its own directory, and Hermes drops it when its text looks like a prompt injection.
          '';
          example = lib.literalExpression "./hermes-context.md";
        };
        workspace = lib.mkOption {
          type = lib.types.str;
          example = "/home/user/workspace";
          description = "Directory the gateway and its sessions start in.";
        };
        readyFile = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default = ".hermes/.env";
          description = "File relative to the home that exists only after the setup or a restore; the gateway waits for it.";
        };
      };

      config = {
        home = {
          packages = [ cfg.package ];

          file.".hermes/SOUL.md" = {
            source = cfg.instructions;
            # Hermes seeds a default one when it runs first
            force = true;
          };
        };

        # Hermes' own service, from `hermes gateway install` and some setup prompts: it has no NixOS paths in PATH, so jobs
        # find no programs, and while it runs the one below can't start. Masked, so that the install fails instead.
        xdg.configFile."systemd/user/hermes-gateway.service" = {
          source = config.lib.file.mkOutOfStoreSymlink "/dev/null";
          force = true; # replaces an installed one
        };

        # not `hermes-gateway`: Hermes rewrites a unit of that name as its own
        systemd.user.services.hermes-agent = {
          Unit = {
            Description = "Hermes Agent gateway";
            ConditionPathExists = "%h/${cfg.readyFile}";
            StartLimitIntervalSec = 0;
          };
          Service = {
            WorkingDirectory = cfg.workspace;
            Environment = [
              "TERMINAL_CWD=${cfg.workspace}"
              "HERMES_SUPERVISED_CHILD=1"
            ];
            # login shell, so sessions get the full system PATH (incl. sudo wrapper) and session variables
            # --replace: takes over from a gateway that Hermes Desktop or the CLI started in the background meanwhile
            ExecStart = "${lib.getExe pkgs.zsh} -lc 'exec hermes gateway run --replace'";
            Restart = "always";
            RestartSec = 5;
            # 75 = asks to be restarted, 78 = fatal configuration error, retrying won't help
            SuccessExitStatus = 75;
            RestartPreventExitStatus = 78;
            KillMode = "mixed";
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
    };
}
