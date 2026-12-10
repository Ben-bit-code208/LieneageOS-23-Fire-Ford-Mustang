#!/usr/bin/env bash
# Does the current workflow run already hold a checkpoint whose artifact name
# starts with the given prefix?
#
# The query is run-scoped on purpose: download-artifact can only fetch
# artifacts of the run it belongs to, so a leftover artifact from an earlier
# run must not make this step claim that a checkpoint exists.
source "$(dirname "$0")/lib.sh"

PREFIX="${1:?artifact name prefix required}"
REPO="${GITHUB_REPOSITORY:?}"
RUN="${GITHUB_RUN_ID:?}"

count=$(gh api "/repos/$REPO/actions/runs/$RUN/artifacts?per_page=100" \
    --jq "[.artifacts[] | select(.expired == false) | select(.name | startswith(\"$PREFIX\"))] | length")

if [[ "${count:-0}" -gt 0 ]]; then
    log "checkpoint found in run $RUN: $count artifact(s) matching ${PREFIX}*"
    echo "exists=true" >> "${GITHUB_OUTPUT:-/dev/null}"
else
    log "no checkpoint in run $RUN (prefix ${PREFIX})"
    echo "exists=false" >> "${GITHUB_OUTPUT:-/dev/null}"
fi
