#!/bin/bash
# Waits for the Mac build of the current commit and prints what failed. Asks again when GitHub had no Mac free.
# Usage: scripts/ci.sh [most lines to print]
R=hvndal/Pdf100; SHA=$(git rev-parse HEAD)
for try in 1 2 3 4 5 6; do
  for _ in $(seq 1 400); do
    J=$(gh api "repos/$R/actions/runs?head_sha=$SHA&per_page=1" --jq '.workflow_runs[0] | "\(.id) \(.status) \(.conclusion)"' 2>/dev/null)
    [[ "$J" == *completed* ]] && break; sleep 15
  done
  ID=${J%% *}
  RUNNER=$(gh api "repos/$R/actions/runs/$ID/jobs" --jq '.jobs[0].runner_name')
  [[ -n "$RUNNER" ]] && break
  sleep 90; gh api -X POST "repos/$R/actions/runs/$ID/rerun-failed-jobs" > /dev/null; sleep 30
done
echo "run $J"
gh api "repos/$R/actions/runs/$ID/jobs" --jq '.jobs[] | .steps[] | select(.conclusion != "skipped") | "\(.conclusion)  \(.name)"' | grep -v "^success  \(Post\|Run\|Set\|Complete\)"
JOB=$(gh api "repos/$R/actions/runs/$ID/jobs" --jq '.jobs[0].id')
gh api "repos/$R/actions/jobs/$JOB/logs" | sed -E 's/^[0-9T:.Z-]+ //' | grep -v "36;1m" \
  | grep -E "error:|hung|✘|↳|Test run with|Test Case.*failed|TEST |Fatal|Executed" | sed 's#/Users/runner/work/Pdf100/Pdf100/##' | awk '!seen[$0]++' | cut -c1-420 | head -"${1:-250}"
