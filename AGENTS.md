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

## Build / check / CI

- Formatting: `nix-build --no-out-link -A tools.checks.nixfmt-check`
  (nixfmt-rfc-style; tracked `.nix` files, excludes `rust/Cargo.nix`).
- Evaluate a system:
  `nix-instantiate --eval --strict -E '(import ./. {}).systems.machines.aviary.drvPath'`
  (does not write the `.drv`; use `nix-build` to actually build).
- Build system + activate script:
  `nix-build --no-out-link -A systems.machines.aviary.activate`.
  To inspect generated config, read the built system's `etc` symlink
  (unit files, generated `nginx.conf`, tmpfiles rules, etc.).
- CI: Buildkite (`pipelines/default.yaml`); branch builds diff changed
  targets vs `trunk` via `tools/ci` drvmap. Check status with
  `gh api repos/aviary-forge/dev/commits/<sha>/status`. Default branch is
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
