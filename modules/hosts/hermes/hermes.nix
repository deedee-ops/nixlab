{ self, ... }:
{
  # Unsandboxed Hermes Agent box, the counterpart of the claude host, see features-nixos-agent.
  flake.nixosModules.hosts-hermes-hermes =
    { config, pkgs, ... }:
    let
      username = config.features.nixos.user.name;
    in
    {
      imports = [ self.nixosModules.features-nixos-agent ];

      features.nixos = {
        agent = {
          harness = "hermes";
          backup = {
            inherit (config.home-manager.users."${username}".features.home.hermes) readyFile;
            exclude = [
              ".hermes/.disk_reserve"
              ".hermes/cache"
            ];
          };
        };

        home-manager.modules = [ self.homeModules.features-home-hermes ];
      };

      # mail client for the agent; Hermes' bundled himalaya skill still documents the v1 CLI and config
      environment.systemPackages = [ pkgs.himalaya ];

      home-manager.users."${username}".features.home.hermes = {
        instructions = ./hermes-context.md;
        inherit (config.features.nixos.agent) workspace;
      };
    };
}
