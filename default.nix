{
  localSystem ? builtins.currentSystem,
  ...
}:

# Adapted from work by the TVL authors. Copyright remains until this file is
# Ship of Theseus'd

let
  readTree = import ./nix/readTree { };

  readRepo =
    args:
    readTree {
      inherit args;
      path = ./.;
      scopedArgs = {
        __findFile = _: _: throw "Do not import from NIX_PATH (<nixpkgs>) here!";
        builtins = builtins // {
          currentSystem = throw "use injected localSystem from readTree, not currentSystem";
        };
      };
    };

  eligibleForCi =
    target:
    # filter so we only build things that actually _build things_
    (target ? outPath)
    # filter so we do not build broken things
    && !(target.meta.broken or false)
    # filter so we skip targets explicitly opted out of CI
    && !(target.meta.ci.skip or false);
in

readTree.fix (
  self:
  (readRepo {
    inherit localSystem;
    dev = self;

    pkgs = self.third_party.nixpkgs;
    lib = self.third_party.nixpkgs.lib;

    members = import ./members.nix;
  })
  // {
    # Convenience/nice to have this at a top level
    members = import ./members.nix;

    # Only git-tracked files. Any system referencing dev.path (nixos
    # activation copies, the NIX_PATH <nixpkgs> shim) copies this into the
    # store, so a directory-tree filter here is whack-a-mole: local datasets,
    # .venvs, model weights etc. live under users/ and would otherwise be
    # dragged in wholesale. gitTracked requires uncommitted changes to be
    # committed before they appear in builds; tracked files are all that
    # matters (secrets/*.age are tracked). NB: fetchGit internally adds the
    # tracked files to the store — fine, they're a few MB.
    path =
      let
        fs = self.third_party.nixpkgs.lib.fileset;
      in
      fs.toSource {
        root = ./.;
        fileset = fs.gitTracked ./.;
      };

    # Narrow source for the <nixpkgs> shim (nix.nixPath / NIX_PATH).
    # Referencing dev.path in a system string would couple every system's
    # drv hash to the whole repo (any tracked-file change rebuilds all
    # systems). Everything the shim's imports touch lives under
    # third_party/{nixpkgs,nix,overrides}; nothing else is reachable from
    # it, so systems only rebuild when the pins, overlays, or the shim
    # files themselves change.
    nixpkgsShim =
      let
        fs = self.third_party.nixpkgs.lib.fileset;
      in
      fs.toSource {
        root = ./third_party;
        fileset = fs.unions [
          ./third_party/nixpkgs/global.nix
          ./third_party/nixpkgs/default.nix
          ./third_party/nix
          ./third_party/overrides
        ];
      };

    ci =
      let
        mkSystemDiscovery =
          isSystemPredicate:
          let
            inherit (builtins) concatStringsSep filter listToAttrs;

            targets = readTree.gather isSystemPredicate self;
            byPath =
              let
                paths = map (
                  t:
                  let
                    p = concatStringsSep "." t.__readTree;
                  in
                  if p != "" then
                    {
                      name = p;
                      value = t;
                    }
                  else
                    null
                ) targets;
              in
              listToAttrs (filter (x: x != null) paths);
          in
          {
            inherit targets byPath;
          };

        excluded = [
          # e.g.: self.path.to.package
        ];
        targets' = readTree.gather (
          target: ((eligibleForCi target) && (!builtins.elem target excluded))
        ) self;

        # Ensure the tool that needs to evaluate `ci.targets`
        # does not get included in `ci.targets`
        targets =
          let
            inherit (self.third_party.nixpkgs.lib.lists) hasPrefix;
            notInPipelines = e: !(hasPrefix [ "pipelines" ] e.__readTree);
          in
          builtins.filter notInPipelines targets';

        # Derivation that gcroots all built targets.
        gcroot =
          with self.third_party.nixpkgs;
          writeText "monorepo-gcroot" (
            builtins.concatStringsSep "\n" (
              lib.flatten (
                map (p: map (o: p.${o}) p.outputs or [ ]) # list all outputs of each drv
                  targets
              )
            )
          );

      in
      {
        inherit excluded targets gcroot;

        # Grouped system discovery for CI pipeline generation.
        # Use `ci.systems.nixos.targets` etc. to get all NixOS/darwin/home-manager configs.
        # Individual configs are at `systems.configs.<name>` (readTree natural path).
        systems = {
          nixos = mkSystemDiscovery (
            target: target ? __devAttrType && target.__devAttrType == "nixos-system"
          );
          darwin = mkSystemDiscovery (
            target: target ? __devAttrType && target.__devAttrType == "darwin-system"
          );
          "home-manager" = mkSystemDiscovery (
            target: target ? __devAttrType && target.__devAttrType == "home-manager-system"
          );
        };

        shells = mkSystemDiscovery (target: target ? __devAttrType && target.__devAttrType == "shell");

        # Static-analysis / meta checks (formatting, linting, etc.).
        # Use `ci.checks.formatting.targets` to get all formatting-check targets.
        # These are lightweight checks that gate merges but aren't real builds.
        checks = {
          formatting = mkSystemDiscovery (
            target: target ? __devAttrType && target.__devAttrType == "formatting-check"
          );
        };
      };
  }
)
