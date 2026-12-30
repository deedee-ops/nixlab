{ self, ... }:
{
  # headless LLM box: Ryzen 9 3900X, 64 GB DDR4-3200 (2x32 GB, A2+B2), RTX 3070 Ti 8 GB
  flake.nixosModules.hosts-computress-configuration =
    { config, ... }:
    let
      # one MTP guess per step: 32K decode 62.7 tok/s (96% accepted) vs 57.5 auto, 53.3 none, 56.9-59.1 with 2-3
      # guesses (UD-Q4_K_XL); every guessed token routes its own experts, and on 8 GB many of them run on the CPU
      window2 = [
        "--window"
        "2"
      ];
      hf = config.features.nixos.system.huggingfaceEndpoint;
    in
    {
      imports = [
        self.nixosModules.hardware-nvidia
        self.nixosModules.hardware-tuf-x570-plus

        self.nixosModules.features-nixos-caddy
        self.nixosModules.features-nixos-comfyui
        self.nixosModules.features-nixos-networking
        self.nixosModules.features-nixos-polystrata
      ];

      features = {
        nixos = {
          # the LLM API (polystrata.port)
          caddy = {
            host = "ai.ajgon.casa";
            target = "127.0.0.1:8080";
          };

          # one at a time: both want all 8 GB of VRAM. ComfyUI also turns on nvidia.tensorUnlock and stock power
          comfyui = {
            enable = false;
            lan = true;
            manager = true;
            # pinned to a commit: a moving file would fail its checksum
            models = [
              {
                # 6.9 GB, fits the 8 GB fully
                name = "sd_xl_base_1.0.safetensors";
                url = "${hf}/stabilityai/stable-diffusion-xl-base-1.0/resolve/462165984030d82259a11f4367a4eed129e94a7b/sd_xl_base_1.0.safetensors";
                sha256 = "31e35c80fc4829d14f90153f4c74cd59c90b779f6afe05a74cd6120b893f7e5b";
                dir = "checkpoints";
              }
              {
                # 17.2 GB all-in-one (fp8 model, CLIP-L, T5-XXL, VAE), Apache-2.0; partly offloaded to RAM on 8 GB
                name = "flux1-schnell-fp8.safetensors";
                url = "${hf}/Comfy-Org/Flux-1-Schnell/resolve/d31e04067066d92c55ece2b01748dcc337725d7a/flux1-schnell-fp8.safetensors";
                sha256 = "ead426278b49030e9da5df862994f25ce94ab2ee4df38b556ddddb3db093bf72";
                dir = "checkpoints";
              }
              {
                # 17.2 GB all-in-one like schnell; more photorealistic, ~25 steps. FLUX.1 dev non-commercial licence
                name = "flux1-dev-fp8.safetensors";
                url = "${hf}/Comfy-Org/flux1-dev/resolve/10cf201a3d49f7ff4de84d6a97d6a32cdfa8cb86/flux1-dev-fp8.safetensors";
                sha256 = "8e91b68084b53a7fc44ed2a3756d821e355ac1a7b6fe29be760c1db532f3d88a";
                dir = "checkpoints";
              }
              # Wan video (Apache-2.0): 2.2 TI2V 5B (720p 24 fps, partly offloaded on 8 GB) and 2.1 T2V 1.3B (480p
              # 16 fps, fits the GPU); both use the UMT5 text encoder
              {
                name = "wan2.2_ti2v_5B_fp16.safetensors";
                url = "${hf}/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/5df3a4a3ed0628002308022198249dbbbd045d09/split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors";
                sha256 = "456f901338bd9eadbded3828b819109a9b68e8a525ca5cf8d0049a69fcfeca1e";
                dir = "diffusion_models";
              }
              {
                name = "wan2.1_t2v_1.3B_fp16.safetensors";
                url = "${hf}/Comfy-Org/Wan_2.1_ComfyUI_repackaged/resolve/d6258323e18f14c60d37899da97ca555f3118259/split_files/diffusion_models/wan2.1_t2v_1.3B_fp16.safetensors";
                sha256 = "be531024cd9018cb5b48c40cfbb6a6191645b1c792eb8bf4f8c1c6e10f924dc5";
                dir = "diffusion_models";
              }
              {
                name = "umt5_xxl_fp8_e4m3fn_scaled.safetensors";
                url = "${hf}/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/5df3a4a3ed0628002308022198249dbbbd045d09/split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors";
                sha256 = "c3355d30191f1f066b26d93fba017ae9809dce6c627dda5f6a66eaa651204f68";
                dir = "text_encoders";
              }
              {
                name = "wan2.2_vae.safetensors";
                url = "${hf}/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/5df3a4a3ed0628002308022198249dbbbd045d09/split_files/vae/wan2.2_vae.safetensors";
                sha256 = "e40321bd36b9709991dae2530eb4ac303dd168276980d3e9bc4b6e2b75fed156";
                dir = "vae";
              }
              {
                name = "wan_2.1_vae.safetensors";
                url = "${hf}/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/5df3a4a3ed0628002308022198249dbbbd045d09/split_files/vae/wan_2.1_vae.safetensors";
                sha256 = "2fc39d31359a4b0a64f55876d8ff7fa8d780956ae2cb13463b0223e15148976b";
                dir = "vae";
              }
              # FLUX.1 Kontext dev: edits a photo from an instruction, no mask (non-commercial licence like dev). Not
              # all-in-one: takes the FLUX text encoders and VAE below
              {
                name = "flux1-dev-kontext_fp8_scaled.safetensors";
                url = "${hf}/Comfy-Org/Flux-1-Kontext-Dev/resolve/795e390e4a1200720e40af3780d5d8b96bc13ae3/split_files/diffusion_models/flux1-dev-kontext_fp8_scaled.safetensors";
                sha256 = "630ba795ec64283b4230ea23cf79406c2c68b7c578229ed139f30043eadb30a2";
                dir = "diffusion_models";
              }
              {
                name = "clip_l.safetensors";
                url = "${hf}/comfyanonymous/flux_text_encoders/resolve/6af2a98e3f615bdfa612fbd85da93d1ed5f69ef5/clip_l.safetensors";
                sha256 = "660c6f5b1abae9dc498ac2d21e1347d2abdb0cf6c0c0c8576cd796491d9a6cdd";
                dir = "text_encoders";
              }
              {
                name = "t5xxl_fp8_e4m3fn_scaled.safetensors";
                url = "${hf}/comfyanonymous/flux_text_encoders/resolve/6af2a98e3f615bdfa612fbd85da93d1ed5f69ef5/t5xxl_fp8_e4m3fn_scaled.safetensors";
                sha256 = "a498f0485dc9536735258018417c3fd7758dc3bccc0a645feaa472b34955557a";
                dir = "text_encoders";
              }
              {
                # the FLUX VAE (same file as BFL's ae.safetensors, from an ungated repo)
                name = "ae.safetensors";
                url = "${hf}/Comfy-Org/Lumina-Image-2/resolve/5b072540ef86570fecb8249c505f23d5bdeb88cd/split_files/vae/ae.safetensors";
                sha256 = "afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38";
                dir = "vae";
              }
            ];
          };

          disks = {
            enable = true;
            filesystem = "ext4";
            # takes effect on the next reinstall (the live ESP is 512M); room for 100 MB initrds (gpu-unlock firmware)
            espSize = "2G";
            swapSize = "8G";
            # PCIe 3.0, DRAM-less (SM2263XT), in M.2_1 (CPU lanes)
            systemDiskDevs = [ "/dev/disk/by-id/nvme-Patriot_P300_1TB_AA000000000000000047" ];
          };

          home-manager.modules = [
            self.homeModules.features-home-btop
            self.homeModules.features-home-shell
            self.homeModules.features-home-zsh
          ];

          networking = {
            firewall.enable = true;
            hostname = "computress";
            mainInterface.name = "enp4s0";
          };

          polystrata = {
            enable = true;
            # only through Caddy, see `caddy` above
            openFirewall = false;
            source = {
              rev = "3649b66fa5ac447fc996ffabb2acd4f620c513a4";
              hash = "sha256-8OCnufDuX9xeP2GQ43FnckhkZ+Etw8PC02romknBWno=";
            };
            # sergiogmn's Cyber fine-tune in ISTA-DASLab's GSQ-RCO IQ3_XXS (~1.3x the Q4 decode speed on 64 GB, README;
            # its n-gram table is the GSQ one, shard 2) and DealignAI's uncensored Q4_K_M (default; no UD-Q4_K_XL there;
            # MTP head in its own file). DealignAI's licence allows own use, not hosted inference for third parties.
            # --window 2 on both: 64K decode ~130 tok/s vs ~115 with the upstream default (GSQ)
            defaultModel = "uncensored";
            # 256K: a higher limit doesn't slow shorter prompts down; reading a full one takes ~100 s (README)
            context = 262144;
            apiMonitor = true;
            models = {
              cyber = {
                extraArgs = window2;
                customGguf = {
                  repo = "sergiogmn/Qwen4-35B-A3B-Cyber-GGUF";
                  rev = "a9f200d7d361c32648c305201b919bf5f826dd95";
                  files = {
                    "Qwen4-35B-A3B-Cyber-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf" =
                      "14b2beb9d235c645d9fdc98b791c075d1fedadd06a919f104b84dd7f1bbf111a";
                    "Qwen4-35B-A3B-Cyber-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf" =
                      "537fac733dd303202d4d13e517fd27eb0726b4e6452a45ae6540fa5db067ba0e";
                    "mmproj-Qwen4-35B-A3B-BF16.gguf" =
                      "b571c7c244a288c4945979e431fc798d0115151e8c5092a7df040706e0b77cfc";
                  };
                };
              };
              uncensored = {
                extraArgs = window2;
                customGguf = {
                  repo = "dealignai/Qwen4-35B-A3B-UNCENSORED-GGUF";
                  rev = "0f8c3565aecedec3d233f20a5bd5ffb1f7b4fa1a";
                  files = {
                    "Qwen4-35B-A3B-Q4_K_M.gguf" = "a7254fdeb94baa5f4f89c28f4c818b27c8042d0fde027da1795ff01ed7f2b42a";
                    "mtp-Qwen4-35B-A3B-Q4_K_M.gguf" =
                      "2b055cfbfa3d63413af6fb95133f79246009d2b9f894b52adb9dba4be8f9a6df";
                    "mmproj-Qwen4-35B-A3B-BF16.gguf" =
                      "3b6819118ca85176938c9ef68422de0018379ba24db240fc05e6c36989742cbe";
                  };
                };
              };
            };
            # OCR for paperless-gpt: a dense 5.3B, so llama.cpp runs it (~6 GB of VRAM), swapped with Qwen on request.
            # Context and image size as in Chandra's own vLLM setup (max_pixels 6291456 = 6144 tokens)
            llamaCpp.models.chandra-ocr-2 = {
              repo = "prithivMLmods/chandra-ocr-2-GGUF";
              rev = "abbe13142e5af96a4ebb65b609c510557c38d52f";
              files = {
                "chandra-ocr-2.Q6_K.gguf" = "9ec7a26c70e5911d733aa97456f6e03129e615e4c5b9fce2a89baa628784cce8";
                "chandra-ocr-2.mmproj-bf16.gguf" =
                  "a270372d5d47a36be9fc8bd9b4ef1cd9333a4b2599b21ece9480934d055ae57f";
              };
              model = "chandra-ocr-2.Q6_K.gguf";
              mmproj = "chandra-ocr-2.mmproj-bf16.gguf";
              context = 18432;
              markdown = true;
              extraArgs = [
                "--image-max-tokens"
                "6144"
                "--temp"
                "0"
                # thinking adds nothing to OCR, and some pages ended up entirely inside it: an empty answer
                "--reasoning"
                "off"
              ];
            };
            # 64 GB: the n-gram (PLE) table stays in the page cache (no --ple-direct, which read it from the PCIe 3.0
            # NVMe on 32 GB) and the experts outside VRAM are pinned in RAM. Setup writes --conversation-cache-mib auto
            # into the run configs itself
            extraArgs = [
              "--vram-pool"
              "--lock-experts"
            ];
            # an agent at high rereads all its old thinking on every call and got stuck in it; with none left it stopped
            # thinking at all (README). At low there is little of it, and it holds the plan
            trimThinkingAt = [
              "high"
              "xhigh"
            ];
            # mail, invoices, logs, release-notes research: "low" thinks ~1/10 of the default (high) and answered as well
            # in tests; requests may still ask for none/medium (and their own budget)
            settings = {
              reasoning_effort = "low";
              # for every effort, PolyStrata has no cap per level: 4096 cut a long report at high off before it was
              # written, and the agent stopped there (README)
              reasoning_budget_tokens = 16384;
              # with the MTP draft layer on, requests without sampling values run greedy, and Qwen4 then tends to loop
              # in its thinking. Any value here brings back the model card's sets (thinking 1.0/0.95/20, else
              # 0.7/0.8/20 + presence penalty 1.5); min_p 0 is the card's own, a temperature would override both sets
              sampling.min_p = 0;
            };
          };

          system = {
            homelabCache = true;
            # pull-through Hugging Face cache on the NAS (home-ops docker/hf-mirror); the Qwen4 revisions are pinned
            # there too (config.toml, project `computress`): change them together. huggingface.co is the fallback
            huggingfaceEndpoint = "https://hf.ajgon.casa";
          };
        };
      };

      # Claude operates, deploys and tests this box (its key is in ssh.authorizedKeys above)
      security.sudo.wheelNeedsPassword = false;

      boot.loader = {
        systemd-boot = {
          enable = true;
          # a RAM error on this box rarely crashes, it silently corrupts the model in memory: test every RAM change
          memtest86.enable = true;
        };
        efi.canTouchEfiVariables = true;
      };

      system.stateVersion = "26.11";
    };
}
