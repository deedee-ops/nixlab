{ inputs, ... }:
{
  # `claude` with its own view of a few paths in the home directory, for it and everything it starts; needs
  # features-home-claude-code. No sandbox: the rest of the system is the user's as usual. Against mistakes, not
  # evasion: it is the same user, a process started elsewhere (`systemd-run --user`) sees the real files.
  flake.homeModules.features-home-claude-view =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.home.claude-view;
      inHome = path: lib.escapeShellArg "${config.home.homeDirectory}/${path}";
      relativePath = lib.types.strMatching "[^/].*";
      emptyFile = pkgs.writeText "hidden" "";

      wrapper = pkgs.writeShellApplication {
        name = "claude";
        text = ''
          realpath=${lib.getExe' pkgs.coreutils "realpath"}
          args=()

          replace() {
            if [ ! -d "$2" ]; then
              echo "claude: $2, which replaces $1, is missing" >&2
              exit 1
            fi
            ${lib.getExe' pkgs.coreutils "mkdir"} -p "$1"
            args+=(--bind "$("$realpath" "$2")" "$("$realpath" "$1")")
          }

          hide() {
            local target
            # mounts can't follow symlinks (sops secrets are some)
            target="$("$realpath" -e "$1" 2>/dev/null)" || return 0
            if [ -d "$target" ]; then
              args+=(--perms 0700 --tmpfs "$target")
            else
              args+=(--ro-bind ${emptyFile} "$target")
            fi
          }

          ${lib.concatMapStrings (path: ''
            hide ${inHome path}
          '') cfg.hide}
          ${lib.concatStrings (
            lib.mapAttrsToList (path: replacement: ''
              replace ${inHome path} ${inHome replacement}
            '') cfg.replace
          )}
          exec ${lib.getExe pkgs.bubblewrap} --dev-bind / / "''${args[@]}" -- ${lib.getExe cfg.package} "$@"
        '';
      };
    in
    {
      options.features.home.claude-view = {
        package = lib.mkOption {
          type = lib.types.package;
          description = "Claude Code package to wrap.";
          default = inputs.claude-code.packages."${pkgs.stdenv.hostPlatform.system}".default;
          defaultText = lib.literalMD "the `claude-code` flake input";
        };
        replace = lib.mkOption {
          type = lib.types.attrsOf relativePath;
          description = ''
            Directories, relative to home, to the ones Claude sees in their place. It doesn't start when a replacement
            is missing.
          '';
          default = { };
          example = {
            ".config/kube" = ".claude/replaces/kube";
          };
        };
        hide = lib.mkOption {
          type = lib.types.listOf relativePath;
          description = ''
            Files and directories, relative to home, which Claude finds empty; missing ones are skipped. Prefer
            directories: a hidden file recreated while Claude runs becomes visible to it.
          '';
          default = [ ];
          example = [ ".config/some-tool" ];
        };
      };

      config.features.home.claude-code.package = wrapper;
    };
}
