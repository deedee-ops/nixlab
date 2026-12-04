{
  inputs,
  pkgs,
  lib,
  ...
}:

{
  # where `nix run .#secrets` finds the host secrets (NIXLAB_KDBX is set in enterShell, it needs $HOME)
  env.NIXLAB_KDBX_GROUP = "Homelab/nixlab";

  packages = [
    inputs.deploy-rs.packages."${pkgs.stdenv.hostPlatform.system}".default
    inputs.nixos-anywhere.packages."${pkgs.stdenv.hostPlatform.system}".default

    pkgs.nh
    pkgs.nix-inspect
    pkgs.nix-output-monitor
    pkgs.yq-go
  ];

  languages = {
    nix = {
      enable = true;
      lsp.enable = true;
    };
    lua = {
      enable = true;
      lsp.enable = true;
    };
    shell = {
      enable = true;
      lsp.enable = true;
    };
  };

  git-hooks = {
    excludes = [
      "\\.lock$"
    ];

    hooks = {
      check-case-conflicts.enable = true;
      check-executables-have-shebangs.enable = true;
      check-merge-conflicts.enable = true;
      check-shebang-scripts-are-executable.enable = true;
      end-of-file-fixer.enable = true;
      fix-byte-order-marker.enable = true;
      mixed-line-endings.enable = true;
      # secrets live in KeePassXC (nix run .#secrets), not even encrypted ones may enter the repo
      forbid-secrets = {
        enable = true;
        name = "forbid-secrets";
        entry = "sh -c 'echo \"secrets belong in KeePassXC: $*\" >&2; exit 1' --";
        files = "(\\.sops\\.|\\.(age|enc|kdbx|key|pem)$)";
        language = "system";
      };
      trim-trailing-whitespace.enable = true;

      deadnix.enable = true;
      flake-checker.enable = true;
      statix.enable = true;
      nixfmt.enable = true;

      actionlint = {
        enable = true;
        args = [
          "-config-file"
          ".forgejo/actionlint.yaml"
        ];
        files = ".forgejo/workflows/.+\.yaml";
      };
      check-json.enable = true;
      lua-ls.enable = true;
      shellcheck = {
        enable = true;
        excludes = [
          ".*\.zsh"
          ".envrc"
        ];
      };
      stylua.enable = true;
      yamllint.enable = true;
      zizmor = {
        enable = true;
        args = [
          "-c"
          ".forgejo/zizmor.yaml"
        ];
        name = "zizmor";
        package = pkgs.zizmor;
        entry = "${pkgs.lib.getExe pkgs.zizmor}";
        files = ".forgejo/workflows/.+\.yaml";
      };

      commitizen = {
        enable = true;
        package = pkgs.commitizen.overridePythonAttrs (_: {
          doCheck = false;
        });
      };

      gitleaks.enable = true;
    };
  };

  enterShell = ''
    export NIXLAB_KDBX="''${NIXLAB_KDBX:-$HOME/Sync/keepassxc/Passwords.kdbx}"
    ${lib.getExe pkgs.git} fetch --all
  '';
}
