{ inputs, ... }:
{
  flake.homeModules.features-home-niri =
    {
      config,
      osConfig ? null,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.niri;
      # KDE bug 522088: the preview panel of a file dialog ignores its saved width
      kio = pkgs.kdePackages.kio.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./kio-preview-width.patch ];
      });
      keepassxcExt = inputs.vicinae-extensions.packages.${pkgs.stdenv.hostPlatform.system}.keepassxc;
      vicinaeExtensions = config.programs.vicinae.extensions or [ ];
      # with Hermes Desktop installed, Claude and Hermes share 3-ai-agent side by side
      hermesDesktop = lib.any (p: (p.pname or "") == "hermes-desktop") config.home.packages;
      aiAgentLayout =
        if hermesDesktop then { default-column-width.proportion = 0.5; } else { open-maximized = true; };
    in
    {
      options.features.home.niri = {
        displays = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = ''
            List of displays detected and expected to be supported by niri.
            To determine them use: `niri msg outputs`
          '';
          default = [ "default" ]; # for one monitor whole logic will be ignored
          example = [
            "DP-1"
            "HDMI-A-1"
          ];
        };

        outputs = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options.position = lib.mkOption {
                type = lib.types.nullOr (
                  lib.types.submodule {
                    options = {
                      x = lib.mkOption { type = lib.types.int; };
                      y = lib.mkOption { type = lib.types.int; };
                    };
                  }
                );
                description = "Position in the global (logical, scaled) coordinate space.";
                default = null;
              };
            }
          );
          description = ''
            Per-output settings, keyed by connector name or "Make Model Serial" (see `niri msg outputs`).
            Outputs left out (or without position) are placed automatically.
          '';
          default = { };
          example = {
            "Acer Technologies XV273K 0x9481111C".position = {
              x = 0;
              y = 0;
            };
          };
        };

        launcher = lib.mkOption {
          type = lib.types.enum [
            "noctalia"
            "vicinae"
          ];
          description = "Dafault launcher";
          default = "noctalia";
        };

        handlePowerKey = lib.mkOption {
          type = lib.types.bool;
          description = ''
            Let niri handle the power key (a plain suspend). Off leaves it to logind's HandlePowerKey.
          '';
          default = true;
          example = false;
        };

        terminal = lib.mkOption {
          type = lib.types.enum [
            "kitty"
          ];
          description = "Default terminal emulator to use";
          default = "kitty";
        };

      };
      config = {
        programs = {
          noctalia.settings.theme.templates.builtin_ids = [ "niri" ];
          nsticky = {
            enable = true;
            settings = {
              sticky = {
                firefox = {
                  app_id = "^(firefox|youtube)$";
                  title = "^Picture-in-Picture$";
                };
                keepassxc-unlock = {
                  app_id = "^org\\.keepassxc\\.KeePassXC$";
                  title = "Unlock Database";
                };
              };
            };
          };
        };
        home = {
          activation.init-niri = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            # ensure noctalia.kdl exists otherwise niri will fail to include it and start
            touch "${config.xdg.configHome}/niri/noctalia.kdl"
          '';
          packages = [
            # for file picker portal
            pkgs.evince
            pkgs.ffmpegthumbnailer
            pkgs.kdePackages.kdegraphics-thumbnailers
            pkgs.kdePackages.plasma-integration
          ];
        };

        xdg = {
          portal = {
            enable = true;
            extraPortals = [
              pkgs.kdePackages.xdg-desktop-portal-kde # ugly, heavy, but file picker has previews
              pkgs.xdg-desktop-portal-gnome # screen sharing (niri implements org.gnome.Mutter.ScreenCast)
              pkgs.xdg-desktop-portal-gtk
            ];
            config.niri = {
              default = [ "gtk" ];
              "org.freedesktop.impl.portal.FileChooser" = [ "kde" ];
              "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
              "org.freedesktop.impl.portal.RemoteDesktop" = [ "gnome" ];
            };
          };

          # only the portal (what draws the file dialogs) gets the patched kio, to not rebuild everything on top of it
          configFile."systemd/user/plasma-xdg-desktop-portal-kde.service.d/kio.conf".text = ''
            [Service]
            Environment=LD_LIBRARY_PATH=${lib.getLib kio}/lib
          '';

          configFile."niri/config.kdl".text =
            let
              noctaliaPkg = inputs.noctalia.packages.${pkgs.stdenv.hostPlatform.system}.default;
              toKdl =
                content:
                inputs.wrapper-modules.lib.generators.toKdl (_: {
                  inherit content;
                  version = 1;
                });
            in
            (toKdl {
              prefer-no-csd = _: { };
              screenshot-path = "~/Pictures/Screenshots/%Y-%m-%d-%H%M%S_scrot.png";
              hotkey-overlay.skip-at-startup = _: { };
              gestures.hot-corners.off = _: { };

              environment = {
                DISPLAY = ":0"; # for xwayland-satellite
                MOZ_ENABLE_WAYLAND = "1";
                MOZ_DBUS_REMOTE = "1";
                QT_QPA_PLATFORMTHEME = "kde";
                QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
                WAYLAND_DISPLAY = "wayland-1";
                XDG_CURRENT_DESKTOP = "niri";
                XDG_SESSION_TYPE = "wayland";

                # tell various apps we use wayland
                CLUTTER_BACKEND = "wayland";
                EGL_PLATFORM = "wayland";
                GDK_BACKEND = "wayland,x11";
                NIXOS_OZONE_WL = "1";
                QT_QPA_PLATFORM = "wayland";
                SDL_VIDEODRIVER = "wayland,x11";
                _JAVA_AWT_WM_NONREPARENTING = "1";
              }
              // lib.optionalAttrs (config.features.home.gpu == "radeon") {
                LIBVA_DRIVERS_PATH = "${pkgs.mesa}/lib/dri/";
                LIBVA_DRIVER_NAME = "radeonsi";
                MOZ_DISABLE_RDD_SANDBOX = "1";
              }
              // lib.optionalAttrs (config.features.home.gpu == "iHD") {
                LIBVA_DRIVERS_PATH = "${pkgs.intel-media-driver}/lib/dri/";
                LIBVA_DRIVER_NAME = "iHD";
                MOZ_DISABLE_RDD_SANDBOX = "1";
              }
              // lib.optionalAttrs (config.features.home.gpu == "nvidia") {
                LIBVA_DRIVERS_PATH = "${pkgs.nvidia-vaapi-driver}/lib/dri/";
                LIBVA_DRIVER_NAME = "nvidia";
                MOZ_DISABLE_RDD_SANDBOX = "1";
                NVD_BACKEND = "direct";
              };

              cursor = {
                xcursor-size = 24;
                hide-after-inactive-ms = 3000;
              };

              debug = {
                # electron is shit
                honor-xdg-activation-with-invalid-serial = _: { };
              };

              input = {
                workspace-auto-back-and-forth = _: { };
                focus-follows-mouse = _: {
                  props = {
                    max-scroll-amount = "95%";
                  };
                };

                keyboard = {
                  xkb = {
                    layout = "pl";
                    options = "caps:escape";
                  };
                };

                touchpad = {
                  tap = _: { };
                  drag = true;
                  drag-lock = _: { };
                  dwt = _: { };
                  tap-button-map = "left-right-middle";
                  click-method = "clickfinger";
                };
              }
              // lib.optionalAttrs (!cfg.handlePowerKey) { disable-power-key-handling = _: { }; };

              layout = {
                gaps = 8;
                preset-column-widths = [
                  { proportion = 0.33333; }
                  { proportion = 0.5; }
                  { proportion = 0.66667; }
                ];
                default-column-width.proportion = 0.33333;
                focus-ring.width = 2;
              };

              xwayland-satellite.path = lib.getExe pkgs.xwayland-satellite;

              spawn-at-startup = [ (lib.getExe noctaliaPkg) ];

              binds =
                let
                  niri-focus-column = pkgs.writeShellApplication {
                    name = "niri-focus-column";
                    runtimeInputs = [
                      pkgs.jq
                    ];
                    text = builtins.readFile ./niri-focus-column.sh;
                  };
                in
                {
                  "Mod+Return".spawn = _: {
                    props = [
                      (lib.getExe config.programs."${cfg.terminal}".package)
                    ]
                    ++ lib.optional (cfg.terminal == "kitty") "--single-instance";
                  };
                  "Mod+Shift+Q".close-window = _: { };

                  "Mod+F".toggle-window-floating = _: { };
                  "Mod+Z".maximize-column = _: { };
                  "Mod+Shift+Z".fullscreen-window = _: { };

                  "Mod+H".spawn = _: {
                    props = [
                      (lib.getExe niri-focus-column)
                      "left"
                    ];
                  };
                  "Mod+L".spawn = _: {
                    props = [
                      (lib.getExe niri-focus-column)
                      "right"
                    ];
                  };
                  "Mod+K".focus-window-or-workspace-up = _: { };
                  "Mod+J".focus-window-or-workspace-down = _: { };

                  "Mod+Shift+H".move-column-left = _: { };
                  "Mod+Shift+L".move-column-right = _: { };
                  "Mod+Shift+K".move-window-up-or-to-workspace-up = _: { };
                  "Mod+Shift+J".move-window-down-or-to-workspace-down = _: { };

                  "Mod+Shift+G".switch-preset-column-width = _: { };

                  "Mod+Ctrl+H".consume-or-expel-window-left = _: { };
                  "Mod+Ctrl+L".consume-or-expel-window-right = _: { };

                  "Mod+Shift+Period".move-window-to-monitor-next = _: { };
                  "Mod+Shift+Comma".move-window-to-monitor-previous = _: { };
                  "Mod+Period".focus-monitor-next = _: { };
                  "Mod+Comma".focus-monitor-previous = _: { };

                  "Print".screenshot-screen = _: { };
                  "Mod+Print".screenshot-window = _: { };
                  "Mod+Shift+Print".screenshot = _: { };

                  "Mod+Space".spawn = _: {
                    props =
                      if cfg.launcher == "vicinae" then
                        [
                          (lib.getExe inputs.vicinae.packages."${pkgs.stdenv.hostPlatform.system}".default)
                          "toggle"
                        ]
                      else
                        [
                          (lib.getExe noctaliaPkg)
                          "msg"
                          "panel-toggle"
                          "launcher"
                        ];
                  };
                  "Mod+Shift+V".spawn = _: {
                    props =
                      if cfg.launcher == "vicinae" then
                        [
                          (lib.getExe inputs.vicinae.packages."${pkgs.stdenv.hostPlatform.system}".default)
                          "vicinae://launch/clipboard/history"
                        ]
                      else
                        [
                          (lib.getExe noctaliaPkg)
                          "msg"
                          "panel-toggle"
                          "clipboard"
                        ];
                  };

                  "Mod+Tab" = _: {
                    props = {
                      repeat = false;
                    };
                    content.toggle-overview = _: { };
                  };
                  "Mod+Shift+E".spawn = _: {
                    props = [
                      (lib.getExe noctaliaPkg)
                      "msg"
                      "panel-toggle"
                      "session"
                    ];
                  };
                  "Mod+Grave".spawn = _: {
                    props = [
                      (lib.getExe noctaliaPkg)
                      "msg"
                      "panel-toggle"
                      "control-center"
                      "notifications"
                    ];
                  };

                  "Mod+E" = _: {
                    props = {
                      repeat = false;
                    };
                    content.spawn =
                      if hermesDesktop then
                        [ (lib.getExe config.features.home.hermes-desktop.taskInboxPackage) ]
                      else
                        [
                          (lib.getExe noctaliaPkg)
                          "msg"
                          "panel-toggle"
                          "ajgon/todo:panel"
                        ];
                  };
                  "Mod+A".spawn = _: {
                    props = [
                      (lib.getExe noctaliaPkg)
                      "msg"
                      "panel-toggle"
                      "ahmedhossamdev/sticky-notes:panel"
                    ];
                  };

                  "XF86AudioRaiseVolume" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "volume-up"
                      ];
                    };
                  };
                  "XF86AudioLowerVolume" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "volume-down"
                      ];
                    };
                  };
                  "XF86AudioMute" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "volume-mute"
                      ];
                    };
                  };
                  "XF86MonBrightnessUp" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "brightness-up"
                      ];
                    };
                  };
                  "XF86MonBrightnessDown" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "brightness-down"
                      ];
                    };
                  };
                  "XF86AudioPlay" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "media"
                        "toggle"
                      ];
                    };
                  };
                  "XF86AudioStop" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "media"
                        "stop"
                      ];
                    };
                  };
                  "XF86AudioNext" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "media"
                        "next"
                      ];
                    };
                  };
                  "XF86AudioPrev" = _: {
                    props = {
                      allow-when-locked = true;
                    };
                    content.spawn = _: {
                      props = [
                        (lib.getExe noctaliaPkg)
                        "msg"
                        "media"
                        "previous"
                      ];
                    };
                  };

                  "Mod+1".focus-workspace = "1-thunderbird";
                  "Mod+2".focus-workspace = "2-obsidian";
                  "Mod+3".focus-workspace = "3-ai-agent";
                  "Mod+4".focus-workspace = "4-telegram";
                  "Mod+5".focus-workspace = "5-discord";
                  "Mod+6".focus-workspace = "6-teams";
                  "Mod+0".focus-workspace = "x-firefox";
                }
                // lib.optionalAttrs (osConfig != null && osConfig.features.nixos ? audio) {
                  "Mod+B".spawn = _: {
                    props = [
                      (lib.getExe osConfig.features.nixos.audio.headsetModePackage)
                      "toggle"
                    ];
                  };
                }
                // lib.optionalAttrs (cfg.launcher == "vicinae") {
                  "Mod+Semicolon".spawn = _: {
                    props = [
                      (lib.getExe inputs.vicinae.packages."${pkgs.stdenv.hostPlatform.system}".default)
                      "vicinae://launch/core/search-emojis"
                    ];
                  };
                }
                // lib.optionalAttrs (cfg.launcher == "vicinae" && builtins.elem keepassxcExt vicinaeExtensions) {
                  # extension commands are @<author>/<install dir = package name>/<command>
                  "Mod+Shift+P".spawn = _: {
                    props = [
                      (lib.getExe inputs.vicinae.packages."${pkgs.stdenv.hostPlatform.system}".default)
                      "vicinae://launch/@system7/${keepassxcExt.name}/search"
                    ];
                  };
                };
            })
            + lib.optionalString (cfg.outputs != { }) (
              "\n"
              + toKdl (
                lib.mapAttrsToList (name: output: {
                  output = _: {
                    props = [ name ];
                    content = lib.optionalAttrs (output.position != null) {
                      position = _: {
                        props = { inherit (output.position) x y; };
                      };
                    };
                  };
                }) cfg.outputs
              )
            )
            + "\n"
            + (toKdl (
              builtins.map
                (workspace: {
                  workspace = _: {
                    props = [ workspace ];
                    content.open-on-output = lib.last cfg.displays;
                  };
                })
                [
                  "1-thunderbird"
                  "2-obsidian"
                  "3-ai-agent"
                  "4-telegram"
                  "5-discord"
                  "6-teams"
                  "x-firefox"
                ]
            ))
            + "\n"
            + (toKdl [
              {
                # for noctalia
                window-rule = {
                  geometry-corner-radius = 20;
                  clip-to-geometry = true;
                };
              }
              {
                # noctalia v5 settings is a regular toplevel, not a panel
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "dev.noctalia.Noctalia";
                    };
                  };
                  open-floating = true;
                  open-focused = true;
                  default-column-width.fixed = 1080;
                  default-window-height.fixed = 920;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "org.freedesktop.impl.portal.desktop.kde";
                    };
                  };
                  open-floating = true;
                  open-focused = true;
                  default-column-width.proportion = 0.5;
                  default-window-height.proportion = 0.5;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "org.keepassxc.KeePassXC";
                      title = "Unlock Database";
                    };
                  };
                  open-floating = true;
                  open-focused = true;
                  baba-is-float = true;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "org.keepassxc.KeePassXC";
                      title = "Access Request";
                    };
                  };
                  open-floating = true;
                  open-focused = true;
                  baba-is-float = false;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "org.keepassxc.KeePassXC";
                    };
                  };
                  block-out-from = "screen-capture";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "thunderbird";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "1-thunderbird";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "^md\\.obsidian\\.Obsidian$";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "2-obsidian";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "com.anthropic.Claude";
                    };
                  };
                  open-on-workspace = "3-ai-agent";
                }
                // aiAgentLayout;
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      # Electron takes it from package.json "name", not the desktop entry's StartupWMClass
                      app-id = "^hermes$";
                    };
                  };
                  open-on-workspace = "3-ai-agent";
                  default-column-width.proportion = 0.5;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "org.telegram.desktop";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "4-telegram";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "vesktop";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "5-discord";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "teams-for-linux";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "6-teams";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "firefox";
                    };
                  };
                  open-maximized = true;
                  open-on-workspace = "x-firefox";
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "^youtube$";
                    };
                  };
                  exclude = _: {
                    props = {
                      title = "^Picture-in-Picture$";
                    };
                  };
                  open-maximized = true;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "^(firefox|youtube)$";
                      title = "^Picture-in-Picture$";
                    };
                  };
                  open-floating = true;
                  default-column-width.proportion = 0.33;
                  default-window-height.proportion = 0.33;
                  default-floating-position = _: {
                    props = {
                      relative-to = "bottom-right";
                      x = 16;
                      y = 16;
                    };
                  };
                };
              }
              {
                # only the connection window floats, see features-home-rustdesk
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "^rustdesk$";
                    };
                  };
                  default-floating-position = _: {
                    props = {
                      relative-to = "bottom-right";
                      x = 16;
                      y = 16;
                    };
                  };
                };
              }
              # dosbox
              {
                window-rule = {
                  match = _: {
                    props = {
                      title = "DOSBox";
                    };
                  };
                  open-maximized = true;
                };
              }
              # steam
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "steam";
                    };
                  };
                  open-maximized = true;
                };
              }
              {
                window-rule = {
                  match = _: {
                    props = {
                      app-id = "steam";
                      title = "^notificationtoasts_\d+_desktop$";
                    };
                  };
                  open-maximized = false;
                  default-floating-position = _: {
                    props = {
                      relative-to = "bottom-right";
                      x = 16;
                      y = 16;
                    };
                  };
                };
              }
              {
                # for blurred wallpaper in overview, provided by noctalia
                layer-rule = {
                  match = _: {
                    props = {
                      namespace = "^noctalia-backdrop";
                    };
                  };
                  place-within-backdrop = true;
                };
              }
              {
                layer-rule = {
                  match = _: {
                    props = {
                      namespace = "^noctalia-notification$";
                    };
                  };
                  block-out-from = "screencast";
                };
              }
              {
                layer-rule = {
                  match = _: {
                    props = {
                      namespace = "^vicinae$";
                    };
                  };
                  block-out-from = "screencast";
                };
              }
            ])
            + lib.optionalString config.programs.noctalia.enable ''

              include "noctalia.kdl"
            '';
        };
      };
    };
}
