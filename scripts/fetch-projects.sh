#!/usr/bin/env bash
# Fetch the device-specific projects (device tree, kernel, vendor, extract
# utils) as shallow single-commit checkouts.
#
# Why not `repo`: the published forks of these trees carry enormous histories.
# Measured with the GitHub API (repository size, 2026-12):
#
#   cm14-mt8127/kernel_amazon_mt8127-common       669 GB
#   cm14-mt8127/device_amazon_mt8127-common        27 GB
#   cm14-mt8127/vendor_amazon_mt8127-common        16 GB
#   GuestyMC/android_kernel_amazon_mustang        169 GB
#   mt8163/android_vendor_amazon_mt8163            64 GB
#   GuestyMC/android_device_amazon_mustang          7 GB
#
# `repo sync` transfers history, so it has to download hundreds of gigabytes.
# `git fetch --depth 1 <sha>` transfers exactly one snapshot: the same kernel
# project becomes 144 MB of pack plus a 659 MB working tree, in 30 s.
#
# The trade-off is explicit: these directories are plain git repos with no
# remote bookkeeping, and each chunk re-fetches them (cheap) instead of
# incrementally updating (impossible for a 669 GB history).
source "$(dirname "$0")/lib.sh"

count=$(jq '.shallow_projects | length' "$TARGET_JSON")
[[ "$count" -gt 0 ]] || { log "target defines no shallow projects"; exit 0; }

log "fetching $count project(s) shallow (depth 1) into $ROOT"
while read -r spec; do
    path=$(jq -r .path <<< "$spec")
    repo=$(jq -r .repo <<< "$spec")
    rev=$(jq -r .revision <<< "$spec")
    dir="$ROOT/$path"

    printf '\n==> %-38s %s @ %s\n' "$path" "$repo" "${rev:0:12}"
    mkdir -p "$dir"
    # Every command is checked explicitly: this subshell runs in a
    # `|| die` context, which disables `set -e` inside it, so an unchecked
    # `git checkout` failure would otherwise be silently swallowed and the
    # build would continue with a partial or stale tree.
    (
        cd "$dir" || exit 1
        if [[ ! -d .git ]]; then
            git init -q . || exit 1
            git remote add origin "https://github.com/$repo.git" || exit 1
        else
            git remote set-url origin "https://github.com/$repo.git" 2>/dev/null \
                || git remote add origin "https://github.com/$repo.git" || exit 1
        fi
        fetched=0
        for attempt in 1 2 3; do
            if git fetch -q --depth 1 origin "$rev"; then
                fetched=1
                break
            fi
            warn "fetch of $repo attempt $attempt failed"
            sleep 10
        done
        [[ $fetched -eq 1 ]] || exit 1
        git checkout -q -f FETCH_HEAD || exit 1
        echo "$rev" > .git/fire7-revision || exit 1
    ) || die "could not fetch $repo@$rev"
    printf '    %s file(s), %s\n' "$(find "$dir" -type f -not -path '*/.git/*' | wc -l)" "$(du -sh "$dir" | cut -f1)"
done < <(jq -c '.shallow_projects[]' "$TARGET_JSON")

log "post-fetch verification"
for path in "device/amazon/$DEVICE" "build/envsetup.sh"; do
    [[ -e "$ROOT/$path" ]] || die "expected path missing after fetch: $path"
done
for path in $(jq -r '.shallow_projects[].path' "$TARGET_JSON"); do
    [[ -d "$ROOT/$path" ]] || die "shallow project missing: $path"
done
ls -d "$ROOT"/device/amazon/* "$ROOT"/vendor/amazon/* 2>/dev/null || true
disk_report
