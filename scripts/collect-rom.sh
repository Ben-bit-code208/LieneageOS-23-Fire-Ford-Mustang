#!/usr/bin/env bash
# Collect the flashable outputs after a build and write SHA256SUMS.
# Reports built=true/false through GITHUB_OUTPUT; never fails just because the
# build has not reached the packaging stage yet.
source "$(dirname "$0")/lib.sh"

PRODUCT_OUT=$(tgt .product_out)
OUT="$ROOT/out/target/product/$PRODUCT_OUT"
DEST="$WORKSPACE/release"
mkdir -p "$DEST"
# Start from an empty release dir so stale files from an earlier run cannot
# end up in SHA256SUMS or the published release.
find "$DEST" -maxdepth 1 -type f -delete

shopt -s nullglob
# Exclude OTA packages: they are not the flashable zip and being newer
# must not make them win the newest-zip selection below.
zips=()
for candidate in "$OUT"/lineage-*.zip; do
    case "$candidate" in
        *-ota*.zip) log "ignoring OTA package: $(basename "$candidate")" ;;
        *) zips+=("$candidate") ;;
    esac
done
if [[ ${#zips[@]} -eq 0 ]]; then
    log "no ROM zip in $OUT yet (build still in progress)"
    ls -la "$OUT" 2>/dev/null | sed -n '1,20p' || true
    echo "built=false" >> "${GITHUB_OUTPUT:-/dev/null}"
    exit 0
fi

# A zip left in a restored out/ tree must not turn a failed or interrupted
# build into a publishable ROM. Only a build that reported completion may
# produce built=true; the workflow fails the job if it then finds no zip.
if [[ "${BUILD_OUTCOME:-}" != "complete" ]]; then
    warn "found ${#zips[@]} ROM zip(s) but build outcome is '${BUILD_OUTCOME:-unknown}', not 'complete': not publishing"
    printf '  %s\n' "${zips[@]}"
    echo "built=false" >> "${GITHUB_OUTPUT:-/dev/null}"
    exit 0
fi

# Newest zip wins; glob order is alphabetical and would happily pick an
# older build's zip when several are present.
ZIP=$(ls -t "${zips[@]}" | head -1)
log "found ROM: $ZIP ($(du -h "$ZIP" | cut -f1))"

# `unzip -l | grep -q` would abort under pipefail (grep -q closes the pipe), so
# the listing is written to a file and inspected afterwards.
LIST=$(mktemp)
unzip -l "$ZIP" > "$LIST"
sed -n '1,5p' "$LIST"

# A flashable LineageOS zip always carries an updater script and a system
# payload (system.new.dat[.br], system.img, or payload.bin on A/B devices).
grep -qE 'META-INF/com/google/android/updater-script' "$LIST" \
    || { echo "built=false" >> "${GITHUB_OUTPUT:-/dev/null}"; rm -f "$LIST"; die "zip has no updater-script"; }
grep -qE '(system\.(new\.dat|img)|payload\.bin)' "$LIST" \
    || { echo "built=false" >> "${GITHUB_OUTPUT:-/dev/null}"; rm -f "$LIST"; die "zip has no system payload"; }
rm -f "$LIST"

cp -v "$ZIP" "$DEST/"
for img in boot.img recovery.img vendor.img dtbo.img vbmeta.img; do
    [[ -f "$OUT/$img" ]] && cp -v "$OUT/$img" "$DEST/"
done
# ford18 only: the repartition ZIPs built by run-build.sh (mkzips.sh) must
# ship with the ROM and be covered by SHA256SUMS below, so copy them into
# $DEST before hashing. Fail loudly instead of publishing a ford18 release
# that users cannot repartition with.
if [[ "$DEVICE" == "ford18" ]]; then
    shopt -s nullglob
    treble_zips=( "$OUT"/ford-repartition-treble-*.zip )
    stock_zips=( "$OUT"/ford-repartition-stock-*.zip )
    shopt -u nullglob
    if [[ ${#treble_zips[@]} -ne 1 || ${#stock_zips[@]} -ne 1 ]]; then
        echo "built=false" >> "${GITHUB_OUTPUT:-/dev/null}"
        die "ford18 repartition ZIPs missing/ambiguous in $OUT (treble=${#treble_zips[@]} stock=${#stock_zips[@]}); expected exactly one ford-repartition-treble-YYYYMMDD.zip and one ford-repartition-stock-YYYYMMDD.zip"
    fi
    cp -v "${treble_zips[@]}" "${stock_zips[@]}" "$DEST/"
fi
cp "$WORKSPACE/docs/INSTALL-$DEVICE.md" "$DEST/INSTALL-$DEVICE.md" 2>/dev/null \
    || warn "no docs/INSTALL-$DEVICE.md to attach"

# Exclude SHA256SUMS itself: on a re-run it would otherwise be hashed while
# being written and `sha256sum -c` in the publish job would always fail.
cp "$ROOT/.signing-mode" "$DEST/signing-mode.txt" 2>/dev/null || echo unsigned > "$DEST/signing-mode.txt"
( cd "$DEST" && find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 \
    | sort -z | xargs -0 -r sha256sum > SHA256SUMS )
cat "$DEST/SHA256SUMS"

echo "built=true" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "zip=$(basename "$ZIP")" >> "${GITHUB_OUTPUT:-/dev/null}"
