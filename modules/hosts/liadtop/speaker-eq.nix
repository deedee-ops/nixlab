_: {
  flake.nixosModules.hosts-liadtop-speaker-eq =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Tuned by ear for the built-in speakers, which play next to nothing below 100 Hz: harmonics hint at the
      # missing bass, the rumble is cut, low mids and treble are raised and a limiter keeps the boost from clipping.
      speakerEq = (pkgs.formats.json { }).generate "speaker-eq.conf" {
        "context.spa-libs" = {
          "audio.convert.*" = "audioconvert/libspa-audioconvert";
          "support.*" = "support/libspa-support";
        };
        "context.modules" = [
          {
            name = "libpipewire-module-rt";
            flags = [
              "ifexists"
              "nofail"
            ];
          }
          { name = "libpipewire-module-protocol-native"; }
          { name = "libpipewire-module-client-node"; }
          { name = "libpipewire-module-adapter"; }
          {
            name = "libpipewire-module-filter-chain";
            args = {
              "node.description" = "Speaker EQ";
              "media.name" = "Speaker EQ";
              "audio.channels" = 2;
              "audio.position" = [
                "FL"
                "FR"
              ];
              "filter.graph" = {
                nodes = [
                  {
                    type = "lv2";
                    name = "bass";
                    plugin = "http://calf.sourceforge.net/plugins/BassEnhancer";
                    control = {
                      level_in = 0.7; # headroom for the boosts below
                      amount = 1.2;
                      drive = 8.5;
                      blend = 0.0;
                      freq = 120.0;
                    };
                  }
                  {
                    type = "builtin";
                    name = "eq";
                    label = "param_eq";
                    config.filters =
                      let
                        band = type: freq: gain: q: {
                          inherit
                            type
                            freq
                            gain
                            q
                            ;
                        };
                      in
                      [
                        # two stages: a 4th order Butterworth high-pass
                        (band "bq_highpass" 115.0 0.0 0.541)
                        (band "bq_highpass" 115.0 0.0 1.307)
                        (band "bq_peaking" 220.0 4.5 0.7)
                        (band "bq_peaking" 3200.0 (-0.5) 1.0)
                        (band "bq_highshelf" 6000.0 3.0 0.7)
                      ];
                  }
                  {
                    type = "lv2";
                    name = "limiter";
                    plugin = "http://lsp-plug.in/plugins/lv2/limiter_stereo";
                    control = {
                      th = 0.89; # -1 dB
                      boost = 0;
                      alr = 0;
                    };
                  }
                ];
                links = [
                  {
                    output = "bass:out_l";
                    input = "eq:In 1";
                  }
                  {
                    output = "bass:out_r";
                    input = "eq:In 2";
                  }
                  {
                    output = "eq:Out 1";
                    input = "limiter:in_l";
                  }
                  {
                    output = "eq:Out 2";
                    input = "limiter:in_r";
                  }
                ];
                inputs = [
                  "bass:in_l"
                  "bass:in_r"
                ];
                outputs = [
                  "limiter:out_l"
                  "limiter:out_r"
                ];
              };
              # A smart filter: WirePlumber puts it in front of this one sink only. Apps keep playing to the real
              # sinks, which bt-headset-mode relies on; EasyEffects would move them all to its own.
              "capture.props" = {
                "node.name" = "effect_input.speaker-eq";
                "media.class" = "Audio/Sink";
                "filter.smart" = true;
                "filter.smart.name" = "speaker-eq";
                "filter.smart.target"."node.name" = config.features.nixos.audio.defaultSink;
              };
              "playback.props" = {
                "node.name" = "effect_output.speaker-eq";
                "node.passive" = true;
              };
            };
          }
        ];
      };
    in
    {
      # its own process: a crashing plugin doesn't take PipeWire down, and it can be stopped to compare
      systemd.user.services.speaker-eq = {
        description = "Equalizer for the built-in speakers";
        after = [ "pipewire.service" ];
        bindsTo = [ "pipewire.service" ];
        wantedBy = [ "pipewire.service" ];
        environment.LV2_PATH = lib.makeSearchPath "lib/lv2" [
          pkgs.calf
          pkgs.lsp-plugins
        ];
        serviceConfig = {
          ExecStart = "${lib.getExe' config.services.pipewire.package "pipewire"} -c ${speakerEq}";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    };
}
