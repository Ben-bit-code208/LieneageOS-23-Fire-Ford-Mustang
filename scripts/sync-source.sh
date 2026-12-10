#!/usr/bin/env bash
# Check out the pinned LineageOS source tree into $ROOT.
# Measured timings (run 48610247960): cm-14.1 4m11s / 30 GB, lineage-18.1 7m57s / 78 GB.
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

mkdir -p .repo/local_manifests
cp "$WORKSPACE/targets/local_manifests/$DEVICE.xml" .repo/local_manifests/fire7.xml

log "repo sync ($BRANCH)"
for attempt in 1 2 3; do
    if repo sync -c -j4 --no-clone-bundle --no-tags --force-sync; then
        break
    fi
    warn "repo sync attempt $attempt failed"
    [[ $attempt -eq 3 ]] && die "repo sync failed after 3 attempts"
    sleep 20
done

log "post-sync verification"
for path in "device/amazon/$DEVICE" build/envsetup.sh; do
    [[ -e "$path" ]] || die "expected path missing after sync: $path"
done
ls -d device/amazon/* vendor/amazon/* 2>/dev/null || true

if [[ "$(tgt .prune_repo)" == "true" ]]; then
    log "removing .repo to reclaim disk"
    rm -rf .repo
    # Project .git directories are symlinks into .repo; drop them and give the
    # top level a minimal repository so `git rev-parse` style probes still work.
    find . -maxdepth 8 -name .git -prune -exec rm -rf {} + 2>/dev/null || true
    git init -q .
    git config user.email "ci@fire7.invalid"
    git config user.name "Fire7 CI"
    git commit -q --allow-empty -m "pruned checkout for $DEVICE"
fi

log "source tree size"
du -sh "$ROOT" 2>/dev/null
disk_report
