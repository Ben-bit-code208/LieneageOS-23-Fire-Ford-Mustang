#!/usr/bin/env bash
# Normalise the mtime of every source file to a fixed instant in the past.
#
# Why: chunk N+1 starts from a fresh `repo sync`, so source files would be
# timestamped "now" while the restored out/ tree carries timestamps from the
# previous chunk. Ninja compares mtime(input) > mtime(output) and would rebuild
# the entire tree. Pinning sources to 2020-09-13 (1600000000) keeps every
# restored object newer than its inputs, so only real changes are rebuilt.
source "$(dirname "$0")/lib.sh"

EPOCH=$(tgt '.source_mtime_epoch // 1600000000')
log "normalising source mtimes to @$EPOCH (skipping out/ and .repo/)"
time find "$ROOT" \( -path "$ROOT/out" -o -path "$ROOT/.repo" \) -prune -o -print0 \
    | xargs -0 -r touch -h -d "@$EPOCH"
log "done"
