{
  dev ? import ./. { },
  ...
}:

let
  pkgs = dev.third_party.nixpkgs;
  inherit (pkgs) lib;
in
pkgs.mkShell {
  packages =
    # Local wrappers first: nix-shell resolves duplicate command names by
    # input order, and stdenv pulls coreutils in ahead of everything else —
    # coreutils ships a `fmt`, so the wrapper has to come first to shadow it.
    [
      dev.tools.git-hooks.setup-pre-commit
      dev.tools.git-hooks.check
      dev.tools.git-hooks.check-changed
      dev.tools.git-hooks.fmt
      dev.tools.ci-helpers.ci-status
      dev.tools.ci-helpers.ci-watch
      dev.tools.ci-helpers.ci-local
      dev.tools.mono-switch
    ]
    ++ (with pkgs; [
      stdenv.cc
      buildkite-cli
      nixfmt
      fenix.latest.rustfmt
      pre-commit
      uv
      ty
      ruff
      statix
      # Hook tools. The generated pre-commit config pins absolute store paths,
      # so the hooks don't resolve through PATH — these are here so the same
      # tools are runnable by hand, and so tools that sniff the environment
      # (ty's module resolution) see the same thing in and out of pre-commit.
      git
      typos
      taplo
      opentofu
      tflint
      # The CI helpers shell out to these.
      gh
      jq
    ]);

  shellHook = ''
    ${lib.getExe dev.tools.git-hooks.setup-pre-commit}
  '';

  meta.owners = with dev.members; [ denbeigh ];
}
