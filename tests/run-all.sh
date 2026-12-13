#!/usr/bin/env bash
# Run every check against the lab cluster and write a results table.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export RESULTS="$ROOT/.results.md"
printf '| Area | Check | Result |\n|---|---|---|\n' >"$RESULTS"

rc=0
for t in "$ROOT"/tests/[0-9]*.sh; do
  bash "$t" || rc=1
  echo
done

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  { echo "## Isolation checks"; echo; cat "$RESULTS"; } >>"$GITHUB_STEP_SUMMARY"
fi
exit $rc
