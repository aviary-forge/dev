# Pin llama-cpp ahead of the nixpkgs-unstable pin.
#
# 1.2.0 is in nixpkgs master (076a479d8d, 2026-12-19) but not yet in
# nixos-unstable. The master bump only changes version/src, npmDepsHash and
# the informational buildNumber/buildCommit baked into the binary/UI, so
# patch those onto the pinned unstable derivation instead of moving the pin.
#
# When bumping llama.cpp: update version/hash/npmDepsHash/buildNumber/
# buildCommit from nixpkgs master, and re-check disabledTests below (if any
# excluded test is a FIXTURES_SETUP with surviving dependents, ctest's
# --exclude-from-file can be ignored; see upstream master's list).
{
  llama-cpp,
  fetchFromGitHub,
  fetchNpmDeps,
  lib,
  version ? "1.2.0",
  hash ? "sha256-lXTHl74vx6vzPJnHvajH0CCKd9y0rUM7KJZzZm7UmmM=",
  npmDepsHash ? "sha256-DTRhawes52okfj8z8F5fhrU7KeAOUoxyAcb1xaaRyiw=",
  buildNumber ? "13368",
  buildCommit ? "7b923e6",
  ...
}@args:

let
  src = fetchFromGitHub {
    owner = "ggml-org";
    repo = "llama.cpp";
    tag = "v${version}";
    inherit hash;
  };

  # The pinned nixpkgs package's npmDeps are for its own src; rebuild the
  # fixed-output deps fetch against the bumped tarball.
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

  overrideArgs = builtins.removeAttrs args [
    "llama-cpp"
    "fetchFromGitHub"
    "fetchNpmDeps"
    "lib"
    "version"
    "hash"
    "npmDepsHash"
    "buildNumber"
    "buildCommit"
  ];
in
(llama-cpp.override overrideArgs).overrideAttrs (oldAttrs: {
  inherit
    version
    src
    npmDeps
    npmDepsHash
    ;

  preConfigure = ''
    pushd ui/apps/chat
    LLAMA_BUILD_NUMBER=${buildNumber} npm run build
    popd
  '';

  # buildNumber/buildCommit are captured in the package's let-block, so swap
  # the informational CMake features they already emitted.
  cmakeFlags = map (
    flag:
    if lib.hasPrefix "-DLLAMA_BUILD_NUMBER:STRING=" flag then
      "-DLLAMA_BUILD_NUMBER:STRING=${buildNumber}"
    else if lib.hasPrefix "-DLLAMA_BUILD_COMMIT:STRING=" flag then
      "-DLLAMA_BUILD_COMMIT:STRING=${buildCommit}"
    else
      flag
  ) oldAttrs.cmakeFlags;
})
