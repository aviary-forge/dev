#!/usr/bin/env bash
# Poll the Buildkite status for a commit until it reaches a terminal state.
#
# Shells out to ci-status (which owns the gh/jq/remote-slug logic) and only
# cares about the overall state word, so the two can never disagree about what
# "failed" means.

usage() {
  cat <<'EOF'
usage: ci-watch [--interval <seconds>] [--timeout <seconds>] [--max-failures <n>] [<rev>]

Poll the Buildkite status contexts for <rev> (default HEAD) until the overall
state is success, failure or error.

  --interval <seconds>    poll interval (default 30)
  --timeout <seconds>     give up after this long (default 1800); 0 disables
  --max-failures <n>      give up after this many consecutive unreadable polls
                          (default 3); 0 disables

Exits 0 on success, 1 on failure/error, timeout, or too many unreadable polls.
A failed gh call / network blip is retried rather than ending the watch — only
a reported failure/error state is terminal on the spot. Prints the statuses
once per poll so a long build still leaves a trace in the log.
EOF
}

interval=30
timeout_secs=1800
max_failures=3
rev=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --interval)
      interval="${2:?--interval needs a value}"
      shift 2
      ;;
    --timeout)
      timeout_secs="${2:?--timeout needs a value}"
      shift 2
      ;;
    --max-failures)
      max_failures="${2:?--max-failures needs a value}"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      echo "ci-watch: unknown flag: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      rev="$1"
      shift
      ;;
  esac
done

deadline=$((SECONDS + timeout_secs))
failures=0

while :; do
  # ci-status exits non-zero on failure/error; the state word it printed is
  # what we branch on, so swallow the exit status here.
  state=$(ci-status --quiet "${rev:-HEAD}") || true

  case "$state" in
    success)
      ci-status "${rev:-HEAD}"
      echo "ci-watch: success" >&2
      exit 0
      ;;
    failure | error)
      ci-status "${rev:-HEAD}" || true
      echo "ci-watch: $state" >&2
      exit 1
      ;;
    pending)
      failures=0
      echo "[$SECONDS] pending — polling again in ${interval}s" >&2
      ;;
    *)
      # Empty state means gh or the network hiccupped; an unknown word is just
      # as unreadable. Neither says anything about the build, so retry instead
      # of tearing down a watch that has hours left on it.
      failures=$((failures + 1))
      echo "ci-watch: unreadable status (got '${state:-nothing}') [${failures}/${max_failures}]" >&2
      if [ "$max_failures" -gt 0 ] && [ "$failures" -ge "$max_failures" ]; then
        echo "ci-watch: giving up after $failures consecutive unreadable polls" >&2
        exit 1
      fi
      ;;
  esac

  if [ "$timeout_secs" -gt 0 ] && [ "$SECONDS" -ge "$deadline" ]; then
    echo "ci-watch: timed out after ${timeout_secs}s" >&2
    exit 1
  fi

  sleep "$interval"
done
