{
  lib,
  stdenv,
  kernel,
  kernelModuleMakeFlags,
  src,
}:

stdenv.mkDerivation {
  pname = "gpu-unlock";
  version = "2.0.0-${kernel.version}";

  inherit src;

  __structuredAttrs = true;

  nativeBuildInputs = kernel.moduleBuildDependencies;

  hardeningDisable = [ "pic" ];

  # The upstream Makefile defaults KDIR to /lib/modules/$(uname -r)/build,
  # which does not exist in the sandbox; a make command-line assignment
  # overrides its KDIR ?=. The module sources live in kernel/gpu_unlock/
  # under the checkout root, hence -C (a sourceRoot into the tree does
  # not work with a directory src).
  buildPhase = ''
    runHook preBuild
    make -C kernel/gpu_unlock ''${makeFlags[@]}
    runHook postBuild
  '';

  makeFlags = kernelModuleMakeFlags ++ [
    "KDIR=${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
  ];

  installPhase = ''
    install -D kernel/gpu_unlock/gpu_unlock.ko $out/lib/modules/${kernel.modDirVersion}/misc/gpu_unlock.ko
  '';

  meta = {
    description = "Ampere pre-driver hardware unlock (full-rate FP16/BF16/TF32 tensor cores)";
    platforms = lib.platforms.linux;
    license = lib.licenses.gpl2Only;
  };
}
