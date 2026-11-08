{ pkgs, ... }:

let
  # Pinned upstream source. fetchgit, not fetchFromGitHub: the repo's
  # .gitattributes export-ignores /kernel and /firmware, which strips them
  # from GitHub archive tarballs. A full checkout keeps everything.
  # Bump rev + hash together; VERSION upstream is 2.0.0.
  src = pkgs.fetchgit {
    url = "https://github.com/Zagitta/gpu-unlock";
    rev = "7eb51bccae0a0b7e599e084d971170e9a1e82d0c";
    hash = "sha256-eAnz4PrNkCVWvmPnDXoIFXuj2/7mIXmLURCL2c9QBNU=";
  };
in
{
  inherit src;

  # Kernel-independent: signed NVIDIA firmware blobs extracted from the
  # pinned 610.43.03 inputs. Installs to lib/firmware/gpu-unlock/610.43.03/.
  # Only the GA102 (RTX 3090) file set is installed; gsp_ga10x.bin alone
  # is ~81MB, so installing every family would bloat the initrd for
  # hardware this repo doesn't have.
  firmware = pkgs.callPackage ./firmware.nix { inherit src; };

  # The kernel module is kernel-specific (vermagic), so it is built
  # against whatever kernelPackages the consuming NixOS configuration
  # selected, rather than the pinned pkgs' default kernel.
  mkModule = kernelPackages: kernelPackages.callPackage ./module.nix { inherit src; };
}
