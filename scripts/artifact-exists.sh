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
RUN="${CHECKPOINT_RUN_ID:-${GITHUB_RUN_ID:?}}"

# A checkpoint only counts as present when its manifest part (01, uploaded
# last) exists. A lone leftover part from an interrupted upload or an
# expired set must not send the chunk into a restore that is bound to fail.
count=$(gh api --paginate "/repos/$REPO/actions/runs/$RUN/artifacts?per_page=100" \
    --jq "[.artifacts[] | select(.expired == false) | select(.name == \"${PREFIX}01\")] | length" \
    | awk '{s += $1} END {print s + 0}')

if [[ "${count:-0}" -gt 0 ]]; then
    log "checkpoint manifest ${PREFIX}01 found in run $RUN"
    echo "exists=true" >> "${GITHUB_OUTPUT:-/dev/null}"
else
    log "no complete checkpoint in run $RUN (manifest ${PREFIX}01 absent)"
    echo "exists=false" >> "${GITHUB_OUTPUT:-/dev/null}"
fi
