{ self, ... }:
{
  # Unsandboxed Claude Code box, see features-nixos-agent. Sessions are served via Remote Control (claude.ai/code,
  # Claude desktop and mobile apps), files attached there are downloaded onto this machine.
  flake.nixosModules.hosts-claude-claude =
    { config, ... }:
    {
      imports = [ self.nixosModules.features-nixos-agent ];

      features.nixos = {
        agent = {
          harness = "claude";
          backup = {
            readyFile = ".claude/.credentials.json";
            exclude = [
              "workspace/ProsperoStore/.deps"
              "workspace/ProsperoStore/build"
              "workspace/ProsperoStore/dist"
              "workspace/forks/quik/*/build"
            ];
          };
        };

        home-manager.modules = [
          self.homeModules.features-home-claude-code
          self.homeModules.features-home-claude-remote-control
        ];
      };

      home-manager.users."${config.features.nixos.user.name}" = {
        home.shellAliases.claude = "claude --dangerously-skip-permissions";

        features.home = {
          claude-code.instructions = ./claude-context.md;
          claude-remote-control = {
            name = "claude";
            inherit (config.features.nixos.agent) workspace;
          };
        };
      };
    };
}
