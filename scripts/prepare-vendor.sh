#!/usr/bin/env bash
# Generate vendor/amazon/mustang from the public FireOS 7 device dump.
#
# Why: device/amazon/mustang/proprietary-files.txt lists 420 entries (419
# required; vendor/lib/libksensor.so is marked removed). The published vendor
# repositories (kazunari03/android_vendor_amazon_mustang + mt8163 vendor) cover
# only ~31% of them, so building against them cannot work.
#
# Measured against the pinned dump revision: 416 files are extracted (415 of
# the 419 required, plus libksensor) and exactly 4 entries are missing. Three
# are absent from the dump; the fourth is a malformed line in the device tree
# that names a destination path as if it were a source. extract_utils.sh still
# emits a PRODUCT_COPY_FILES entry for every one of them, and AOSP make treats a
# missing copy source as fatal, so scripts/fix-vendor-makefiles.py prunes those
# entries after extraction (details in docs/BUILD-PLAN.md, section 6).
#
# The dump layout matches what extract_utils.sh expects: vendor/... at the top
# level (candidate "$SRC/${1#/system}") and the system image unpacked under
# system/system/. No staging directory is needed.
source "$(dirname "$0")/lib.sh"

SPEC=$(jq -c '.vendor_from_dump // empty' "$TARGET_JSON")
[[ -n "$SPEC" ]] || { log "target does not need vendor extraction"; exit 0; }

DEST="$ROOT/$(jq -r .dest <<< "$SPEC")"
REPO=$(jq -r .repo <<< "$SPEC")
REV=$(jq -r .revision <<< "$SPEC")

# Removes blob references whose file was not extracted. Runs on both paths
# below so that a checkpoint created before this check existed is repaired too.
finalize() {
    [[ -f "$DEST/Android.mk" ]] || die "vendor extraction produced no $DEST/Android.mk"
    [[ -f "$DEST/${DEVICE}-vendor.mk" ]] || die "vendor extraction produced no ${DEVICE}-vendor.mk"
    python3 "$WORKSPACE/scripts/fix-vendor-makefiles.py" "$ROOT" "$DEST" \
        || die "vendor makefiles still reference files that do not exist"
    log "vendor tree ready: $(find "$DEST" -type f | wc -l) files, $(du -sh "$DEST" | cut -f1)"
}

if [[ -f "$DEST/Android.mk" && -f "$DEST/${DEVICE}-vendor.mk" ]]; then
    log "vendor tree already present at ${DEST#"$ROOT"/} (restored from checkpoint)"
    finalize
    exit 0
fi

[[ -d "$ROOT/tools/extract-utils" ]] \
    || die "tools/extract-utils is missing; it is a shallow_project of $DEVICE.json"

# extract_utils.sh uses ${PATCHELF} to rewrite NEEDED entries; its own copy
# lives in prebuilts/extract-tools, which is not part of the 18.1 manifest.
if ! command -v patchelf >/dev/null; then
    log "installing patchelf (needed by the device's blob_fixup hooks)"
    sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends patchelf
fi
PATCHELF=$(command -v patchelf)
export PATCHELF

DUMP="$HOME/dump"
log "fetching device dump $REPO@$REV"
rm -rf "$DUMP"
mkdir -p "$DUMP"
(
    cd "$DUMP" || exit 1
    git init -q . || exit 1
    git remote add origin "https://github.com/$REPO.git" || exit 1
    fetched=0
    for attempt in 1 2 3; do
        if git fetch -q --depth 1 origin "$REV"; then
            fetched=1
            break
        fi
        warn "dump fetch attempt $attempt failed"
        sleep 10
    done
    [[ $fetched -eq 1 ]] || exit 1
    git checkout -q FETCH_HEAD || exit 1
) || die "could not fetch vendor dump $REPO@$REV"
log "dump size: $(du -sh "$DUMP" | cut -f1)"

log "running the device tree's extract-files.sh against the dump"
cd "$ROOT/device/amazon/$(tgt .product_out)" || exit 1
chmod +x extract-files.sh
[[ -f setup-makefiles.sh ]] && chmod +x setup-makefiles.sh
# 420 entries; the output is long, so keep only the failures plus the tail.
mkdir -p "$LOG_DIR"
set +e
./extract-files.sh "$DUMP" > "$LOG_DIR/extract-vendor.log" 2>&1
rc=$?
set -e
grep -E "^ *!!" "$LOG_DIR/extract-vendor.log" | head -30 || true
tail -5 "$LOG_DIR/extract-vendor.log"
[[ $rc -eq 0 ]] || die "extract-files.sh failed with rc=$rc"

finalize

log "reclaiming dump clone"
rm -rf "$DUMP"
disk_report
