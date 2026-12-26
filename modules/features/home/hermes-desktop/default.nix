{ inputs, ... }:
{
  # Hermes Desktop (Electron), the client for the agents on the hermes host (Settings -> Machines -> SSH,
  # `ajgon@192.168.3.21:22`). It runs the system `ssh` in BatchMode with its own ControlMaster, so the host's
  # ssh config and keys apply. No autostart: it is opened when needed.
  #
  # The package bundles a local `hermes` (HERMES_DESKTOP_HERMES) for the app-managed "Local" machine, state in
  # ~/.hermes. Same flake input as the hermes host, which keeps its own nixpkgs (see features-home-hermes).
  flake.homeModules.features-home-hermes-desktop =
    { pkgs, ... }:
    {
      home.packages = [ inputs.hermes-agent.packages."${pkgs.stdenv.hostPlatform.system}".desktop ];
    };
}
