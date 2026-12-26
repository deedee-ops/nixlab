_: {
  # NVIDIA GPU with the open kernel module (Turing and newer), usable headless (no display server needed)
  flake.nixosModules.hardware-nvidia =
    { config, lib, ... }:
    let
      cfg = config.features.nixos.nvidia;
      gpuUnlock = config.boot.kernelPackages.callPackage ./gpu-unlock/package.nix { };
    in
    {
      options.features.nixos.nvidia.powerLimit = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        example = 160;
        description = "GPU power limit in watts, set with `nvidia-smi -pl` at boot; null keeps the driver default.";
      };

      options.features.nixos.nvidia.tensorUnlock = lib.mkOption {
        type = lib.types.bool;
        # what it speeds up is BF16/FP16 PyTorch work like diffusion; GGUF LLM engines barely use that path
        default = config.features.nixos.comfyui.enable or false;
        defaultText = lib.literalExpression "config.features.nixos.comfyui.enable";
        description = ''
          gpu-unlock: full-rate FP16/BF16/TF32 tensor math with FP32 accumulate on GeForce RTX 30/40 (half rate
          from the factory). A kernel module in the initrd runs it before nvidia binds the card; nothing is
          flashed, a power-off undoes it. Takes effect at the next boot.
        '';
      };

      config = {
        features.nixos.system.gpu = "nvidia";

        # selects the kernel module even when xserver itself stays disabled
        services.xserver.videoDrivers = [ "nvidia" ];

        hardware = {
          graphics.enable = true;
          nvidia = {
            open = true;
            modesetting.enable = true;
            nvidiaSettings = false;
            # keeps the GPU initialised without a display server, so CUDA programs don't pay the driver init
            # (and the card's state isn't torn down) every time the last one exits
            nvidiaPersistenced = true;
            package = config.boot.kernelPackages.nvidiaPackages.stable;
          };
        };

        boot = lib.mkIf cfg.tensorUnlock {
          extraModulePackages = [ gpuUnlock ];
          # nvidia loads from the root filesystem, after everything in the initrd
          initrd.kernelModules = [ "gpu_unlock" ];
          kernelParams = [ "gpu_unlock.targets=all" ];
        };
        # the initrd picks the firmware the module declares from here
        hardware.firmware = lib.mkIf cfg.tensorUnlock [ gpuUnlock ];

        systemd.services.nvidia-power-limit = lib.mkIf (cfg.powerLimit != null) {
          description = "Set the NVIDIA GPU power limit";
          wantedBy = [ "multi-user.target" ];
          after = [ "nvidia-persistenced.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${lib.getExe' config.hardware.nvidia.package.bin "nvidia-smi"} -pl ${toString cfg.powerLimit}";
          };
        };
      };
    };
}
