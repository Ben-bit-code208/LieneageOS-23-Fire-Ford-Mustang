#!/usr/bin/env bash
# Check out the upstream LineageOS tree into $ROOT.
#
# Only the upstream manifest is synced here. The device-specific projects
# (device tree, kernel, vendor, tools/extract-utils) are fetched by
# scripts/fetch-projects.sh, because they are pinned to exact commit SHAs and
# `repo` cannot shallow-fetch a SHA: it falls back to downloading full history.
# Measured history sizes of those forks (GitHub API, 2026-12):
#
#   cm14-mt8127/kernel_amazon_mt8127-common     669 GB
#   GuestyMC/android_kernel_amazon_mustang      169 GB
#   mt8163/android_vendor_amazon_mt8163          64 GB
#   cm14-mt8127/device_amazon_mt8127-common      27 GB
#
# Measured timings for this upstream-only sync (run 48610247960):
# cm-14.1 4m11s / 30 GB, lineage-18.1 7m57s / 78 GB.
source "$(dirname "$0")/lib.sh"

BRANCH=$(tgt .lineage_branch)
SHALLOW=$(tgt .shallow)

mkdir -p "$ROOT"
cd "$ROOT" || exit 1

if [[ ! -x "$HOME/bin/repo" ]]; then
    log "installing repo tool"
    mkdir -p "$HOME/bin"
    curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$HOME/bin/repo"
    chmod +x "$HOME/bin/repo"
    echo "$HOME/bin" >> "$GITHUB_PATH"
fi
export PATH="$HOME/bin:$PATH"

git config --global user.email "ci@fire7.invalid"
git config --global user.name "Fire7 CI"
git config --global color.ui false
# repo insists on these when running detached/shallow
git config --global --add safe.directory "$ROOT" || true

log "repo init $BRANCH (shallow=$SHALLOW)"
INIT_ARGS=(-u https://github.com/LineageOS/android.git -b "$BRANCH" --no-clone-bundle)
[[ "$SHALLOW" == "true" ]] && INIT_ARGS+=(--depth=1)
time repo init "${INIT_ARGS[@]}" --no-repo-verify

# Never let a stale local manifest re-introduce the SHA-pinned projects: repo
# would fetch their full history again. A leftover file from the aborted run
# 48617397617 is the reason this is explicit rather than implied.
if [[ -d .repo/local_manifests ]]; then
    log "removing local manifests from previous runs"
    rm -rf .repo/local_manifests
fi

log "repo sync ($BRANCH)"
for attempt in 1 2 3; do
    if repo sync -c -j4 --no-clone-bundle --no-tags --force-sync; then
        break
    fi
    warn "repo sync attempt $attempt failed"
    [[ $attempt -eq 3 ]] && die "repo sync failed after 3 attempts"
    sleep 20
done

[[ -f build/envsetup.sh ]] || die "upstream checkout is incomplete: no build/envsetup.sh"

# The prebuilt WebView APK is a Git LFS object; repo sync alone leaves a
# pointer file that SignApk later rejects as a broken zip (run 49013738842).
# Pull the target architecture's APK now, while the project's .git still
# exists (prune_repo below would remove it), and fail fast if it stays a
# pointer.
bash "$WORKSPACE/scripts/ensure-webview.sh"

if [[ "$(tgt .prune_repo)" == "true" ]]; then
    log "removing .repo to reclaim disk (git history is not needed by the build)"
    rm -rf .repo
    # Project .git directories are symlinks into .repo; drop them and give the
    # top level a minimal repository so `git rev-parse` style probes still work.
    find . -maxdepth 8 -name .git -prune -exec rm -rf {} + 2>/dev/null || true
    git init -q .
    git config user.email "ci@fire7.invalid"
    git config user.name "Fire7 CI"
    git commit -q --allow-empty -m "pruned checkout for $DEVICE"
fi

# Run #29 died with a full runner disk at 82% of the resumed build. The
# darwin/other-arch prebuilts are never used by a linux/arm build; dropping
# them (only when prune_repo, i.e. the big 18.1 tree) buys several GB.
if [[ "$(tgt .prune_repo)" == "true" ]]; then
    log "removing unused darwin/other-arch prebuilts"
    rm -rf prebuilts/clang/host/darwin-x86 prebuilts/gcc/darwin-x86 \
        prebuilts/go/darwin-x86 prebuilts/misc/darwin-x86 \
        prebuilts/python/darwin-x86 prebuilts/gcc/linux-x86/aarch64 \
        external/chromium-webview/prebuilt/arm64 \
        external/chromium-webview/prebuilt/x86 \
        external/chromium-webview/prebuilt/x86_64
fi

# Fail fast instead of dying halfway through the build: out/ plus the compressed
# checkpoint plus the container image need headroom. 35 GB is the measured
# worst case for a 14.1 chunk (out/ ~12 GB, checkpoint ~6 GB, image ~3 GB).
free_gb=$(df -BG --output=avail "$ROOT" | awk 'NR==2{gsub("G","",$1); print $1}')
log "free disk after sync: ${free_gb} GB"
if (( free_gb < 35 )); then
    die "only ${free_gb} GB free after sync; a build needs at least 35 GB (prune_repo=$(tgt .prune_repo))"
fi

log "source tree size"
du -sh "$ROOT" 2>/dev/null || true
disk_report
