{ inputs, ... }:
{
  # Claude Code CLI with the defaults every host wants; host specific instructions go to `instructions`
  flake.homeModules.features-home-claude-code =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.home.claude-code;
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
      options.features.home.claude-code = {
        package = lib.mkOption {
          type = lib.types.package;
          description = "Claude Code package to install.";
          default = inputs.claude-code.packages."${pkgs.stdenv.hostPlatform.system}".default;
          defaultText = lib.literalMD "the `claude-code` flake input";
        };
        instructions = lib.mkOption {
          type = lib.types.path;
          description = "Markdown file with the user-level instructions (CLAUDE.md).";
          example = lib.literalExpression "./claude-context.md";
        };
      };

      config.home = {
        packages = [
          cfg.package
          # token-saving output filter for the agent's Bash tool, see the activation below
          pkgs.rtk
        ];

        file = {
          ".claude/CLAUDE.md".text = builtins.readFile cfg.instructions + "\n@RTK.md\n";
          ".claude/RTK.md".source = rtkInstructions;
        };

        # settings.json stays mutable (Claude Code writes to it), so merge rtk's PreToolUse hook into it;
        # idempotent, no prompts
        activation.rtk-claude-hook = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run --quiet ${lib.getExe pkgs.rtk} init -g --hook-only --auto-patch --no-trust-filters < /dev/null
        '';

        sessionVariables = {
          # updates come from the flake input
          DISABLE_AUTOUPDATER = "1";
          # the Bash tool otherwise runs the login shell (zsh): no word splitting of `$CMD args` and nomatch
          # aborting on unquoted globs like `--include=*.nix` keep breaking bash-style commands
          CLAUDE_CODE_SHELL = lib.getExe pkgs.bashInteractive;
        };
      };
    };
}
