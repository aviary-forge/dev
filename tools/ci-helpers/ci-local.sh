#!/usr/bin/env bash
# Build the CI targets this branch changed, locally.
#
# Same machinery as CI: `ci-orchestrator pipeline-gen` diffs the drvmap at the
# merge-base with origin/trunk against the drvmap at HEAD, then
# `ci-orchestrator build` realises the changed targets. No Buildkite env
# needed — the GraphQL artifact fallback is skipped and the parent drvmap comes
# from the local cache or a worktree eval.

usage() {
  cat <<'EOF'
usage: ci-local [--dry-run]

Compute the targets changed vs origin/trunk (merge-base) and build them.

  --dry-run   stop after computing the plan; print the changed targets

Writes pipeline/{drvmap,drvmap-changed}.json and the generated step YAML under
pipeline/ (gitignored) so the plan can be inspected after a failure.
The first run on a branch pays for a worktree eval of the merge-base commit;
later runs hit the drvmap cache.
EOF
}

dry_run=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run)
      dry_run=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "ci-local: unexpected argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# The orchestrator scopes each build to a system and names its results file
# after it; CI sets NIX_SYSTEM per build step, locally we default to this host.
if [ -z "${NIX_SYSTEM:-}" ]; then
  NIX_SYSTEM=$(nix eval --impure --raw --expr builtins.currentSystem)
  export NIX_SYSTEM
fi

repo_root=$(git rev-parse --show-toplevel)
cd "$repo_root"

# The binary lives in the store rather than in this script's runtime inputs:
# building the crane workspace is minutes of cargo, and ci-local is the only
# thing that needs it.
orchestrator="$(nix-build --no-out-link "$repo_root" -A pipelines.tasks.ci-orchestrator)/bin/ci-orchestrator"

mkdir -p pipeline
"$orchestrator" pipeline-gen --output pipeline/generated-pipeline.yaml

changed=pipeline/drvmap-changed.json
count=$(jq 'length' "$changed")

if [ "$count" -eq 0 ]; then
  echo "ci-local: no changed targets" >&2
  exit 0
fi

echo "ci-local: $count changed target(s):" >&2
jq -r 'to_entries[] | "  \(.key)\t\((.value.attrPath // []) | join("."))"' "$changed" >&2

if [ "$dry_run" -eq 1 ]; then
  echo "ci-local: --dry-run, not building (plan in $changed)" >&2
  exit 0
fi

"$orchestrator" build --drvmap-file "$changed"
