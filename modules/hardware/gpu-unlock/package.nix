{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  kernel,
  kernelModuleMakeFlags,
  python3,
  zstd,
}:
let
  nv = "610.43.03";
  # Ampere GA10x and Ada only: the initrd copies the whole firmware directory, and gsp_tu10x.bin (Turing, GA100)
  # alone is 15 MB of it compressed
  firmware = [
    "gsp_ga10x.bin"
    "gsp_boot_ga102.bin"
    "gsp_boot_desc_ga102.bin"
    "booter_load_ga102.bin"
    "gsp_boot_ad102.bin"
    "gsp_boot_desc_ad102.bin"
    "booter_load_ad102.bin"
  ];
  # only read for firmware: the GSP images, the signed Booter and the boot loaders, byte for byte
  nvSource = fetchurl {
    url = "https://download.nvidia.com/XFree86/NVIDIA-kernel-module-source/NVIDIA-kernel-module-source-${nv}.tar.xz";
    hash = "sha256-fhGJI8eiPtw2EU1jJzpG4+BOmvmGlaQiA+esLf6fwdw=";
  };
  nvInstaller = fetchurl {
    url = "https://download.nvidia.com/XFree86/Linux-x86_64/${nv}/NVIDIA-Linux-x86_64-${nv}-no-compat32.run";
    hash = "sha256-4IRFHbcwpt8p09dPZVdJxNI248lF99lLUgXoQxj+L5A=";
  };
in
stdenv.mkDerivation {
  pname = "gpu-unlock";
  version = "2.0.0-unstable-2026-12-02";

  src = fetchFromGitHub {
    owner = "Zagitta";
    repo = "gpu-unlock";
    rev = "7eb51bccae0a0b7e599e084d971170e9a1e82d0c";
    hash = "sha256-1KD/J1S1uyI5GGoTwQ1cU/sXeEKlG54exSvi6U+j73M=";
  };

  # the NixOS initrd takes the firmware its modules declare
  postPatch = ''
    cat >> kernel/gpu_unlock/main.c <<EOF
    ${lib.concatMapStrings (f: "MODULE_FIRMWARE(\"gpu-unlock/${nv}/${f}\");\n") firmware}EOF
  '';

  nativeBuildInputs = kernel.moduleBuildDependencies ++ [
    python3
    zstd
  ];

  buildPhase = ''
    runHook preBuild
    makeModule() {
      make -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$PWD/kernel/gpu_unlock \
        ${lib.escapeShellArgs kernelModuleMakeFlags} "$@"
    }
    makeModule modules
    mkdir nv
    tar -xf ${nvSource} -C nv
    python3 firmware/extract_gsp.py ${nvInstaller} assets
    python3 firmware/extract_boot_assets.py nv/NVIDIA-kernel-module-source-${nv} assets
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # modules_install signs the module and writes the .ko.cer the NixOS module tree merges
    makeModule INSTALL_MOD_PATH=$out INSTALL_MOD_DIR=extra modules_install
    install -Dm644 -t $out/lib/firmware/gpu-unlock/${nv} ${
      lib.concatMapStringsSep " " (f: "assets/${f}") firmware
    }
    runHook postInstall
  '';

  meta = {
    description = "Pre-driver unlock of full-rate FP16/BF16/TF32 (FP32 accumulate) tensor math on GeForce RTX 30/40";
    homepage = "https://github.com/Zagitta/gpu-unlock";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
