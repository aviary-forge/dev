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
  `age.secrets` in the machine config). No plaintext secrets in the repo.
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
- Prowlarr: nixpkgs 26.05's module lacks the radarr/sonarr systemd
  hardening; `ahoy.nix` adds it.
- Security scanning notes: `vulnix` is noisy (NVD name collisions:
  git→Jenkins plugin, curl→Rust crate, etc.); scan both
  `/run/current-system` and `/run/booted-system`. `systemd-analyze
  security` is useful. The testssl binary is `testssl.sh`. A remote
  `53/tcp` hit from a laptop is usually local DNS interception, not a
  host service (verify from the host itself).
