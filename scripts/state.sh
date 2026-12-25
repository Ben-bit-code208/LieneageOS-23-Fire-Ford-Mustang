#!/usr/bin/env bash
# Build-state checkpointing.
#
#   save    : zstd-tar the parts of the tree that are expensive to regenerate
#             (out/ plus the target's state_extra), split into 1900 MiB parts
#   restore : verify the part checksums, then extract them to their absolute
#             paths
#
# tar is used instead of zip because it preserves permissions, symlinks,
# ownership and mtimes - all of which Soong/Ninja depend on. zstd runs with
# --long=27 because the tar stream is many similar small files, and the
# decompressor is told so explicitly with --long=31.
#
# The workflow uploads parts aa..al as 12 separate artifacts, so the part
# count is capped at 12 here: a silently truncated checkpoint would corrupt the next
# chunk, a loud failure only costs one chunk.
source "$(dirname "$0")/lib.sh"

PART_SIZE="1900M"
MAX_PARTS=12
ACTION="${1:?usage: state.sh save|restore}"

state_paths() {
    local extra
    extra=$(jq -r '(.state_extra // []) | join(" ")' "$TARGET_JSON")
    # shellcheck disable=SC2086
    echo "out $extra"
}

case "$ACTION" in
save)
    # A build that failed before creating out/ has nothing to checkpoint; the
    # job still fails through its own error step, but the snapshot step must not
    # add a second, misleading failure.
    if [[ ! -d "$ROOT/out" ]]; then
        warn "no out/ directory: the build did not get far enough to produce state"
        echo "checkpoint=false" >> "${GITHUB_OUTPUT:-/dev/null}"
        exit 0
    fi
    mkdir -p "$STATE_DIR"
    rm -f "$STATE_DIR"/state.tar.zst.part-* "$STATE_DIR"/SHA256SUMS "$STATE_DIR"/checkpoint-info.txt
    read -r -a PATHS <<< "$(state_paths)"
    missing=0
    for p in "${PATHS[@]}"; do
        [[ -e "$ROOT/$p" ]] || { warn "state path does not exist: $p"; missing=1; }
    done
    [[ $missing -eq 0 ]] || die "refusing to snapshot an incomplete tree"
    printf '%s\n' "$STATE_DIR"/* >/dev/null 2>&1 || true
    keep=(-name out -o -name .ccache); for p in "${PATHS[@]}"; do keep+=(-o -name "${p%%/*}"); done; log "freeing synced source tree before snapshot, keeping out/ .ccache state_extra (build 74: checkpoint filled the runner disk)"; df -h "$ROOT" || true; sudo find "$ROOT" -mindepth 1 -maxdepth 1 ! \( "${keep[@]}" \) -exec rm -rf {} + || true; df -h "$ROOT" || true; log "saving state: ${PATHS[*]}"
    du -sh "${PATHS[@]/#/$ROOT/}" 2>/dev/null || true

    sudo tar -C "$ROOT" -I 'zstd -5 -T0 --long=27' -cf - "${PATHS[@]}" \
        | split -b "$PART_SIZE" -a 2 - "$STATE_DIR/state.tar.zst.part-"

    parts=("$STATE_DIR"/state.tar.zst.part-*)
    log "state compressed to ${#parts[@]} part(s), $(du -sh "$STATE_DIR" | cut -f1) total"
    if (( ${#parts[@]} > MAX_PARTS )); then
        die "checkpoint needs ${#parts[@]} parts but the workflow uploads only $MAX_PARTS; lower the state size or add upload steps"
    fi
    ( cd "$STATE_DIR" && sha256sum state.tar.zst.part-* > SHA256SUMS )
    cat "$STATE_DIR/SHA256SUMS"
    {
        echo "device=$DEVICE"
        echo "created_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "parts=${#parts[@]}"
        echo "target_sha256=$(sha256sum "$TARGET_JSON" | cut -d' ' -f1)"
    } > "$STATE_DIR/checkpoint-info.txt"
    disk_report || true
    echo "checkpoint=true" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "parts=${#parts[@]}" >> "${GITHUB_OUTPUT:-/dev/null}"
    ;;
restore)
    [[ -f "$STATE_DIR/SHA256SUMS" ]] || die "no checkpoint in $STATE_DIR (SHA256SUMS missing)"
    if [[ -f "$STATE_DIR/checkpoint-info.txt" ]]; then
        cat "$STATE_DIR/checkpoint-info.txt"
        ckpt_device=$(sed -n 's/^device=//p' "$STATE_DIR/checkpoint-info.txt")
        [[ "$ckpt_device" == "$DEVICE" ]] \
            || die "checkpoint was created for '$ckpt_device', not '$DEVICE'; refusing to restore"
    else
        warn "checkpoint has no checkpoint-info.txt (created by an older workflow)"
    fi
    log "verifying checkpoint checksums"
    ( cd "$STATE_DIR" && sha256sum -c SHA256SUMS )

    # sha256sum -c only proves that the listed parts are intact. A part left
    # over from an earlier, larger checkpoint of this run would not be listed,
    # yet `cat part-??` would happily append it and hand tar a stream that ends
    # in garbage. The manifest is authoritative, so anything outside it goes.
    shopt -s nullglob
    for part in "$STATE_DIR"/state.tar.zst.part-*; do
        if ! grep -qF "$(basename "$part")" "$STATE_DIR/SHA256SUMS"; then
            warn "dropping stale checkpoint part $(basename "$part") (not in SHA256SUMS)"
            rm -f "$part"
        fi
    done
    shopt -u nullglob

    log "restoring checkpoint"
    ( cd "$STATE_DIR" && cat state.tar.zst.part-?? ) \
        | sudo tar -C "$ROOT" -I 'zstd -d --long=31' -xf -

    # The container builds as root, so out/ and every state_extra path come back
    # owned by root. Later steps (fix-vendor-makefiles.py, the next build) run as
    # the runner user and must be able to write into them.
    read -r -a PATHS <<< "$(state_paths)"
    sudo chown -R "$(id -u):$(id -g)" "${PATHS[@]/#/$ROOT/}" 2>/dev/null || true
    log "restored out/: $(du -sh "$ROOT/out" 2>/dev/null | cut -f1)"
    # The parts are no longer needed; freeing them before the build starts keeps
    # the peak disk usage of a mustang chunk inside the 145 GB volume.
    rm -f "$STATE_DIR"/state.tar.zst.part-* "$STATE_DIR"/SHA256SUMS "$STATE_DIR"/checkpoint-info.txt
    disk_report || true
    ;;
*)
    die "unknown action: $ACTION"
    ;;
esac
