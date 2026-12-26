{
  config,
  lib,
  pkgs,
  nixos-hardware,
  ...
}:
let
  cfg = config.modules.audio;

  # nixos-hardware's NixOS module, for its result alone: the WirePlumber configuration that puts the
  # filters in front of the speakers, and the LV2 plugins those need. Any distribution can run them
  speakers =
    lib.head
      (lib.evalModules {
        specialArgs = { inherit pkgs; };
        modules = [
          "${nixos-hardware}/framework/13-inch/common/classic-audio.nix"
          {
            options.services.pipewire = lib.mkOption {
              type = lib.types.submodule { freeformType = with lib.types; attrsOf anything; };
            };
            config.hardware.framework.laptop13.audioEnhancement = {
              enable = true;
              rawDeviceName = cfg.framework13.device;
            };
          }
        ];
      }).config.services.pipewire.wireplumber.configPackages;
  lv2 = lib.makeSearchPath "lib/lv2" speakers.passthru.requiredLv2Packages;
in
{
  options.modules.audio = {
    enable = lib.mkEnableOption "PipeWire/WirePlumber config for the host's own audio stack, plus playerctld";
    lowLatency = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow PipeWire quanta down to 64 frames (about 1.3 ms at 48 kHz).";
    };
    framework13 = {
      enable = lib.mkEnableOption ''
        the correction for the built-in speakers of a Framework 13 (bass, equalizer, loudness), an
        output "Framework Speakers" in place of the raw one. The headphone jack is the same device
        and is corrected too. Without that device it does nothing'';
      device = lib.mkOption {
        type = lib.types.str;
        default = "alsa_output.pci-0000_c1_00.6.analog-stereo";
        description = "node.name of the raw speakers (`wpctl status --name`); the default is the AMD 7040's.";
      };
    };
    noiseSuppression = {
      enable = lib.mkEnableOption "RNNoise noise suppression, exposed as a \"Mic (clean)\" source";
      source = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "node.name of the microphone to clean; null follows the default source.";
      };
      vadThreshold = lib.mkOption {
        type = lib.types.ints.between 0 100;
        default = 50;
        description = "Voice activity threshold in percent; higher gates more aggressively.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.playerctld.enable = true;

    xdg.configFile."pipewire/pipewire.conf.d/80-low-latency.conf" = lib.mkIf cfg.lowLatency {
      text = ''
        context.properties = {
          default.clock.min-quantum = 64
        }
      '';
    };

    xdg.configFile."wireplumber/wireplumber.conf.d/99-framework-speakers.conf" =
      lib.mkIf cfg.framework13.enable
        {
          source = "${speakers}/share/wireplumber/wireplumber.conf.d/99-laptop.conf";
        };
    # WirePlumber loads the filters itself, and finds LV2 plugins by this path only. Drop-ins apply in
    # the order of their names, wherever they are: NixOS sets this variable too, in overrides.conf
    xdg.configFile."systemd/user/wireplumber.service.d/zz-lv2.conf" = lib.mkIf cfg.framework13.enable {
      text = ''
        [Service]
        Environment=LV2_PATH=${lv2}
      '';
    };

    # The plugin is a plain LADSPA .so with no graphics, so the nixpkgs store
    # path is fine next to the host's own PipeWire (CachyOS's rnnoise package
    # ships only librnnoise, not the LADSPA wrapper PipeWire needs).
    xdg.configFile."pipewire/pipewire.conf.d/90-noise-suppression.conf" =
      lib.mkIf cfg.noiseSuppression.enable
        {
          text = ''
            context.modules = [
              {
                name = libpipewire-module-filter-chain
                args = {
                  node.description = "Mic (clean)"
                  media.name = "Mic (clean)"
                  filter.graph = {
                    nodes = [
                      {
                        type = ladspa
                        name = rnnoise
                        plugin = ${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so
                        label = noise_suppressor_mono
                        control = {
                          "VAD Threshold (%)" = ${toString cfg.noiseSuppression.vadThreshold}
                        }
                      }
                    ]
                  }
                  audio.rate = 48000
                  audio.position = [ MONO ]
                  capture.props = {
                    node.name = "capture.mic_clean"
                    node.passive = true
            ${
              lib.optionalString (cfg.noiseSuppression.source != null) ''
                target.object = "${cfg.noiseSuppression.source}"
              ''
            }      }
                  playback.props = {
                    node.name = "mic_clean"
                    media.class = Audio/Source
                  }
                }
              }
            ]
          '';
        };
  };
}
