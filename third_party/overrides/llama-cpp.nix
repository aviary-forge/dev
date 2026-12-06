{
  llama-cpp,
  fetchFromGitHub,
  fetchNpmDeps,
  version ? "12977",
  hash ? "sha256-TbaztJwADE4M3BsdAQ/tz44UuzHWDRU6uWZWInzjgLw=",
  npmDepsHash ? "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=",

  blasSupport ? true,
  cudaSupport ? true,
  rocmSupport ? false,
  metalSupport ? false,
}:

let
  src = fetchFromGitHub {
    owner = "ggml-org";
    repo = "llama.cpp";
    tag = "b${version}";
    inherit hash;
    leaveDotGit = true;
    # TODO: keep? remove?
    postFetch = ''
      git -C "$out" rev-parse --short HEAD > $out/COMMIT
      find "$out" -name .git -print0 | xargs -0 rm -rf
    '';
  };
in
(llama-cpp.override {
  inherit
    cudaSupport
    rocmSupport
    metalSupport
    blasSupport
    ;
}).overrideAttrs
  (oldAttrs: {
    inherit version src npmDepsHash;

    # npmDeps for the version used in nixpkgs-unstable and this version are not
    # guaranteed to be the same.
    npmDeps = fetchNpmDeps {
      name = "llama-cpp-${version}-npm-deps";
      inherit src;
      patches = [ ];
      inherit npmDepsHash;
      hash = npmDepsHash;
      preBuild = ''
        pushd ui/apps/chat
      '';
    };
    # Enable native CPU optimizations (AVX, AVX2, etc.)
    cmakeFlags = (oldAttrs.cmakeFlags or [ ]) ++ [
      "-DGGML_NATIVE=ON"
    ];
    # Disable Nix's march=native stripping
    preConfigure = ''
      export NIX_ENFORCE_NO_NATIVE=0
      ${oldAttrs.preConfigure or ""}
    '';
    meta = {
      badPlatforms = [ ];
    };

    # Synced from nixpkgs master for this version. When bumping the llama.cpp
    # tag, re-check upstream's list — if any excluded test is a FIXTURES_SETUP
    # with surviving dependents (e.g. test-download-model), ctest 4.4.4's
    # --exclude-from-file silently re-adds it and the dependent tests go
    # Not Run, so the list must stay complete w.r.t. the fixture graph or
    # exclusions fail with zero diagnostics. (A --exclude-regex workaround
    # avoids the re-add but is not upstream-idiomatic; upstream's list at
    # master has the fixture graph complete, so plain disabledTests works.)
    # Upstream file:
    # https://github.com/NixOS/nixpkgs/blob/master/pkgs/by-name/ll/llama-cpp/package.nix
    disabledTests = [
      "test-tokenizers-ggml-vocabs"
      "test-download-model"
      "test-arg-parser"
      "test-thread-safety"
      "test-llama-context-model"
      "test-conversion-fp8"
      "test-kv-cache-scales"
    ];
  })
