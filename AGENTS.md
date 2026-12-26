# AGENTS.md — ~/dev (aviary-forge/dev)

Monorepo for NixOS/darwin/home-manager configs, packages and CI tools.
No flake: targets are discovered by the custom readTree in `default.nix`,
nixpkgs is pinned via niv in `third_party/nix/sources.json`, and
`third_party/nixpkgs/global.nix` is the `<nixpkgs>` shim.
`dev.path` is git-tracked files only — untracked files never enter builds
or checks. `git status` usually has unrelated untracked dirs
(`users/denbeigh/chess/`, `docs/`, etc.); never `git add -A`.

## Layout

- `systems/machines/<name>.nix` — NixOS systems via
  `dev.nix.nixos.eval { system; configuration; }`. `aviary` is the
  public-facing server; see `systems/machines/aviary.nix` for its
  services and exposure. The target attrset exposes only `drvPath`,
  `outPath`, `activate`, `system`, `vm`, `meta` — not `config`.
- `modules/<feature>/{default,nixos}.nix` — feature modules auto-imported
  by `modules/all.nix`; must be inert unless enabled. Key ones:
  `reverse-proxy` (nginx vhosts), `nix-cache` (harmonia), `ci` (buildkite
  agents), `ssh`, `tailscale`, `docker`.
- `users/denbeigh/...` — persona modules; `profiles/nixos.nix` imports
  them explicitly. `users/denbeigh/modules/nixos/default.nix` maps extra
  modules (`cloud`, `bullshit`, ...); check which are imported before
  assuming a machine's defaults (some carry machine-specific config).
- `secrets/*.age` + `secrets/secrets.nix` — agenix; decrypted to
  `/run/agenix` at runtime with per-secret ownership/mode (see
  `age.secrets` in the machine config). No plaintext secrets or age
  identities in `secrets/`: `mkSecrets` copies only the declared files via
  a filtered `builtins.path` to the store, and fails on missing/non-regular
  declared files.
- `docs/public-nix-cache-exposure.md` — threat model for the public
  nix-cache.
- `tools/git-hooks` — the generated pre-commit config (every hook entry pinned
  to a store path) plus the `check`/`check-changed`/`fmt`/`setup-pre-commit`
  wrappers; `tools/ci` is the Rust CI orchestrator; `tools/ci-helpers` holds
  the `ci-status`/`ci-watch`/`ci-local` scripts.

## Build / check / CI

- Formatting: `nix-build --no-out-link -A tools.checks.nixfmt-check`
  (nixfmt-rfc-style; tracked `.nix` files, excludes `rust/Cargo.nix`).
- Hook suite (`tools/git-hooks`; one generated pre-commit config shared by the
  git hook, the wrappers and CI):
  - `nix-shell --run setup-pre-commit` — install `.git/hooks/pre-commit`
    (idempotent, worktree-aware; the shellHook already does it).
  - `nix-shell --run check` — full suite over the working tree, including
    untracked files git does not ignore. Agents create files without staging
    them, so a tracked-only view would miss exactly the new files. Relevant
    corollary: anything not gitignored is treated as a source file — build
    artifacts (`target/`) must stay ignored.
  - `nix-shell --run check-changed` — the same suite over files changed vs the
    merge-base with `origin/trunk` (fetches the trunk tip first, falls back to
    the local ref and finally to HEAD). Pass a base ref to pin it and skip the
    fetch.
  - `nix-shell --run fmt` — write-mode formatters (nixfmt, rustfmt, ruff
    format, taplo format, tofu fmt) over those same changed files, for
    auto-fixing.
- CI parity: the static pipeline runs the hook suite over the files changed on
  this branch (`hooks` step, `check-changed` semantics), so a hook failure
  gates the branch instead of only showing up on a laptop. It is scoped to
  changed files because the suite does not pass repo-wide yet — pre-existing
  typos in `nix/dependency-analyzer/default.nix` and
  `rust/gcroot-manager/src/main.rs`. (`ty` also reports unresolved `pytest`
  imports when the hooks run outside `nix-shell`; in-shell it passes.)
  Scoping is per-hook: only hooks that receive filenames are limited to changed
  files — `statix`, `tflint`, `uv lock --check` and `Cargo.nix` set
  `pass_filenames: false` and still run repo-wide, so a failure there may be
  about code this branch never touched. `tools.checks.nixfmt-check` is hoisted
  into `dev.ci.targets` via `meta.ci.targets` and still checks every tracked
  `.nix` file.
- 26.11 toolchain notes: the hook suite (ty 1.4.0, ruff 0.17.4, typos 1.52.0,
  statix, taplo, tflint, tofu, nixfmt, rustfmt) passes apart from the two known
  typos above. `users.denbeigh.shortlink` builds with pnpm 12.9.0 / lockfile 9
  on the existing `pnpm2nix-nzbr` pin; Python tools build with Python 3.13 /
  uv2nix; Rust crates via crate2nix; pi extensions build on Node 24
  (`context-mode`'s native `better-sqlite3` rebuild works).
- CI helpers: `ci-status [<rev>]` prints the Buildkite status contexts GitHub
  has for HEAD (exit non-zero on failure/error; `ci-watch` polls until
  terminal), and `ci-local [--dry-run]` runs `ci-orchestrator pipeline-gen` +
  `build` to build the targets this branch changed, with no Buildkite env
  needed. Both expect `gh` auth; owner/repo comes from the `origin` remote.
- Evaluate a system:
  `nix-instantiate --eval --strict -E '(import ./. {}).systems.machines.aviary.drvPath'`
  (does not write the `.drv`; use `nix-build` to actually build).
- Build system + activate script:
  `nix-build --no-out-link -A systems.machines.aviary.activate`.
  To inspect generated config, read the built system's `etc` symlink
  (unit files, generated `nginx.conf`, tmpfiles rules, etc.).
- Build and activate a config in one step:
  `mono-switch --target systems.machines.aviary.activate`. Target and repo root
  are cached in `/etc/monorepo-target`, so later runs need no arguments.
- CI: Buildkite (`pipelines/default.yaml`); branch builds diff changed
  targets vs `trunk` via `tools/ci` drvmap. Check status with
  `gh api repos/aviary-forge/dev/commits/<sha>/status` (or `ci-status`)
  — `ci-local` does the same diff locally. Default branch is
  `trunk`; work on `denbeigh/<topic>` branches.

## Evaluation / upgrade gotchas

Full pin-bump procedure: `.agent/skills/upgrade-nixpkgs/SKILL.md` (release
notes, pin table, evaluation matrix, build list). The notes below are the
repo-specific gotchas that complement it.

- Cross-evaluating darwin configs from a Linux host: `nix/darwin.nix` (unlike
  `nix/nixos.nix`) does not re-import nixpkgs for the target platform, so
  `pkgs.stdenv.hostPlatform` reflects the eval host. Pass the target platform:
  `nix-instantiate --eval --strict -E '(import ./. { localSystem = "aarch64-darwin"; }).systems.machines.builder.drvPath'`.
  Without it, darwin modules see Linux `pkgs` and fail (e.g.
  `modules/tailscale/nixos.nix` gets imported and `services.tailscale.port` is
  missing). `systems/home-manager/coder.nix` is a raw HM config, not a target:
  it has no `drvPath` (use `.activationPackage.drvPath`), and currently fails
  evaluation on `package.terminfo` when `shouldGlWrap` is true (`glWrap`
  returns a shell script with no passthru) — pre-existing.
- Testing a nixpkgs pin bump: use a git worktree and edit
  `third_party/nix/sources.json` with real rev/sha256 (e.g.
  `nix-prefetch-url --unpack <tarball>`). Do not use `NIV_OVERRIDE_*` for pins
  that are interpolated into strings (e.g.
  `${dev.third_party.home-manager.src}/nixos`): niv's override returns a plain
  path without store context, so Nix copies it to a new store path and
  evaluation fails with `path '...' is not valid`.
- `pnpm2nix-nzbr` (used by `users/denbeigh/shortlink`) evaluates
  `readFile (runCommand "toJSON" ...)` to parse `pnpm-lock.yaml` (IFD).
  `nix-instantiate --eval` fails on a clean store with
  `path '...-toJSON.drv' is not valid`; use `nix-instantiate` without `--eval`
  or `nix eval` to let the IFD build. `nix eval --impure --json -f
  tools/ci/drvmap.nix drvmap` is the CI entry point and works.
- `third_party/nixpkgs/default.nix` overlay layout after 26.11:
  `unstableOverlay` inherits only `llama-cpp` and `pi-coding-agent` from the
  `nixpkgs-unstable` pin (inheriting drags unstable's glibc into the closure);
  `preCommitNoChecksOverlay` sets `doCheck = false` and strips `DOTNET_ROOT`
  from `env` so `pre-commit` doesn't pull a source-built dotnet-sdk on darwin;
  `third_party/overrides/llama-cpp.nix` pins llama-cpp to 1.2.0 on top of the
  unstable package (which is still 1.1.1 on the pinned `nixos-unstable`; 1.2.0
  is in nixpkgs master) and `overridesOverlay` routes `llama-cpp`,
  `llama-cpp-server` and `llama-cpp-client` through it. When bumping it, sync
  version/src hash/npmDepsHash/buildNumber/buildCommit from nixpkgs master and
  drop the override once the unstable pin catches up. Re-check this list every
  bump: compare stable vs unstable versions and drop entries that are no
  longer upgrades — a stale unstable pin silently downgrades packages (e.g.
  prowlarr/jackett).
- Home Manager pi-coding-agent: HM 26.11 ships upstream
  `programs.pi-coding-agent`, and `users/denbeigh/modules/home-manager/pi.nix`
  configures it directly — package is
  `third_party/pi-extensions/pi-coding-agent-host` (needed for the
  pi-server/pi-protocol async-runner peers), `mutableSettings = true` (pi
  rewrites settings.json at runtime), plus the nix-packaged extension list and
  skills. Upstream's identity-based package merge does **not** remove dropped
  declarations (`nix-community/home-manager#10021`), so a changed
  `/nix/store/<hash>` path would leave the old path behind and pi would load
  both copies. A post-merge activation step (`piPruneStalePackages`, using
  `dev.nix.mkPiPackage.pruneSettings` / `nix/mkPiPackage/prune-settings.nix`)
  prunes stale store paths and superseded `npm:` entries.
  `systems/machines/{esmerelda,lucifer}.nix` enable
  `programs.pi-coding-agent.enable`.
- Dead/deprecated config from the 26.11 bump: `lib.mdDoc` no longer exists in
  `lib`, so the references in `users/denbeigh/modules/nixos/transmission.nix`
  and `wireguard.nix` are dead (hidden at eval because `description` is lazy);
  `pkgs.system` and `pkgs.nixfmt-rfc-style` are deprecated aliases (use
  `pkgs.stdenv.hostPlatform.system` / `pkgs.nixfmt`); `allowUnfreeRedistributable`
  was a dead config key; the stale dotnet-6 `permittedInsecurePackages` entries
  came out (26.11 sonarr/radarr run on dotnet 10).
- Rust workspace crates are `rust.<crate>` (`rust.gcroot-manager`, `rust.ci`,
  `rust.gridder`); readTree labels them `tools.ci` / `users.denbeigh.gridder`
  in `ci.targets` via `__readTree`, so `-A tools.ci` is not the crate.

## NixOS hosts

- Deploy: build `activate` as above, run it as root on the host (sets the
  system profile and runs `switch-to-configuration switch`). Kernel and
  PID 1 only change on reboot — compare `/run/booted-system` vs
  `/run/current-system` and uptime. `switch` restarts changed services
  onto new binaries, but early-boot daemons/kernel stay old until reboot.
- NixOS store paths are world-readable, so generated firewall/nginx/
  systemd config can be inspected without root: `systemctl cat <unit>`,
  `/nix/store/...-nginx.conf`, `/nix/store/...-firewall-start`.
- Reverse-proxy gotcha: per-service vhost does
  `svc.extraConfig // { locations."/".proxyPass = ...; }` — shallow
  merge, so a service's `extraConfig.locations` is clobbered. Jellyfin's
  custom locations/websocket config in `ahoy.nix` are currently dead code
  (and the `" = socket"` location key looks typo'd); HSTS is added via
  the combined `extraConfig` string.
- Sonarr writes `/var/lib/sonarr/.config/NzbDrone/config.xml` 0644;
  `ahoy.nix` tmpfiles tightens dir 0700 / file 0600. Don't set the
  service `UMask` — Sonarr also writes imported media that Jellyfin (not
  in `media`) needs to read.
- Prowlarr: nixpkgs' module (still true on 26.11) lacks the radarr/sonarr
  systemd hardening; `ahoy.nix` adds it.
- Behaviour changes from 26.11 to expect on the next `aviary` switch:
  `security.acme.keyType` default moved `ec256` -> `ec384`, so certs regenerate
  (account key stays ec256; `dnsPropagationCheck` split into
  authoritative/recursive); `services.harmonia` gained `gc.*` options, but don't
  enable `services.harmonia.gc.automatic` alongside `nix.gc.automatic` (warns);
  nginx `worker_processes` default is now `auto`;
  `networking.firewall.checkReversePath` defaults to `loose` (repo sets it
  explicitly); OpenSSH now generates a PQ host key by default.
- `services.buildkite-agents` still has no per-agent `environment` option, so
  `graphqlTokenHook` in `modules/ci/nixos.nix` is still required.
- `esmerelda`: don't build blindly — `llama-cpp-server` CUDA compile is very
  long and the machine sets `ci.skip = true`. 26.11 ships NVIDIA 620.73.04 while
  `third_party/gpu_unlock/firmware.nix` pins 610.43.03; validate GPU unlock on
  hardware before switching. Kernel 7.3.9 compiles the gpu_unlock module, and
  `gpu_unlock.firmware` itself is `ci.skip` and was never built.
- Security scanning notes: `vulnix` is noisy (NVD name collisions:
  git→Jenkins plugin, curl→Rust crate, etc.); scan both
  `/run/current-system` and `/run/booted-system`. `systemd-analyze
  security` is useful. The testssl binary is `testssl.sh`. A remote
  `53/tcp` hit from a laptop is usually local DNS interception, not a
  host service (verify from the host itself).

## Darwin hosts

- `builder`, `lucifer`, `mutant`, `pablo`, `runt` — all evaluate on 26.11 when
  cross-evaluated from Linux (see the `localSystem` gotcha above).
- Per-machine quirks: `pablo` sets `nix.enable = false` (clyde owns nix there)
  plus a manual `environment.variables.NIX_PATH` pointing at the monorepo shim
  and HM `nix.settings` in `extra-*` form; `lucifer` sets
  `ids.gids.nixbld = 30000`; `system.stateVersion` is 5 (6 on `builder`) and
  `system.primaryUser` differs per machine. Homebrew is not used.
- `users.denbeigh.neovim` (nixvim 26.11) builds on Linux — that proves eval and
  derivation only. Darwin *activation* is unvalidated; it needs a real macOS
  host.
