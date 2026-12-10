#!/usr/bin/env bash
# Generate vendor/amazon/mustang from the public FireOS 7 device dump.
#
# Why: device/amazon/mustang/proprietary-files.txt lists 420 blob entries (419
# required; vendor/lib/libksensor.so is marked as removed). The published vendor
# repositories (kazunari03/android_vendor_amazon_mustang 208 files +
# mt8163/android_vendor_amazon_mt8163 317 files) satisfy only 130 of them, so
# building against them cannot work. The dump contains 419/420.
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

if [[ -f "$DEST/Android.mk" && -f "$DEST/${DEVICE}-vendor.mk" ]]; then
    log "vendor tree already present at ${DEST#"$ROOT"/} ($(find "$DEST" -type f | wc -l) files)"
    exit 0
fi

# extract_utils.sh uses ${PATCHELF} to rewrite NEEDED entries; its own copy
# lives in prebuilts/extract-tools, which is not part of the 18.1 manifest.
if ! command -v patchelf >/dev/null; then
    log "installing patchelf (needed by the device's blob_fixup hooks)"
    sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends patchelf
fi
export PATCHELF
PATCHELF=$(command -v patchelf)

DUMP="$HOME/dump"
log "fetching device dump $REPO@$REV"
rm -rf "$DUMP"
mkdir -p "$DUMP"
(
    cd "$DUMP" || exit 1
    git init -q .
    git remote add origin "https://github.com/$REPO.git"
    git fetch -q --depth 1 origin "$REV"
    git checkout -q FETCH_HEAD
)
log "dump size: $(du -sh "$DUMP" | cut -f1)"

log "running the device tree's extract-files.sh against the dump"
cd "$ROOT/device/amazon/$DEVICE" || exit 1
chmod +x extract-files.sh setup-makefiles.sh
# 420 blobs; the output is long, so keep only the tail plus every failure line.
set +e
./extract-files.sh "$DUMP" > "$HOME/extract.log" 2>&1
rc=$?
set -e
grep -E "!!|error|not found" "$HOME/extract.log" | head -30 || true
tail -15 "$HOME/extract.log"
[[ $rc -eq 0 ]] || die "extract-files.sh failed with rc=$rc"

[[ -f "$DEST/Android.mk" ]] || die "vendor extraction produced no $DEST/Android.mk"
[[ -f "$DEST/${DEVICE}-vendor.mk" ]] || die "vendor extraction produced no ${DEVICE}-vendor.mk"
log "vendor tree generated: $(find "$DEST" -type f | wc -l) files, $(du -sh "$DEST" | cut -f1)"

log "reclaiming dump clone"
rm -rf "$DUMP"
disk_report
