{ self, inputs, ... }:
{
  flake.homeModules.features-home-noctalia-shell =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.noctalia-shell;
    in
    {
      options.features.home.noctalia-shell = {
        extraSettings = lib.mkOption {
          type = lib.types.attrs;
          description = "Noctalia extra settings to be merged with defaults";
          default = { };
        };
        extraPlugins = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "Extra plugins (`<author>/<plugin>`) to enable on top of the defaults";
          default = [ ];
        };
        hooks = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          description = ''
            Commands per noctalia hook (`session_locked`, `session_unlocked`, ...). Unlike `extraSettings`, which
            merges shallowly, definitions from several modules add up.
          '';
          default = { };
          example = {
            session_locked = [ "notify-send locked" ];
          };
        };
      };
      config = {
        sops.secrets."features/home/noctalia-shell/todo/caldavPassword" = { };

        # todo plugin opens links with xdg-open
        home.packages = [ pkgs.xdg-utils ];

        # local plugins, discovered by noctalia from its data dir
        xdg.dataFile."noctalia/plugins/todo".source = ./plugins/todo;

        xdg.configFile = {
          # hm and noctalia fight over this file
          "gtk-4.0/gtk.css".force = true;
          "noctalia/templates".source = ./templates;
        };

        gtk = rec {
          enable = true;
          theme = {
            name = "adw-gtk3";
            package = pkgs.adw-gtk3;
          };
          gtk3.theme = theme;
          gtk4.theme = theme;
        };
        qt = {
          enable = true;
          platformTheme.name = "gtk3"; # align with gtk3
        };

        programs.noctalia = {
          enable = true;

          settings = lib.recursiveUpdate (
            {
              shell = {
                avatar_path = "${../../../../assets/avatar.png}";
                # nothing else answers polkit prompts in the session (KeePassXC Quick Unlock, udisks, NetworkManager...)
                polkit_agent = true;
              };

              bar.main = {
                position = "top";
                margin_ends = 0;
                radius = 0;
                concave_edge_corners = false;

                dead_zone.actions = {
                  scroll_up = "workspace-switch prev";
                  scroll_down = "workspace-switch next";
                };
              };

              backdrop.enabled = true;

              brightness.enable_ddcutil = true;

              desktop_widgets.enabled = false;

              dock.enabled = false;

              idle = {
                pre_action_fade_seconds = 2;
                behavior = {
                  lock = {
                    enabled = true;
                    action = "lock";
                    timeout = 120;
                  };
                  screen-off = {
                    enabled = true;
                    action = "screen_off";
                    timeout = 180;
                  };
                  suspend = {
                    enabled = true;
                    action = "lock_and_suspend";
                    timeout = 300;
                  };
                };
              };

              location = {
                auto_locate = false;
                address = "Krakow, PL";
              };

              nightlight.enabled = true;

              notification = {
                enable_daemon = true;
                filter_order = [
                  "persistence-check"
                  "teams"
                  "telegram"
                ];
                filter = {
                  # features-nixos-persistence-check: a security alert, stays until dismissed
                  persistence-check = {
                    enabled = true;
                    match = "persistence-check";
                    allow_permanent = true;
                    bypass_dnd = true;
                  };
                  teams = {
                    enabled = true;
                    match = "teams-for-linux";
                    allow_permanent = true;
                    override_duration = 28800000; # 8h
                  };
                  telegram = {
                    enabled = true;
                    match = "org.telegram.desktop";
                    allow_permanent = true;
                    override_duration = 28800000; # 8h
                  };
                };
              };

              theme = {
                mode = self.theme.polarity;
                source = "builtin";
                builtin = self.theme.capitalizedName;

                templates = {
                  enable_builtin_templates = true;
                  builtin_ids = [
                    "gtk3"
                    "gtk4"
                    "qt"
                  ];
                  enable_community_templates = true;
                  community_ids = [ ];
                  user.supersonic = {
                    input_path = "$XDG_CONFIG_HOME/noctalia/templates/supersonic.toml";
                    output_path = "$XDG_CONFIG_HOME/supersonic/themes/noctalia.toml";
                  };
                };
              };

              wallpaper = {
                directory = "${inputs.wallpapers}";
                per_monitor_directories = true;
                transition = [ "honeycomb" ];
                transition_duration = 1500;
                transition_on_startup = true;
                edge_smoothness = 0;
                automation = {
                  enabled = true;
                  interval_seconds = 900;
                  order = "random";
                };
              };

              plugins = {
                auto_update = "all";
                enabled = [
                  "ahmedhossamdev/sticky-notes"
                  "ajgon/todo"
                ]
                ++ cfg.extraPlugins;
              };

              # username and password (or password_file) are set in Settings → Plugins
              plugin_settings."ajgon/todo" = {
                host = "https://davis.ajgon.casa/dav/";
                username = "ajgon";
                password_file = config.sops.secrets."features/home/noctalia-shell/todo/caldavPassword".path;
              };
            }
            // lib.optionalAttrs (cfg.hooks != { }) { inherit (cfg) hooks; }
          ) cfg.extraSettings;
        };
      };
    };
}
