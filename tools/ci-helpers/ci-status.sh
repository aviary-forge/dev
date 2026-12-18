#!/usr/bin/env bash
# Report the Buildkite status contexts GitHub has for a commit.
#
# gh auth (or GH_TOKEN) is assumed; the GitHub owner/repo comes from the
# origin remote.

usage() {
  cat <<'EOF'
usage: ci-status [--quiet] [<rev>]

Print the Buildkite status contexts GitHub reports for <rev> (default HEAD):
the overall state, then each context with its target URL and description.

  -q, --quiet   print only the overall state word (success/pending/failure/error)

Exits non-zero when the overall state is failure or error. `pending` is not a
failure — a commit with nothing reported on it yet reads as pending.
EOF
}

quiet=0
rev=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    -q | --quiet)
      quiet=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      echo "ci-status: unknown flag: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      rev="$1"
      shift
      ;;
  esac
done

sha=$(git rev-parse "${rev:-HEAD}")

# Derive owner/repo from the origin remote. Only github.com counts — a host
# like `mygithub.com` must not slip through — and the accepted spellings are
# the ones git hands out: `git@github.com:o/r`, `ssh://git@github.com/o/r`,
# `https://[user@]github.com/o/r`, `git://github.com/o/r`.
remote=$(git remote get-url origin)
slug=$(printf '%s' "$remote" | sed -nE '
  s#^(https?://|ssh://|git://)([^@/]+@)?github\.com[:/]##p
  s#^git@github\.com:##p
')
slug="${slug%.git}"
if [ -z "$slug" ]; then
  echo "ci-status: origin remote is not a github.com URL: $remote" >&2
  exit 1
fi

payload=$(gh api "repos/$slug/commits/$sha/status")

state=$(printf '%s' "$payload" | jq -r '.state')
total=$(printf '%s' "$payload" | jq -r '.total_count')

if [ "$quiet" -eq 1 ]; then
  printf '%s\n' "$state"
else
  echo "commit:  $sha"
  echo "repo:    $slug"
  echo "state:   $state ($total status context(s))"
  if [ "$total" = "0" ]; then
    echo "  nothing has reported on this commit yet (unpushed, or no CI ran)"
  else
    printf '%s' "$payload" | jq -r '
      .statuses[]
      | "  \(.state)\t\(.context)\n    \(.target_url // "-")\n    \(.description // "")"
    '
  fi
fi

case "$state" in
  success | pending) exit 0 ;;
  failure | error)
    # Quiet mode is polled by ci-watch, which prints the full report itself.
    if [ "$quiet" -eq 0 ]; then
      echo "ci-status: build $state" >&2
    fi
    exit 1
    ;;
  *)
    echo "ci-status: unknown state '$state'" >&2
    exit 1
    ;;
esac
