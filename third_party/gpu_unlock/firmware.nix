{
  lib,
  stdenv,
  fetchurl,
  python3,
  zstd,
  src,
}:

let
  nv = "610.43.03";

  # Hashes from upstream packaging/arch/PKGBUILD (sha256sums), as SRI.
  nvKernelModuleSource = fetchurl {
    url = "https://download.nvidia.com/XFree86/NVIDIA-kernel-module-source/NVIDIA-kernel-module-source-${nv}.tar.xz";
    hash = "sha256-fhGJI8eiPtw2EU1jJzpG4+BOmvmGlaQiA+esLf6fwdw=";
  };

  nvInstaller = fetchurl {
    url = "https://download.nvidia.com/XFree86/Linux-x86_64/${nv}/NVIDIA-Linux-x86_64-${nv}-no-compat32.run";
    hash = "sha256-4IRFHbcwpt8p09dPZVdJxNI248lF99lLUgXoQxj+L5A=";
  };
in
stdenv.mkDerivation {
  pname = "gpu-unlock-firmware";
  version = "2.0.0";

  inherit src;

  nativeBuildInputs = [
    python3
    zstd
  ];

  buildPhase = ''
    runHook preBuild
    mkdir -p assets nvidia-src
    tar -xf ${nvKernelModuleSource} -C nvidia-src --strip-components=1
    python3 firmware/extract_gsp.py ${nvInstaller} assets
    python3 firmware/extract_boot_assets.py nvidia-src assets
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/firmware/gpu-unlock/${nv}
    install -Dm644 \
      assets/gsp_ga10x.bin \
      assets/gsp_boot_ga102.bin \
      assets/gsp_boot_desc_ga102.bin \
      assets/booter_load_ga102.bin \
      assets/falcon_loader.bin \
      $out/lib/firmware/gpu-unlock/${nv}/
    install -Dm644 assets/NVIDIA-LICENSE \
      $out/share/licenses/gpu-unlock-firmware/NVIDIA-LICENSE
    runHook postInstall
  '';

  meta = {
    description = "Pinned NVIDIA 610.43.03 firmware assets for gpu-unlock (GA102)";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.unfree;
    ci.skip = true;
  };
}
