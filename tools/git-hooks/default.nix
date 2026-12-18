{
  pkgs,
  lib,
  dev,
  ...
}:

let
  inherit (pkgs)
    git
    nixfmt
    opentofu
    pre-commit
    ruff
    runCommand
    statix
    taplo
    tflint
    ty
    typos
    uv
    writeShellApplication
    ;
  rustfmt = pkgs.fenix.latest.rustfmt;

  # Generated config with every tool path pinned to the nix store.
  # No PATH assumptions — pre-commit's language: system hooks resolve
  # these absolute entry paths directly.
  pre-commit-config = runCommand "pre-commit-config.yaml" { } ''
        cat > "$out" << 'EOF'
    repos:
      - repo: local
        hooks:
          - id: nixfmt-check
            name: nixfmt
            entry: ${nixfmt}/bin/nixfmt --check
            language: system
            files: \.nix$
            exclude: '^rust/Cargo\.nix$|/_build/'
            types: [file]
          - id: rustfmt-check
            name: rustfmt
            # Config file is store-pinned like the tool paths; edition and all
            # other formatting options come from rust/rustfmt.toml. Don't pass
            # --edition here — CLI flags override config-file values.
            entry: ${rustfmt}/bin/rustfmt --check --config-path ${../../rust/rustfmt.toml}
            language: system
            files: \.rs$
            types: [file]
          - id: statix-check
            name: statix
            entry: ${statix}/bin/statix check --ignore rust/Cargo.nix .
            language: system
            files: \.nix$
            exclude: '^rust/Cargo\.nix$|/_build/'
            pass_filenames: false
          - id: taplo-check
            name: taplo format --check
            entry: ${taplo}/bin/taplo format --check
            language: system
            files: \.toml$
            types: [file]
          - id: typos-check
            name: typos
            # Config is store-pinned like the rustfmt path above; typos' own
            # root-file discovery is version-dependent, so don't rely on it.
            entry: ${typos}/bin/typos --config ${../../_typos.toml}
            # pre-commit passes staged paths explicitly; ripgrep-style tools
            # bypass exclude filters for explicitly-named files without this.
            args: [--force-exclude]
            exclude: '^rust/Cargo\.nix$|/_build/|^third_party/nix/sources\.json$'
            language: system
            types: [file]
          - id: ruff-check
            name: ruff
            entry: ${ruff}/bin/ruff check
            language: system
            files: \.py$
            types: [file]
          - id: ruff-format-check
            name: ruff format --check
            entry: ${ruff}/bin/ruff format --check
            language: system
            files: \.py$
            types: [file]
          - id: ty-check
            name: ty
            # Scoped to staged files: repo-wide ty trips over pre-existing
            # diagnostics in unrelated trees (users/, tools/ci). One
            # invocation per commit (require_serial) for consistent
            # module resolution and a single cache pass.
            entry: ${ty}/bin/ty check
            language: system
            files: \.py$
            require_serial: true
          - id: uv-lock-check
            name: uv lock --check
            entry: ${uv}/bin/uv lock --check
            language: system
            files: pyproject\.toml$|uv\.lock$
            pass_filenames: false
          - id: cargo-nix-check
            name: Cargo.nix up-to-date
            entry: ${dev.rust.regenerate}/bin/generate-cargo-nix --check
            language: system
            files: Cargo\.(toml|lock)$
            pass_filenames: false
          - id: tofu-fmt-check
            name: tofu fmt --check
            entry: ${opentofu}/bin/tofu fmt -check -diff
            language: system
            files: \.tf$
            types: [file]
          - id: tflint-check
            name: tflint
            entry: ${tflint}/bin/tflint --chdir infra/terraform
            language: system
            files: \.tf$
            types: [file]
            pass_filenames: false
    EOF
  '';

  # The script that git invokes as .git/hooks/pre-commit.
  pre-commit-hook = writeShellApplication {
    name = "pre-commit-hook";
    runtimeInputs = [ pre-commit ];
    text = ''
      exec ${lib.getExe pre-commit} run \
        --config ${pre-commit-config} \
        --hook-stage pre-commit \
        --show-diff-on-failure \
        "$@"
    '';
  };

  # Shared base resolution for the branch-scoped wrappers (check-changed, fmt).
  #
  # The trunk tip is fetched rather than trusting origin/trunk: Buildkite
  # checkouts have no fetch refspec (so the ref is missing or stale) and trunk
  # gets force-pushed, and a stale base silently diffs against the wrong commit.
  # Offline or with no remote, fall back to whatever local ref exists, then to
  # HEAD (uncommitted changes only).
  trunkDiff = ''
    resolve_base() {
      local want="''${1:-}" candidate tip
      if [ -n "$want" ]; then
        printf '%s\n' "$want"
        return
      fi
      if tip=$(git fetch --quiet origin trunk 2>/dev/null && git rev-parse --verify --quiet FETCH_HEAD); then
        printf '%s\n' "$tip"
        return
      fi
      for candidate in origin/trunk trunk; do
        if tip=$(git rev-parse --verify --quiet "$candidate"); then
          echo "[git-hooks] could not fetch origin/trunk; diffing against local $candidate" >&2
          printf '%s\n' "$tip"
          return
        fi
      done
      echo "[git-hooks] no trunk ref found; checking uncommitted changes only" >&2
      git rev-parse --verify HEAD
    }

    # Files changed on this branch: committed, staged, unstaged and untracked.
    # `git diff <base>` compares the base commit against the working tree, so
    # index and worktree edits both show up. Deleted paths are dropped — hooks
    # cannot check a path that is not there.
    changed_files() {
      local base merge_base
      base=$(resolve_base "''${1:-}")
      merge_base=$(git merge-base HEAD "$base" 2>/dev/null) || merge_base="$base"
      git diff --name-only --diff-filter=d "$merge_base" --
      git ls-files --others --exclude-standard
    }
  '';

  # Full hook suite over the working tree, including untracked files that git
  # does not ignore: agents create files without staging them, so pre-commit's
  # own `--all-files` view (tracked only) would miss exactly the new files.
  # Hook filters still apply — pre-commit classifies every path given to
  # `--files` through the hook's files/types/exclude rules. Hooks that set
  # `pass_filenames: false` (statix, tflint, uv lock, Cargo.nix) never receive
  # a file list at all and run repo-wide regardless.
  #
  # Runs from the repo root: several hooks use repo-relative paths (statix `.`,
  # tflint --chdir infra/terraform, uv lock) and pre-commit resolves `--files`
  # against cwd.
  check = writeShellApplication {
    name = "check";
    runtimeInputs = [
      git
      pre-commit
    ];
    text = ''
      case "''${1:-}" in
        -h | --help)
          echo "usage: check"
          echo "Run the hook suite over the whole working tree, untracked files included."
          echo "Hooks with pass_filenames: false (statix, tflint, uv lock, Cargo.nix)"
          echo "run repo-wide regardless."
          exit 0
          ;;
        "")
          ;;
        *)
          echo "[check] unexpected argument: $1" >&2
          exit 2
          ;;
      esac

      cd "$(git rev-parse --show-toplevel)"

      mapfile -t files < <(git ls-files --cached --others --exclude-standard)

      if [ "''${#files[@]}" -eq 0 ]; then
        echo "[check] no files to check" >&2
        exit 0
      fi

      exec pre-commit run \
        --config ${pre-commit-config} \
        --hook-stage pre-commit \
        --show-diff-on-failure \
        --files "''${files[@]}"
    '';
  };

  # Branch-only loop: the hook suite over files changed since the merge-base
  # with trunk. Optional argument pins the base ref and skips the fetch.
  #
  # "File-scoped" only for hooks that take filenames: statix, tflint, uv lock
  # and Cargo.nix set `pass_filenames: false`, so they still scan the whole
  # repo and can fail on something this branch never touched.
  check-changed = writeShellApplication {
    name = "check-changed";
    runtimeInputs = [
      git
      pre-commit
    ];
    text = ''
      ${trunkDiff}

      case "''${1:-}" in
        -h | --help)
          echo "usage: check-changed [<base-ref>]"
          echo "Run the hook suite over files changed vs the merge-base with origin/trunk."
          echo "<base-ref> pins the base and skips the fetch."
          echo "Hooks with pass_filenames: false (statix, tflint, uv lock, Cargo.nix)"
          echo "still run repo-wide."
          exit 0
          ;;
        -*)
          echo "[check-changed] unknown option: $1" >&2
          exit 2
          ;;
      esac

      if [ "''${2:-}" != "" ]; then
        echo "[check-changed] unexpected argument: $2 (only one base ref is accepted)" >&2
        exit 2
      fi

      cd "$(git rev-parse --show-toplevel)"

      mapfile -t files < <(changed_files "''${1:-}")

      if [ "''${#files[@]}" -eq 0 ]; then
        echo "[check-changed] no files changed" >&2
        exit 0
      fi

      echo "[check-changed] running hooks on ''${#files[@]} changed file(s)" >&2

      exec pre-commit run \
        --config ${pre-commit-config} \
        --hook-stage pre-commit \
        --show-diff-on-failure \
        --files "''${files[@]}"
    '';
  };

  # Write-mode formatters for changed files: nixfmt/.nix, rustfmt/.rs,
  # ruff format/.py, taplo format/.toml, tofu fmt/.tf — the same file sets the
  # check-mode hooks cover, minus their `--check` flag. The non-formatting
  # hooks (statix, typos, ruff check, ty, uv lock, Cargo.nix, tflint) are not
  # run here — use check-changed for those.
  fmt = writeShellApplication {
    name = "fmt";
    runtimeInputs = [
      git
      nixfmt
      opentofu
      ruff
      rustfmt
      taplo
    ];
    text = ''
      ${trunkDiff}

      case "''${1:-}" in
        -h | --help)
          echo "usage: fmt [<base-ref>]"
          echo "Run nixfmt, rustfmt, ruff format, taplo format and tofu fmt in write"
          echo "mode on files changed vs the merge-base with origin/trunk."
          echo "<base-ref> pins the base and skips the fetch."
          exit 0
          ;;
        -*)
          echo "[fmt] unknown option: $1" >&2
          exit 2
          ;;
      esac

      if [ "''${2:-}" != "" ]; then
        echo "[fmt] unexpected argument: $2 (only one base ref is accepted)" >&2
        exit 2
      fi

      cd "$(git rev-parse --show-toplevel)"

      mapfile -t files < <(changed_files "''${1:-}")

      nix_files=()
      rs_files=()
      py_files=()
      toml_files=()
      tf_files=()

      for f in "''${files[@]}"; do
        case "$f" in
          rust/Cargo.nix | _build/* | */_build/*) ;;
          *.nix) nix_files+=("$f") ;;
        esac
        case "$f" in
          *.rs) rs_files+=("$f") ;;
          *.py) py_files+=("$f") ;;
          *.toml) toml_files+=("$f") ;;
          *.tf) tf_files+=("$f") ;;
        esac
      done

      if [ "''${#nix_files[@]}" -eq 0 ] && [ "''${#rs_files[@]}" -eq 0 ] &&
        [ "''${#py_files[@]}" -eq 0 ] && [ "''${#toml_files[@]}" -eq 0 ] &&
        [ "''${#tf_files[@]}" -eq 0 ]; then
        echo "[fmt] no changed files to format" >&2
        exit 0
      fi

      if [ "''${#nix_files[@]}" -gt 0 ]; then
        nixfmt "''${nix_files[@]}"
      fi
      if [ "''${#rs_files[@]}" -gt 0 ]; then
        # Config path is store-pinned like the hook's, so formatting here
        # cannot drift from the fmt check.
        rustfmt --config-path ${../../rust/rustfmt.toml} "''${rs_files[@]}"
      fi
      if [ "''${#py_files[@]}" -gt 0 ]; then
        ruff format "''${py_files[@]}"
      fi
      if [ "''${#toml_files[@]}" -gt 0 ]; then
        taplo format "''${toml_files[@]}"
      fi
      if [ "''${#tf_files[@]}" -gt 0 ]; then
        tofu fmt "''${tf_files[@]}"
      fi
    '';
  };

  setup-pre-commit = writeShellApplication {
    name = "setup-pre-commit";
    runtimeInputs = [ git ];
    text = ''
      # --git-common-dir so worktrees install to the shared hooks dir;
      # git always executes hooks from the common dir, not per-worktree.
      hook_path="$(git rev-parse --git-common-dir)/hooks/pre-commit"
      target="${lib.getExe pre-commit-hook}"

      # Already pointing at the right thing — nothing to do.
      if [ -L "$hook_path" ] && [ "$(readlink "$hook_path")" = "$target" ]; then
        exit 0
      fi

      mkdir -p "$(dirname "$hook_path")"
      ln -sf "$target" "$hook_path"
      echo "[git-hooks] pre-commit hook installed" >&2
    '';
  };
in
{
  inherit pre-commit-config pre-commit-hook setup-pre-commit;
  inherit check check-changed fmt;
}
