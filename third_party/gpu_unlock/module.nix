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
  #
  # Install via kbuild's modules_install instead of copying the .ko: the
  # 26.11 kernel has CONFIG_MODULE_SIG=y with the sign rule overridden to
  # kmodigest, which runs at modules_install and writes the per-module
  # gpu_unlock.ko.cer certificate next to the module. The kernel-modules
  # aggregator concatenates those certs into modules.cer, so a module
  # installed without one breaks the modules tree build.
  makeFlags = kernelModuleMakeFlags ++ [
    "KDIR=${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    "INSTALL_MOD_PATH=${placeholder "out"}"
    "INSTALL_MOD_DIR=misc"
  ];

  buildPhase = ''
    runHook preBuild
    make -C kernel/gpu_unlock ''${makeFlags[@]}
    runHook postBuild
  '';

  installFlags = [
    "-C"
    "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    "M=$(PWD)/kernel/gpu_unlock"
  ];

  installTargets = [ "modules_install" ];

  meta = {
    description = "Ampere pre-driver hardware unlock (full-rate FP16/BF16/TF32 tensor cores)";
    platforms = lib.platforms.linux;
    license = lib.licenses.gpl2Only;
  };
}
