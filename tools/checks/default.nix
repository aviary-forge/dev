{
  dev,
  pkgs,
  lib,
  members,
  ...
}:

let
  inherit (builtins) elem;
  inherit (pkgs) runCommand nixfmt-rfc-style;

  # Source filtered to only .nix files so this derivation only
  # rebuilds when .nix files change. Also excludes common build
  # artifact directories that cleanSourceFilter misses.
  nixSource = lib.cleanSourceWith {
    name = "nix-source";
    src = dev.path;
    filter =
      path: type:
      let
        base = baseNameOf path;
      in
      (lib.cleanSourceFilter path type)
      && (
        type == "directory"
        -> !(elem base [
          "_build" # dune/OCaml build artifacts
          "target" # Rust build artifacts
          "node_modules"
        ])
      )
      && (type == "directory" || lib.hasSuffix ".nix" path);
  };
in
{
  # Nix formatting check.
  #
  # Rust formatting is enforced in-tree via buildRustPackage
  # (see nix/buildRustPackage), which runs cargo fmt --check as part of
  # every crate's checkPhase.  Nix has no equivalent build phase, so we
  # check formatting here as a standalone CI target.
  nixfmt-check =
    runCommand "nixfmt-check"
      {
        nativeBuildInputs = [ nixfmt-rfc-style ];
        src = nixSource;
        meta = {
          ci.skip = false;
          owners = with members; [ denbeigh ];
        };
      }
      ''
        nix_files=$(find "$src" -name '*.nix' -type f -not -path '*/rust/Cargo.nix' | sort)
        if [ -z "$nix_files" ]; then
          touch "$out"
          exit 0
        fi
        nixfmt --check $nix_files
        touch "$out"
      ''
    // {
      __devAttrType = "formatting-check";
    };

  # Hoist the check so readTree's subtarget mechanism makes it a CI target:
  # plain attrs of an attrset node are invisible to ci.targets discovery, so
  # without this nothing in CI runs it (see infra/terraform for the pattern).
  meta.ci.targets = [ "nixfmt-check" ];
}
