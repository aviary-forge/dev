# Handoff: nixpkgs 26.11 upgrade — Darwin validation

You are picking up the nixpkgs 26.11 (and friends) upgrade on a **Darwin
machine**. The Linux side of the upgrade is done and validated; what's left is
evaluating, building and activating the Darwin targets on real aarch64-darwin
hardware, plus the Darwin-sensitive packages. Do not push.

## Branch state

- Branch: `denbeigh/nixpkgs-26.11`
- Base: `trunk` @ `2e96733` (`tools: add agent-friendly check/fmt hooks and CI helpers`)
- Upgrade commit: `64ef67f` — `nixpkgs: upgrade pins to 26.11`
- The branch also contains commits for `.agent/skills/upgrade-nixpkgs` and
  `AGENTS.md`; **check `git log --oneline trunk..HEAD`** for the current tip.
- Worktree has unrelated untracked files (`HANDOFF-llama-cpp-tests.md`,
  `TODO.md`, `build.log`, `model-name.txt`, `users/denbeigh/chess/`,
  `users/denbeigh/config.yaml`). **Never `git add -A` / `git commit -a`.**
  Stage explicit paths.

## Pins updated in `third_party/nix/sources.json`

| pin | branch | rev |
| --- | --- | --- |
| `nixpkgs` | `nixos-26.11` | `d33083e70a19ddc785e800fe616d5458c4651efb` |
| `home-manager` | `release-26.11` | `51bc9304396d3db61783985de641b2b02ab02ff0` |
| `darwin` (nix-darwin) | `nix-darwin-26.11` | `4748a9b01d0df23ea74e42fe300c51a1900a5c20` |
| `nixvim` | `nixos-26.11` | `ab37930d067069ce5ae18d656a5b4a6d0633e207` |
| `nixpkgs-unstable` | `nixos-unstable` | `23bf3288d87fd6d46b0f2ef6e7050b770839f5d6` |

## Changes already made on Linux

### `third_party/nixpkgs/default.nix`

- Removed the dead `allowUnfreeRedistributable` config knob.
- Removed the stale dotnet-6 `permittedInsecurePackages` list.
- `unstableOverlay` now inherits **only** `llama-cpp` and `pi-coding-agent`;
  dropped the opentofu / radarr / sonarr / prowlarr / jackett entries (26.11
  stable is now at or ahead of the unstable pin for those), dropped the
  `pi-coding-agent` override, dropped the curl-impersonate override and the
  `curlCffiTestSkipOverlay`.
- `preCommitNoChecksOverlay` is now just `doCheck = false` plus stripping
  `DOTNET_ROOT` from `env` (the rest of the workarounds were for older
  nixpkgs). **Verify on Darwin that this actually avoids a source-built
  dotnet-sdk.**
- `llama-cpp-server` / `llama-cpp-client` call `final.llama-cpp.override`
  directly.
- **Deleted `third_party/overrides/llama-cpp.nix`.** Upstream unstable head
  llama-cpp is 1.1.1, which matches the old `b12977` pin we were carrying:
  identical src and npmDeps hashes, `buildNumber = 12977`.

### Home Manager `pi-coding-agent` collision

Home Manager 26.11 ships an upstream `programs.pi-coding-agent` module, which
collided with our custom module of the same name (duplicate option definitions).

Migrated to upstream `programs.pi-coding-agent` with a local post-merge
prune pass, because upstream's `mutableSettings` merge does **not** prune stale
`/nix/store/` package entries or remove superseded `npm:` entries
(`nix-community/home-manager#10021`).

- `users/denbeigh/modules/home-manager/pi.nix` — configures upstream
  `programs.pi-coding-agent` (host wrapper package, `mutableSettings = true`,
  extension `packages` + `skills`) and adds `piPruneStalePackages` ordered after
  upstream's `piCodingAgentMutableSettings` activation step.
- `nix/mkPiPackage/prune-settings.nix` (via
  `dev.nix.mkPiPackage.pruneSettings`) — removes stale `/nix/store/` paths and
  superseded `npm:` entries from settings.json.
- `users/denbeigh/profiles/home-manager.nix` — extension list moved into
  `pi.nix`; no more `dev.denbeigh.pi.myPackages`.
- `systems/machines/esmerelda.nix`, `systems/machines/lucifer.nix` —
  `home-manager.users.denbeigh.programs.pi-coding-agent.enable = true;`.
- Comment updates in `third_party/pi-extensions/default.nix`,
  `third_party/pi-extensions/pi-coding-agent-host/default.nix`,
  `tools/pi-extensions-update/pi_extensions_update/add.py`.

## Validation already done (on Linux)

- All Linux machines evaluate: `aviary`, `esmerelda`, `martha`, `livecd`.
- All Darwin machines evaluate cross-platform with
  `localSystem = "aarch64-darwin"`: `builder`, `lucifer`, `mutant`, `pablo`,
  `runt`.
- `nix eval --impure --json -f tools/ci/drvmap.nix drvmap` succeeds.
- Built successfully: `shell`, `tools.checks.nixfmt-check`,
  `infra.terraform.validated`, `tools.mono-switch`,
  `tools.pi-extensions-update`, `users.denbeigh.shortlink`,
  `users.denbeigh.neovim`, `rust.gcroot-manager`, `rust.ci`, `rust.gridder`,
  `pi-intercom`, `pi-subagents`, `pi-coding-agent-host` (pi 1.10.0),
  `context-mode`, `gpu_unlock.mkModule` against kernel 7.3.9.
- Aviary service packages build: sonarr, radarr, prowlarr, jackett, harmonia,
  transmission_4, jellyfin, nginx, buildkite-agent, tailscale, lego.
- Hook suite (`nix-shell --run check`) with 26.11 tools passes except for known
  pre-existing typos in `nix/dependency-analyzer/default.nix` and
  `rust/gcroot-manager/src/main.rs`.

## What you need to do on Darwin

### 1. Get the branch

```sh
cd ~/dev
git fetch
git checkout denbeigh/nixpkgs-26.11
git log --oneline trunk..HEAD
git status
```

Don't `git add -A` — there are unrelated untracked files.

### 2. Evaluate, build, activate every Darwin system

Darwin machines: `builder`, `lucifer`, `mutant`, `pablo`, `runt`.

```sh
for m in builder lucifer mutant pablo runt; do
  nix-instantiate --eval --strict -E "(import ./. {}).systems.machines.$m.drvPath" \
    || echo "EVAL FAIL: $m"
done
```

Then build the activation scripts and actually activate:

```sh
nix-build --no-out-link -A systems.machines.lucifer.activate
```

Activate a **non-critical** machine first (lucifer or runt) — `builder` and
`pablo` are the ones you don't want to break:

```sh
sudo $(nix-build --no-out-link -A systems.machines.runt.activate)/bin/activate
```

The activate wrapper does `nix-env -p /nix/var/nix/profiles/system --set <sys>`
then `<sys>/sw/bin/darwin-rebuild activate`, and sets `HOME=~root` because
`sudo` on macOS preserves `$HOME`.

Watch for nix-darwin 26.11 specifics:

- `pablo`: `nix.enable = false` (clyde owns nix there), a manual
  `environment.variables.NIX_PATH` pointing at the monorepo shim, and Home
  Manager `nix.settings` using the `extra-*` forms. Verify the `nix.enable =
  false` path still evaluates and activates cleanly under 26.11.
- `lucifer`: `ids.gids.nixbld = 30000`.
- `system.stateVersion` is 5 on pablo/lucifer/mutant/runt and 6 on builder;
  `system.primaryUser` is set per-machine (`denbeigh`, `denbeighstevens`,
  `denbeigh.stevens`).
- yabai/skhd are configured by `users/denbeigh/modules/nix-darwin/graphical.nix`,
  which `profiles/darwin.nix` imports; it's gated by
  `dev.denbeigh.machine.graphical` (default true, `false` on mutant and runt,
  true on pablo). Check the launchd agents come up on pablo.
- Homebrew is not used.

### 3. Build Darwin-sensitive packages

```sh
# neovim on Darwin (nixvim 26.11)
nix-build --no-out-link -A users.denbeigh.neovim

# pi stack — context-mode has native better-sqlite3
nix-build --no-out-link -A third_party.pi-extensions.pi-coding-agent-host
nix-build --no-out-link -A third_party.pi-extensions.pi-subagents
nix-build --no-out-link -A third_party.pi-extensions.context-mode
nix-build --no-out-link -A third_party.pi-extensions.pi-intercom

# Rust crates
nix-build --no-out-link -A rust.gcroot-manager
nix-build --no-out-link -A rust.ci
nix-build --no-out-link -A rust.gridder

# tools
nix-build --no-out-link -A tools.mono-switch
nix-build --no-out-link -A tools.pi-extensions-update

# optional: Darwin metal build of llama-cpp
nix-build --no-out-link -A llama-cpp-client
```

`users.denbeigh.shortlink` uses `pnpm2nix-nzbr`, which evaluates
`readFile (runCommand "toJSON" ...)` — an IFD. `nix-instantiate --eval` fails on
a clean store with `path '...-toJSON.drv' is not valid`. Use
`nix-instantiate` without `--eval`, or `nix eval`:

```sh
nix-build --no-out-link -A users.denbeigh.shortlink
```

`gpu_unlock` is Linux-only — skip it.

### 4. Hook suite on Darwin

```sh
nix-shell --run check
```

Expect the two known pre-existing typos (`nix/dependency-analyzer/default.nix`,
`rust/gcroot-manager/src/main.rs`); anything beyond those is a regression.
Otherwise scope with `nix-shell --run check-changed denbeigh/nixpkgs-26.11` or
run targeted hooks.

Also confirm:

- The pre-commit overlay avoids a source-built dotnet-sdk on Darwin
  (`env.DOTNET_ROOT` stripped, `doCheck = false`).
- `ty`, `ruff`, `statix`, `nixfmt`, `taplo`, `tflint`, `tofu` all resolve and
  run on 26.11 tools on Darwin. (`ty` reports spurious unresolved `pytest`
  imports when hooks run *outside* `nix-shell`; in-shell it passes.)

### 5. HM pi-coding-agent runtime on Darwin

`lucifer` enables it
(`home-manager.users.denbeigh.programs.pi-coding-agent.enable = true`).
After activation:

- Confirm the settings merge + prune pass work:
  `~/.pi/agent/settings.json` gets the `packages` and `skills` keys updated,
  stale `/nix/store/` paths are pruned, ad-hoc `npm:` entries superseded by
  nix packages are dropped, store-path local packages are present.
- Confirm the agent binary is the wrapped host (`pi-coding-agent-host`) on PATH.

## Known gotchas (not 26.11 regressions)

- `systems.home-manager/coder.nix` is a **raw** HM config, not a system target:
  it has no `drvPath` (use `.activationPackage.drvPath`), and it currently fails
  evaluation on `package.terminfo` when `shouldGlWrap` is true (`glWrap` returns
  a shell script with no passthru). Pre-existing; not caused by this upgrade.
- On **Linux**, cross-evaluating Darwin configs requires
  `localSystem = "aarch64-darwin"` because `nix/darwin.nix` (unlike
  `nix/nixos.nix`) does not re-import nixpkgs for the target platform. On a
  real Darwin host this is a non-issue.

## Linux-side risks that were NOT verified

- **Full esmerelda build not run.** `llama-cpp-server` (CUDA) compiles for a
  very long time; `esmerelda` also has `ci.skip = true`. Also: 26.11 ships
  NVIDIA stable **620.73.04** while `gpu_unlock` pins firmware **610.43.03** —
  validate `gpu_unlock` actually works on real hardware before trusting it. The
  kernel 7.3.9 module compiles (`gpuUnlock.mkModule` built), that's all we know.
- **Full aviary system build not run.** Dry-run was 799 derivations / ~2GB.
- **aviary ACME certs will regenerate**: 26.11 changed the
  `security.acme.keyType` default from `ec256` to `ec384` (we don't set it
  explicitly in `modules/reverse-proxy/nixos.nix`). Expect new cert issuance on
  the next deploy.

## Reporting back

When done, report: which machines you evaluated/built/activated, any eval or
build failures with the error, hook-suite result, pi runtime check result, and
whether any Darwin-specific fix was needed. If a fix is needed, commit it on
this branch (explicit paths only) and don't push.
