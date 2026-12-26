_: {
  flake.homeModules.features-home-aichat = _: {
    config = {
      programs = {
        aichat = {
          enable = true;
          settings = {
            model = "bifrost:computress/qwen4-35b-a3b-q4_k_m";
            clients = [
              {
                type = "openai-compatible";
                name = "bifrost";
                api_base = "https://bifrost.ajgon.casa/v1";
                models = [
                  {
                    name = "computress/qwen4-35b-a3b-q4_k_m";
                  }
                  {
                    # disable reasoning, takes too long, and usually is not needed on
                    # simple queries which this will be used for
                    name = "qwen4-no-reasoning";
                    real_name = "computress/qwen4-35b-a3b-q4_k_m";
                    patch.body.reasoning_effort = "none";
                  }
                ];
              }
            ];
          };
        };
        zsh = {
          plugins = [
            {
              name = "aichat";
              src = ./zsh;
            }
          ];
        };
      };

      xdg.configFile."aichat/roles/shell.md".text = ''
        ---
        model: bifrost:qwen4-no-reasoning
        ---
        Provide only {{shell}} commands for {{os_distro}} without any description. Ensure the output is a valid {{shell}} command. If there is a lack of details, provide most logical solution. If multiple steps are required, try to combine them using '&&' (For PowerShell, use ';' instead). Output only plain text without any markdown formatting.
      '';
    };
  };
}
