#!/usr/bin/env bash
# Collect diagnostic files into $LOG_DIR for the logs-* workflow artifact.
#
# This script must never fail the job: it runs with `if: always()` after both
# successful and failed builds, and a missing log file is information, not an
# error. Large files are truncated to their tail, which is where build
# failures are reported.
source "$(dirname "$0")/lib.sh"
set +e

mkdir -p "$LOG_DIR/diagnostics"
DIAG="$LOG_DIR/diagnostics"

{
    echo "collected_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "device=$DEVICE"
    echo "root=$ROOT"
    echo "workspace=$WORKSPACE"
    echo
    echo "== disk =="
    df -h / "$ROOT" 2>/dev/null
    echo
    echo "== memory =="
    free -h 2>/dev/null
    echo
    echo "== target =="
    cat "$TARGET_JSON" 2>/dev/null
    echo
    echo "== log directory =="
    find "$LOG_DIR" -type f -printf '%s\t%p\n' 2>/dev/null | sort -n
} > "$DIAG/environment.txt" 2>&1

# Copy a file into diagnostics/, keeping only the last ~5 MiB. The name is
# flattened so files from different directories cannot overwrite each other.
copy_tail() {
    local src="$1" name
    [[ -f "$src" ]] || return 0
    name=$(printf '%s' "${src#"$ROOT"/}" | tr '/' '_')
    # Flattening can collide (out/a_b.log vs out/a/b.log); disambiguate.
    name="${name%.*}-$(printf '%s' "$src" | sha256sum | cut -c1-8).${name##*.}"
    tail -c 5242880 "$src" > "$DIAG/$name" 2>/dev/null
}

# Well-known Android/Soong/Ninja/Jack log locations. Most of these only exist
# once the build got far enough; copy_tail silently skips the rest.
for candidate in \
    "$ROOT/out/error.log" \
    "$ROOT/out/soong.log" \
    "$ROOT/out/.ninja_log" \
    "$ROOT/out/build.trace" \
    "$HOME/extract.log" \
    "$LOG_DIR/extract-vendor.log"; do
    copy_tail "$candidate"
done

# Any other *.log the build left near the top of out/ (product logs, kernel
# logs), bounded so a pathological tree cannot bloat the artifact.
if [[ -d "$ROOT/out" ]]; then
    find "$ROOT/out" -maxdepth 4 -type f -name '*.log' 2>/dev/null \
        | head -50 \
        | while IFS= read -r logfile; do copy_tail "$logfile"; done
fi

# A short, greppable failure summary: the last error-looking lines of the
# build log, so the artifact can be triaged without opening the full log.
if [[ -f "$LOG_DIR/build.log" ]]; then
    grep -nEi '(^|[^a-z])(error|fatal|failed|failure|undefined reference|no such file|permission denied)([^a-z]|$)' \
        "$LOG_DIR/build.log" 2>/dev/null | tail -100 > "$DIAG/build-errors.txt"
    tail -100 "$LOG_DIR/build.log" > "$DIAG/build-tail.txt" 2>/dev/null
fi

# Last line of defence for the logs artifact: files the root container copied
# into $LOG_DIR (Jack server logs, mode 600) are unreadable for the runner
# user, and upload-artifact fails the entire zip on one EACCES instead of
# skipping that file (run 49013738842 lost both logs artifacts this way).
# Make everything readable; sudo because the files may not be ours.
sudo chown -R "$(id -u):$(id -g)" "$LOG_DIR" 2>/dev/null || true
chmod -R a+rX "$LOG_DIR" 2>/dev/null || true

echo "diagnostics collected in $DIAG:"
find "$DIAG" -type f -printf '  %s\t%f\n' 2>/dev/null | sort -n
exit 0
