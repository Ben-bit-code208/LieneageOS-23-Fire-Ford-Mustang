#!/usr/bin/env bash
# Shared helpers for the Fire 7 build pipeline.
# Every script is executed from the repository checkout ($GITHUB_WORKSPACE).

set -euo pipefail

# Absolute path of the Android source tree. It is constant across chunks and
# identical inside and outside the build container, which is what makes
# restoring out/ from a previous chunk safe (Soong/Ninja embed absolute paths).
export ROOT="${ROOT:-/home/runner/android}"
export STATE_DIR="${STATE_DIR:-/home/runner/state}"
export WORKSPACE="${WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export DEVICE="${DEVICE:?DEVICE must be set}"
# Everything worth debugging lands here; the workflows upload this directory
# as a logs-* artifact even when a step fails.
export LOG_DIR="${LOG_DIR:-$WORKSPACE/logs}"

TARGET_JSON="$WORKSPACE/targets/$DEVICE.json"

log()   { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn()  { printf '\n\033[1;33m!!  %s\033[0m\n' "$*" >&2; }
die()   { printf '\n\033[1;31mxx  %s\033[0m\n' "$*" >&2; exit 1; }
group() { printf '::group::%s\n' "$*"; }
endgroup() { printf '::endgroup::\n'; }

# Fail loudly on a missing/null field instead of returning the literal
# string "null" (which once turned a missing chunk_minutes into timeout 0
# = no timeout). Optional fields must use `// empty` at the call site.
tgt() { jq -r "$1 | if . == null then error(\"missing target field: $1\") else . end" "$TARGET_JSON"; }

disk_report() {
    local path="$ROOT"
    [[ -d "$path" ]] || path="/"
    log "disk: $(df -h "$path" 2>/dev/null | awk 'NR==2{print $2" total, "$3" used, "$4" free"}')"
    df -h / | sed -n '1,3p'
}
