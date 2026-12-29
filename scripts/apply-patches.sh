#!/usr/bin/env bash
# Apply the device tree's own patches to the upstream projects it expects them
# in.
#
# The mt8127-common tree ships three `frameworks/av` patches and a patch.sh that
# a human is supposed to run by hand (git am). They are not cosmetic: they add
# the MediaTek colour format and camera support, and one of them is the
# microphone fix. A build without them compiles a tree the device tree was
# written against but never tested with.
#
# Patches are applied to the freshly synced source in every chunk, before mtimes
# are normalised and before out/ is restored, so the patched files carry the
# same fixed epoch as the rest of the source and Ninja keeps the restored
# objects instead of rebuilding the world.
source "$(dirname "$0")/lib.sh"

count=$(jq '.patches // [] | length' "$TARGET_JSON")
[[ "$count" -gt 0 ]] || { log "target needs no source patches"; exit 0; }

# $ROOT itself is not a git repository (`repo` keeps metadata in .repo), so the
# identity is passed per invocation instead of being configured at the top.
gitc() {
    git -C "$ROOT/$repo" -c user.email=ci@fire7.invalid -c user.name="Fire7 CI" "$@"
}

while read -r spec; do
    repo=$(jq -r .repo <<< "$spec")
    dir=$(jq -r .dir <<< "$spec")
    git -C "$ROOT/$repo" rev-parse --git-dir >/dev/null 2>&1 \
        || die "$repo is not a git checkout; cannot apply $dir"
    shopt -s nullglob
    patches=("$ROOT/$dir"/*.patch)
        test ${#patches[@]} -gt 0 || patches=("$WORKSPACE/$dir"/*.patch)
    shopt -u nullglob
    (( ${#patches[@]} > 0 )) || die "no .patch files in $dir"

    # A target may exclude inherited patches whose upstream files are gone
    # in its branch (ford19: 19.1 removed the HAL1 CameraClient and
    # CameraHardwareInterface that 18.1 still had). "exclude" lists exact
    # .patch basenames; targets without it (ford18) keep every patch.
    mapfile -t exclude < <(jq -r '.exclude[]? // empty' <<<"$spec")
    if (( ${#exclude[@]} > 0 )); then
        kept=()
        for patch in "${patches[@]}"; do
            skip=0
            for name in "${exclude[@]}"; do
                [[ "$(basename "$patch")" == "$name" ]] && skip=1
            done
            if (( skip )); then
                log "skipping excluded patch $(basename "$patch") for $repo"
            else
                kept+=("$patch")
            fi
        done
        (( ${#patches[@]} - ${#kept[@]} == ${#exclude[@]} )) \
            || die "exclude list for $repo does not match patches in $dir"
        patches=("${kept[@]}")
        
    fi

    # Pruned trees (prune_repo) have no project .git: git -C would find the
    # pruned top-level repo instead and report everything dirty, and git am
    # cannot work there. Apply the patches directly with patch(1).
    # A target may allow context fuzz for inherited patches whose hunk
    # context drifted in its branch (ford19: 19.1 inserted getMutex()
    # before GrallocLoader::add(), breaking hardware/interfaces 0005).
    # Default 0 keeps exact matching (ford18).
    if [[ ! -e "$ROOT/$repo/.git" ]]; then
        for patch in "${patches[@]}"; do
            patch -d "$ROOT/$repo" -p1 --forward --fuzz="$(jq -r '.fuzz // 0' <<<"$spec")" < "$patch" \
                || die "failed to apply $(basename "$patch") to $repo"
        done
        log "applied ${#patches[@]} patch(es) to $repo (pruned tree, patch -p1)"
        continue
    fi

    # Refuse to patch a dirty tree: the fallback path commits with add -A,
    # which would otherwise sweep unrelated changes into the patch commit.
    [[ -z "$(git -C "$ROOT/$repo" status --porcelain)" ]] \
        || { log "$repo has uncommitted changes; resetting to pinned HEAD before patching"; gitc status --porcelain; gitc diff --stat; gitc reset --hard HEAD; gitc clean -fd; }
    log "applying ${#patches[@]} patch(es) to $repo"
    for patch in "${patches[@]}"; do
        name=$(basename "$patch")
        subject=$(sed -n 's/^Subject: \(.*\)$/\1/p' "$patch" | head -1 | sed 's/^\[PATCH[^]]*\] *//')
        [[ -n "$subject" ]] || subject="Apply $name"
        if git -C "$ROOT/$repo" log --format=%s | grep -qxF "$subject"; then
            log "  $name already applied"
            continue
        fi
        mkdir -p "$LOG_DIR"
        if ! gitc am --unidiff-zero --ignore-whitespace --keep-cr "$patch" > "$LOG_DIR/git-am-$name.log" 2>&1; then
            warn "git am failed for $name; falling back to git apply --3way"
            tail -20 "$LOG_DIR/git-am-$name.log" >&2 || true
            gitc am --abort >/dev/null 2>&1 || true
            git -C "$ROOT/$repo" apply --3way --unidiff-zero --ignore-whitespace "$patch" \
                || die "could not apply $name to $repo"
            git -C "$ROOT/$repo" add -A
            gitc commit -q -m "$subject"
        fi
        log "  $name applied"
    done
    git -C "$ROOT/$repo" log --oneline -n "$(( ${#patches[@]} + 1 ))" | sed 's/^/    /'
done <<< "$(jq -c '.patches[]' "$TARGET_JSON")"

log "all device patches applied"
