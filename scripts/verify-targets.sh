#!/usr/bin/env bash
# Verify that every pinned repository/commit still resolves.
#
# This is the guard against invented or vanished sources: the build refuses to
# start if any pin cannot be fetched from GitHub. The pins live in
# targets/<device>.json (shallow_projects), which is also what
# scripts/fetch-projects.sh consumes, so verification and build cannot drift.
source "$(dirname "$0")/lib.sh"

count=$(jq '.shallow_projects | length' "$TARGET_JSON")
[[ "$count" -gt 0 ]] || die "$DEVICE.json has no shallow_projects"

log "verifying $count pinned source(s) for $DEVICE ($(tgt .lineage_branch))"
fail=0
while IFS=$'\t' read -r name rev path; do
    printf '  %-45s %-50s %s ' "$path" "$name" "$rev"
    if sha=$(gh api "repos/$name/commits/$rev" --jq .sha 2>/dev/null) && [[ "$sha" == "$rev" ]]; then
        echo "OK"
    else
        echo "MISSING"
        fail=1
    fi
done < <(jq -r '.shallow_projects[] | "\(.repo)\t\(.revision)\t\(.path)"' "$TARGET_JSON")
[[ $fail -eq 0 ]] || die "one or more pinned sources do not resolve"

log "verifying LineageOS manifest branch $(tgt .lineage_branch)"
gh api "repos/LineageOS/android/contents/default.xml?ref=$(tgt .lineage_branch)" --jq .name >/dev/null \
    || die "LineageOS branch $(tgt .lineage_branch) not found"

if [[ -n "$(tgt '.vendor_from_dump // empty')" ]]; then
    dump_repo=$(tgt .vendor_from_dump.repo)
    dump_rev=$(tgt .vendor_from_dump.revision)
    printf '  %-45s %-50s %s ' "dump" "$dump_repo" "$dump_rev"
    if sha=$(gh api "repos/$dump_repo/commits/$dump_rev" --jq .sha 2>/dev/null) && [[ "$sha" == "$dump_rev" ]]; then
        echo "OK"
    else
        echo "MISSING"
        die "vendor dump $dump_repo@$dump_rev does not resolve"
    fi
fi

log "all pins verified"
