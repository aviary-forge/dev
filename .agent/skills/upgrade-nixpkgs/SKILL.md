---
name: upgrade-nixpkgs
description: Upgrade nixpkgs and companion pins (home-manager, nix-darwin, nixvim, nixpkgs-unstable) in this no-flake niv monorepo, then validate evaluation, builds, and runtime behavior. Use when bumping third_party/nix/sources.json to a new NixOS release or channel, pruning unstableOverlay/overrides, or debugging regressions from a pin bump.
---

# Upgrading nixpkgs pins

This repo has no flake. Pins live in `third_party/nix/sources.json` (niv) and
are consumed by `third_party/nixpkgs/default.nix` (overlays, stable + unstable
sets) and `nix/{nixos,darwin,home-manager}.nix` (system evaluation). Target:
a small pin-bump commit, then a validation pass covering every machine and CI
target.

## 1. Prep

- Work on a branch (`denbeigh/nixpkgs-YY.MM`), ideally in a git worktree so
  unrelated untracked files (`HANDOFF-*.md`, `TODO.md`, `build.log`,
  `users/denbeigh/chess/`, ...) never enter builds: `dev.path` is
  `gitTracked ./.`, so only tracked files are visible to Nix.
- Never `git add -A` / `git commit -a`; stage explicit paths.
- Resolve the upstream branch tips before editing:

```sh
for r in nixos/nixpkgs nix-community/home-manager nix-darwin/nix-darwin nix-community/nixvim; do
  git ls-remote "https://github.com/$r" 'refs/heads/nixos-YY.MM' 'refs/heads/release-YY.MM' 'refs/heads/nix-darwin-YY.MM' 'refs/heads/nixos-unstable'
done
```

## 2. Bump pins in `third_party/nix/sources.json`

Channel-locked pins to update together (branch, rev, sha256, url):

| pin | branch |
| --- | --- |
| `nixpkgs` | `nixos-YY.MM` |
| `home-manager` | `release-YY.MM` |
| `darwin` (nix-darwin) | `nix-darwin-YY.MM` |
| `nixvim` | `nixos-YY.MM` |
| `nixpkgs-unstable` | `nixos-unstable` |

For each new rev, fetch the tarball hash with the real URL:

```sh
nix-prefetch-url --unpack "https://github.com/<owner>/<repo>/archive/<rev>.tar.gz"
```

Put the resulting base32 hash in `sha256`, and update `branch`, `rev`, and
`url` to match. Do not hand-edit `sha256` or reuse an old hash.

**Do not use `NIV_OVERRIDE_*` for pins interpolated into strings** (e.g.
`"${dev.third_party.home-manager.src}/nixos"`). niv's override returns a plain
path with no store context; Nix copies it to a new store path and evaluation
fails with `path '...' is not valid`. Use a worktree with real rev/sha256
instead.

## 3. Read the release notes

Inspect the fetched sources (e.g.
`nix-instantiate --eval --strict -E '(import ./third_party/nix {}).nixpkgs.outPath'`
prints the store path to grep):

- nixpkgs: `nixos/doc/manual/release-notes/rl-YYMM.section.md`
- home-manager: `docs/release-notes/rl-YYMM.md`
- nix-darwin: `CHANGELOG`
- nixvim: `version-info.toml`

Grep the local nixpkgs source for modules/packages you use before guessing at
option and package changes.

## 4. Reconcile `third_party/nixpkgs/default.nix`

- `unstableOverlay` inherits packages from `nixpkgs-unstable`. A stale
  unstable pin can silently **downgrade** stable packages (e.g. prowlarr /
  jackett / sonarr / radarr). Compare versions between stable and unstable
  before and after the bump:

```sh
for p in prowlarr sonarr radarr jackett opentofu llama-cpp pi-coding-agent; do
  s=$(nix eval --impure --raw --expr "(import ./. {}).third_party.nixpkgs.$p.version")
  u=$(nix eval --impure --raw --expr "(import (import ./third_party/nix {}).nixpkgs-unstable {}).$p.version")
  echo "$p stable=$s unstable=$u"
done
```

  Bump `nixpkgs-unstable` too, then drop overlay entries that are no longer
  real upgrades (inheriting them drags unstable's glibc into their closures).

- Re-check every workaround/override and delete the ones upstream fixed:
  `pi-coding-agent` schema override, `curl-impersonate` override and
  `curlCffiTestSkipOverlay` (glibc ABI + curl-cffi test skips), custom
  `llama-cpp` override (`third_party/overrides/llama-cpp.nix`; upstream
  unstable head 1.1.1 matched the old b12977 src/npmDeps hashes),
  `pre-commit` overlay (26.11 moved `DOTNET_ROOT` into `env` — strip it from
  `env`; `identify` fixed pytestCheckHook propagation, so `dontUsePytestCheck`
  / `preCheck = ""` are no longer needed).
- Check for dead/renamed config: `allowUnfreeRedistributable`, stale
  `permittedInsecurePackages`, `lib.mdDoc`, `pkgs.system`,
  `nixfmt-rfc-style` alias warnings.

## 5. Home Manager module collisions

Diff upstream HM modules against our custom modules
(`users/denbeigh/modules/home-manager/`) for duplicate option paths. HM 26.11
added `programs.pi-coding-agent`, colliding with our custom module.

- Current state: pi migrated to upstream `programs.pi-coding-agent` (configured
  in `users/denbeigh/modules/home-manager/pi.nix`, enabled from
  `systems/machines/{esmerelda,lucifer}.nix`) with a local post-merge prune
  pass because upstream's `mutableSettings` merge does **not** prune stale
  `/nix/store/` entries or remove superseded `npm:` entries
  (`nix-community/home-manager#10021`). The prune script lives in
  `nix/mkPiPackage/prune-settings.nix`, wired via
  `dev.nix.mkPiPackage.pruneSettings` and ordered after upstream's
  `piCodingAgentMutableSettings` activation step.

## 6. Evaluation matrix

- Linux machines (`aviary`, `esmerelda`, `martha`, `livecd`):

```sh
nix-instantiate --eval --strict -E '(import ./. {}).systems.machines.<m>.drvPath'
```

- Darwin machines (`builder`, `lucifer`, `mutant`, `pablo`, `runt`) cross-eval
  on Linux — pass the target platform, because `nix/darwin.nix` (unlike
  `nix/nixos.nix`) does not re-import nixpkgs for the target platform:

```sh
nix-instantiate --eval --strict -E '(import ./. { localSystem = "aarch64-darwin"; }).systems.machines.<m>.drvPath'
```

- All CI targets and the drvmap:

```sh
nix eval --impure --json -f tools/ci/drvmap.nix drvmap
```

Known pre-existing failures (not regressions):

- `systems.home-manager/coder` is a raw HM config, not a system target: no
  `drvPath`; `.activationPackage.drvPath` fails on `package.terminfo` when
  `shouldGlWrap` is true (`glWrap` returns a shell script with no passthru).
- `typos` hits in `nix/dependency-analyzer/default.nix` and
  `rust/gcroot-manager/src/main.rs`.

### IFD gotcha

`pnpm2nix-nzbr` (used by `users/denbeigh/shortlink`) evaluates
`readFile (runCommand "toJSON" ...)` to parse `pnpm-lock.yaml`. On a clean
store `nix-instantiate --eval` fails with
`path '...-toJSON.drv' is not valid`. Use `nix-instantiate` without `--eval`,
or `nix eval` / `nix-build`, so the IFD can build.

## 7. Build verification

Build cheap, high-signal targets:

```sh
nix-build --no-out-link -A shell
nix-build --no-out-link -A tools.checks.nixfmt-check
nix-build --no-out-link -A infra.terraform.validated
nix-build --no-out-link -A tools.mono-switch
nix-build --no-out-link -A tools.pi-extensions-update
nix-build --no-out-link -A users.denbeigh.shortlink
nix-build --no-out-link -A users.denbeigh.neovim
nix-build --no-out-link -A rust.gcroot-manager -A rust.ci -A rust.gridder
```

Note readTree labels the Rust crates `tools.ci` / `users.denbeigh.gridder` in
`ci.targets`, but the actual attrs are `rust.<crate>`. Also build the pi
extensions/host, `gpu_unlock.mkModule`, and aviary service packages
(sonarr/radarr/prowlarr/jackett/harmonia/transmission_4/jellyfin/nginx/
buildkite-agent/tailscale/lego).

- Run the hook suite with the new toolchain: `nix-shell --run check`
  (`check-changed <base>` to scope). Known pre-existing typos above aside, any
  failure is a regression.
- Use `nix-build --dry-run` to gauge big closures before committing to a build.
- Do **not** build esmerelda blindly: `llama-cpp-server` CUDA compile is very
  long and esmerelda has `ci.skip = true`. Check hardware risks first — 26.11
  NVIDIA stable 620.73.04 vs `gpu_unlock` pinned firmware 610.43.03; kernel
  7.3.9 module compiles.

## 8. Behavior / operational notes to check

- `security.acme.keyType` default changed `ec256` -> `ec384` (certs
  regenerate; account key stays ec256; `dnsPropagationCheck` split).
- nginx `worker_processes` default is now `auto`.
- `services.prowlarr` still lacks radarr/sonarr systemd hardening; sonarr
  still writes `UMask = "0022"`.
- `services.buildkite-agents` still has no per-agent env option.
- `services.harmonia.gc` warns if both harmonia gc and `nix.gc` are automatic.
- `networking.firewall.checkReversePath` default `loose`;
  `boot.zfs.forceImportRoot` warning; openssh new PQ host key default.

## 9. Commit

Commit only the pin/config changes (explicit paths):

```sh
git add third_party/nix/sources.json third_party/nixpkgs/default.nix <other changed paths>
git commit -m "nixpkgs: upgrade pins to YY.MM"
```

Do not push unless asked. Never stage unrelated untracked files or unstaged
`AGENTS.md`.

## Checklist

- [ ] All five channel pins bumped with real rev/sha256/url.
- [ ] Release notes read for nixpkgs, HM, nix-darwin, nixvim.
- [ ] Stable vs unstable versions compared; `unstableOverlay` pruned.
- [ ] Overrides/workarounds re-checked and obsolete ones removed.
- [ ] Dead/renamed config and HM option collisions resolved.
- [ ] All Linux machines evaluate; Darwin machines cross-eval with
      `localSystem = "aarch64-darwin"`.
- [ ] `tools/ci/drvmap.nix` evaluates (IFD-safe invocation).
- [ ] Cheap/high-signal targets build; aviary service packages build.
- [ ] `nix-shell --run check` passes (known pre-existing typos excepted).
- [ ] Operational/behavior changes reviewed.
- [ ] Explicit-path commit; unrelated files untouched.
