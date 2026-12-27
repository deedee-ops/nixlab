{ inputs, ... }:
{
  # Hermes Desktop (Electron), the client for the agents on the hermes host (Settings -> Machines -> SSH,
  # `ajgon@192.168.3.21:22`). It runs the system `ssh` in BatchMode with its own ControlMaster, so the host's
  # ssh config and keys apply. Starts with the session.
  #
  # The package bundles a local `hermes` (HERMES_DESKTOP_HERMES) for the app-managed "Local" machine, state in
  # ~/.hermes. Same flake input as the hermes host, which keeps its own nixpkgs (see features-home-hermes).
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
        inputs.hermes-agent.packages."${pkgs.stdenv.hostPlatform.system}".desktop.override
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
    in
    {
      home.packages = [ hermesPkg ];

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
}
