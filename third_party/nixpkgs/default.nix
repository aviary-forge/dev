# NOTE: this file is primarily the work of the TVL authors and carries the
# associated license thereof (MIT)

# This file imports the pinned nixpkgs sets and applies relevant
# modifications, such as our overlays.
#
# The actual source pinning happens via niv in //third_party/nix
#
# Note that the attribute exposed by this (third_party.nixpkgs) is
# "special" in that the fixpoint used as readTree's config parameter
# in //default.nix passes this attribute as the `pkgs` argument to all
# readTree derivations.

{
  # the niv pin set (//third_party/nix). Explicit so this file can be
  # evaluated outside the readTree fixpoint (e.g. as the global <nixpkgs>).
  pins ? import ../nix { },
  externalArgs ? { },
  devOverlays ? true,
  localSystem ? externalArgs.localSystem or builtins.currentSystem,
  crossSystem ? externalArgs.crossSystem or localSystem,
  # additional overlays to be applied.
  # Useful when calling this file in a view exported from the monorepo.
  additionalOverlays ? [ ],
  ...
}:

let
  # Arguments passed to both the stable nixpkgs and the main, unstable one.
  # Includes everything but overlays which are only passed to unstable nixpkgs.
  commonNixpkgsArgs = {
    # allow users to inject their config into builds (e.g. to test CA derivations)
    config = (externalArgs.nixpkgsConfig or { }) // {
      allowUnfree = true;
      allowBroken = true;
      # Forbids our meta.ci attribute
      # https://github.com/NixOS/nixpkgs/pull/191171#issuecomment-1260650771
      checkMeta = false;
    };

    inherit localSystem crossSystem;
  };

  # import the nixos-unstable package set, or optionally use the
  # source (e.g. a path) specified by the `nixpkgsBisectPath`
  # argument. This is intended for use-cases where the monorepo is
  # bisected against nixpkgs to find the root cause of an issue in a
  # channel bump.
  nixpkgsSrc = externalArgs.nixpkgsBisectPath or pins.nixpkgs;
  # Overlay to expose the nixpkgs commits we are using to other Nix code.
  commitsOverlay = _: _: {
    nixpkgsCommits = {
      stable = pins.nixpkgs.rev;
      unstable = pins.nixpkgs-unstable.rev;
    };
  };

  # TODO: this might need to move to home-manager config?
  # home-manager should get the nixpkgs source, but not the overlays...
  nixglOverlay =
    final: _:
    let
      isIntelX86Platform = final.system == "x86_64-linux";
    in
    {
      nixgl = import pins.nixgl {
        pkgs = final;
        enable32bits = isIntelX86Platform;
        enableIntelX86Extensions = isIntelX86Platform;
      };
    };

  rustOverlay =
    final: prev:
    let
      fenixSrc = import "${pins.fenix}/default.nix";
      fenix = prev.callPackage fenixSrc { };
      craneLib = prev.callPackage "${pins.crane}/lib" { };
    in
    {
      inherit fenix;
      inherit craneLib;
    };

  nixpkgsUnstable = import pins.nixpkgs-unstable commonNixpkgsArgs;
  unstableOverlay = final: prev: {
    # Pull these from unstable to track newer versions than the stable channel.
    # On the current pins only these two are real upgrades.
    inherit (nixpkgsUnstable) llama-cpp pi-coding-agent;
  };

  preCommitNoChecksOverlay = final: prev: {
    pre-commit = prev.pre-commit.overridePythonAttrs (old: {
      doCheck = false;
      env = builtins.removeAttrs (old.env or { }) [ "DOTNET_ROOT" ];
    });
  };

  overridesOverlay =
    final: prev:
    let
      mkLlama = import ../overrides/llama-cpp.nix;
      llamaArgs = {
        inherit (prev) llama-cpp;
        inherit (nixpkgsUnstable) fetchFromGitHub fetchNpmDeps lib;
      };

      # Wrap an mkShell-family constructor so its results carry the CI
      # discovery marker.
      mkStampedShell =
        mkShell': args:
        (mkShell' args).overrideAttrs (old: {
          passthru = old.passthru or { } // {
            __devAttrType = "shell";
          };
        });
    in
    {
      # Stamp shells so we can enumerate them for CI.
      mkShell = args: mkStampedShell prev.mkShell args;
      mkShellNoCC = args: mkStampedShell prev.mkShellNoCC args;

      llama-cpp = mkLlama llamaArgs;

      llama-cpp-server = mkLlama (
        llamaArgs
        // {
          cudaSupport = true;
          blasSupport = true;
          metalSupport = false;
        }
      );

      llama-cpp-client = mkLlama (
        llamaArgs
        // {
          cudaSupport = false;
          metalSupport = prev.stdenvNoCC.targetPlatform.isDarwin;
        }
      );
    };

in
import nixpkgsSrc (
  commonNixpkgsArgs
  // {
    overlays = [
      commitsOverlay
      unstableOverlay
      nixglOverlay
      preCommitNoChecksOverlay
      overridesOverlay
    ]
    # devOverlays controls the repo-specific dev overlays (rust/fenix).
    ++ (
      if devOverlays then
        [
          # (import "${pins.fenix}/overlay.nix")
          rustOverlay
        ]
      else
        [ ]
    )
    # additionalOverlays is always applied, on top of everything above.
    ++ additionalOverlays;
  }
)
