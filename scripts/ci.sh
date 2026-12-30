#!/bin/bash
# Waits for the Mac build of the current commit and prints what failed. Usage: scripts/ci.sh
R=hvndal/Pdf100; SHA=$(git rev-parse HEAD)
for _ in $(seq 1 ${1:-300}); do
  J=$(gh api "repos/$R/actions/runs?head_sha=$SHA&per_page=1" --jq '.workflow_runs[0] | "\(.id) \(.status) \(.conclusion)"' 2>/dev/null)
  [[ "$J" == *completed* ]] && break; sleep 15
done
echo "run $J"; ID=${J%% *}
gh api "repos/$R/actions/runs/$ID/jobs" --jq '.jobs[] | "\(.id) \(.name) \(.status) \(.conclusion)"' | while read -r id name st c; do
  echo "=== $name: $st $c"; [[ $st == completed ]] && gh api "repos/$R/actions/jobs/$id/logs" | sed -E 's/^[0-9T:.Z-]+ //' | grep -vE "commcenter|IDELaunch" | grep -E "error:|hung|✘|↳|Test run with|TEST |BUILD|Fatal|crash|passed \(|failed" | grep -v "grep -" | sed 's#/Users/runner/work/Pdf100/Pdf100/##' | sort -u | head -${2:-150}
done
