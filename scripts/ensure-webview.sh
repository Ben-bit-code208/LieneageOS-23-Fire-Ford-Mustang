#!/usr/bin/env bash
# Make sure the prebuilt Chromium WebView APK is a real APK, not a Git LFS
# pointer.
#
# external/chromium-webview/prebuilt/<arch>/webview.apk is stored in Git LFS
# (the blob in git is a 133-byte pointer; the APK itself is ~80 MB and lives
# on the LineageOS LFS server named in that project's .lfsconfig). A plain
# `repo sync` without git-lfs checkouts the pointer, and the build then dies
# ~45 minutes in when SignApk tries to open the pointer text as a zip:
#
#   target Prebuilt: webview (.../webview_intermediates/package.apk)
#   java.util.zip.ZipException: error in opening zip file
#   ninja: build stopped: subcommand failed.        (run 49013738842)
#
# Only the target architecture is pulled; the other prebuilt/<arch> projects
# in the manifest are not needed for this device and would only cost time
# and disk. Verification is fail-fast: if the APK is still a pointer (or not
# a zip) after pulling, die here in the sync step instead of halfway through
# the compile.
source "$(dirname "$0")/lib.sh"

ARCH=$(tgt .arch)
DIR="$ROOT/external/chromium-webview/prebuilt/$ARCH"
APK="$DIR/webview.apk"

if [[ ! -f "$APK" ]]; then
    warn "no prebuilt webview at external/chromium-webview/prebuilt/$ARCH/webview.apk; skipping LFS check"
    exit 0
fi

is_lfs_pointer() {
    [[ $(head -n 1 "$1" 2>/dev/null) == "version https://git-lfs.github.com/spec/v1" ]]
}

# A real APK is a zip: it starts with the PK local-file-header signature.
is_zip() {
    [[ $(head -c 2 "$1" 2>/dev/null) == "PK" ]]
}

if is_zip "$APK"; then
    log "webview prebuilt ($ARCH) is a real APK: $(stat -c %s "$APK") bytes"
    exit 0
fi

is_lfs_pointer "$APK" || die "webview prebuilt $APK is neither a zip/APK nor a Git LFS pointer ($(stat -c %s "$APK") bytes); refusing to build against it"

expected_size=$(sed -n 's/^size //p' "$APK" | head -n 1)
log "webview prebuilt ($ARCH) is a Git LFS pointer (expected ${expected_size:-unknown} bytes); pulling the real APK"

if ! command -v git-lfs >/dev/null 2>&1; then
    log "git-lfs not found; installing it"
    sudo apt-get update -qq && sudo apt-get install -y -qq git-lfs \
        || die "could not install git-lfs, which is required for the webview prebuilt"
fi
# Configure the LFS filters for this user; --skip-repo because the pull below
# names the project directory explicitly.
git lfs install --skip-repo >/dev/null 2>&1 || true
git config --global --add safe.directory "$DIR" || true

pulled=0
for attempt in 1 2 3; do
    if git -C "$DIR" lfs pull --include="webview.apk" --exclude=""; then
        pulled=1
        break
    fi
    warn "git lfs pull for webview ($ARCH) attempt $attempt failed"
    [[ $attempt -eq 3 ]] || sleep 20
done
[[ $pulled -eq 1 ]] || die "git lfs pull failed for external/chromium-webview/prebuilt/$ARCH (see $DIR/.lfsconfig for the LFS server)"

is_zip "$APK" || die "webview prebuilt $APK is still not a zip/APK after git lfs pull ($(stat -c %s "$APK") bytes)"
actual_size=$(stat -c %s "$APK")
if [[ -n "$expected_size" && "$actual_size" != "$expected_size" ]]; then
    die "webview prebuilt $APK has $actual_size bytes, LFS pointer promised $expected_size"
fi
log "webview prebuilt ($ARCH) pulled via Git LFS: $actual_size bytes"
