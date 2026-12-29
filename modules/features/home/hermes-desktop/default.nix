{ inputs, self, ... }:
{
  # Hermes Desktop (Electron), the client for the agents on the hermes host through its gateway,
  # https://hermes.ajgon.casa. Starts with the session.
  #
  # The package bundles a local `hermes` (HERMES_DESKTOP_HERMES) for the app-managed "Local" machine, state in
  # ~/.hermes. Same package as the hermes host, which keeps its own nixpkgs (see features-home-hermes).
  flake.homeModules.features-home-hermes-desktop =
    {
      config,
      lib,
      osConfig ? null,
      pkgs,
      ...
    }:
    let
      # The Inbox lists only the active agent's results. The patch is NousResearch/hermes-agent PR 170051 (all agents of
      # the connected machine) without its tests: drop it once a release has it.
      hermesPkg =
        self.packages."${pkgs.stdenv.hostPlatform.system}".hermes-agent.hermesDesktop.override
          (old: {
            hermesNpmLib = old.hermesNpmLib // {
              buildPnpmPackage =
                args: old.hermesNpmLib.buildPnpmPackage (args // { patches = [ ./inbox-all-agents.patch ]; });
            };
          });
      claudeDesktop = config.features.home.claude.includeDesktop or false;
      niri = osConfig.programs.niri.package or null;
      # niri puts a new column right of the active one, and both share 3-ai-agent: open after Claude's window
      # exists (not just its process), so Claude ends up on the left. Gives up after 30 s.
      waitForClaude = pkgs.writeShellScript "hermes-desktop-wait-for-claude" ''
        for _ in $(seq 30); do
          ${lib.getExe niri} msg --json windows | ${lib.getExe pkgs.jq} -e 'any(.app_id == "com.anthropic.Claude")' \
            >/dev/null && exit 0
          sleep 1
        done
      '';
      taskSend = pkgs.writers.writePython3Bin "hermes-task-send" {
        libraries = [ pkgs.python3Packages.websockets ];
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./task-send.py);
    in
    {
      options.features.home.hermes-desktop.taskInboxPackage = lib.mkOption {
        type = lib.types.package;
        description = "`hermes-task-inbox` script: asks for a line of text and sends it to planner's TASK INBOX chat.";
        readOnly = true;
        default = pkgs.writeShellApplication {
          name = "hermes-task-inbox";
          runtimeInputs = [
            inputs.vicinae.packages.${pkgs.stdenv.hostPlatform.system}.default
            pkgs.coreutils
            pkgs.libnotify
            pkgs.util-linux
            taskSend
          ];
          runtimeEnv = {
            HERMES_URL = "wss://hermes.ajgon.casa";
            HERMES_AGENT = "planner";
            HERMES_CHAT = "TASK INBOX";
            HERMES_TOKEN_FILE = config.sops.secrets."features/home/hermes-desktop/sessionToken".path;
          };
          text = builtins.readFile ./task-inbox.sh;
        };
      };

      config = {
        # HERMES_DASHBOARD_SESSION_TOKEN from ~/.hermes/.env on the hermes host: full control of Hermes, never expires
        sops.secrets."features/home/hermes-desktop/sessionToken" = { };

        home.packages = [
          hermesPkg
          config.features.home.hermes-desktop.taskInboxPackage
        ];

        systemd.user.services = lib.mkMerge [
          (lib.mkGuiStartupService {
            package = hermesPkg;
            preStart = lib.optional (claudeDesktop && niri != null) "-${waitForClaude}";
          })
          (lib.optionalAttrs claudeDesktop {
            "${hermesPkg.pname}".Unit.After = [ "claude-desktop.service" ];
          })
        ];
      };
    };
}
