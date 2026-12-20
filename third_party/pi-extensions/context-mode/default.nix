# context-mode — https://www.npmjs.com/package/context-mode
#
# Pinned to the version currently installed ad-hoc via `pi install`; see
# versions.json and docs/pi-packaging-plan.md.
#
# Note: nixpkgs 26.11 now ships a `context-mode` package, but it is the
# standalone CLI/MCP server (packaged with a bun wrapper at upstream's older
# 1.0.143, and not a cwd-loadable pi package dir: it omits the pi entrypoint
# and node_modules). It cannot replace this derivation, so we still build the
# pi package here with the same mkPiPackage machinery as the other extensions.
#
# context-mode 2.x ships no npm dependencies at all — the runtime is bundled
# into the mjs entrypoints and there is no postinstall script — but the
# tarball still has no package-lock.json. The vendored lockfile is therefore
# dependency-free, and forceEmptyCache lets buildNpmPackage accept the empty
# dependency cache instead of failing in fetchNpmDeps. The package dir is
# pi-package shaped as-is (`pi.extensions` = ./pi/index.js), so no build step
# is needed.
{
  dev,
  members,
  ...
}:
let
  versions = builtins.fromJSON (builtins.readFile ../versions.json);
in
dev.nix.mkPiPackage {
  pname = "context-mode";
  version = versions.context-mode;
  # sha256 of the npm tarball (`nix hash file --type sha256 --base64`)
  srcHash = "sha256-0mTGx/4LP9vKnSwTXd72Fpst5E/87E3D6OseErVHDlE=";
  npmDepsHash = "sha256-gsFQzu3mMUzKk7Heo8piCvk6HDzILTByMlomBUqqxLo=";
  forceEmptyCache = true;

  # The npm tarball ships no package-lock.json. The vendored lockfile was
  # generated with `npm install --package-lock-only --lockfile-version 3
  # --omit=peer`; 2.x has no dependencies so it is empty.
  postPatch = ''
    cp ${./package-lock.json} package-lock.json
  '';

  meta.owners = with members; [ denbeigh ];
}
