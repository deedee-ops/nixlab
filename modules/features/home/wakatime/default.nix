_: {
  flake.homeModules.features-home-wakatime =
    { config, lib, ... }:
    let
      cfg = config.features.home.wakatime;
    in
    {
      options.features.home.wakatime = {
        apiUrl = lib.mkOption {
          type = lib.types.str;
          description = "Wakatime-compatible API to send heartbeats to.";
          default = "https://wakapi.ajgon.casa/api";
          example = "http://127.0.0.1:8480/api";
        };
        proxyAddsKey = lib.mkOption {
          type = lib.types.bool;
          description = "A proxy at `apiUrl` adds the API key: send a placeholder, keep no secret here.";
          default = false;
        };
      };

      config = {
        sops.secrets = lib.mkIf (!cfg.proxyAddsKey) { "features/home/wakatime/apiKey" = { }; };

        home.sessionVariables = {
          WAKATIME_HOME = "${config.xdg.configHome}/wakatime";
        };

        xdg.configFile = {
          "wakatime/.wakatime.cfg" = {
            text = ''
              [settings]
              debug = false
              metrics = false
              guess_language = false
              offline = true

              ${
                if cfg.proxyAddsKey then
                  # wakatime-cli insists on something shaped like a key
                  "api_key = 00000000-0000-4000-8000-000000000000"
                else
                  "api_key_vault_cmd = cat ${config.sops.secrets."features/home/wakatime/apiKey".path}"
              }
              api_url = ${cfg.apiUrl}

              hide_file_names = false
              hide_project_names = false
              hide_branch_names = false
              hide_project_folder = false
              include_only_with_project_file = false
              exclude_unknown_project = false

              status_bar_enabled = true
              status_bar_coding_activity = true
            '';
          };
        };
      };
    };
}
