#!/usr/bin/env bash
# Verify that every pinned repository/commit still resolves.
#
# This is the guard against invented or vanished sources: the build refuses to
# start if any pin cannot be fetched from GitHub. The pins live in
# targets/<device>.json (shallow_projects), which is also what
# scripts/fetch-projects.sh consumes, so verification and build cannot drift.
source "$(dirname "$0")/lib.sh"

# Schema check first: a typo'd field must fail here, in preflight, instead of
# surfacing hours into a chunk (a missing chunk_minutes once meant timeout 0).
jq -e --arg device "$DEVICE" '
    .device == $device
    and (.name | type == "string" and length > 0)
    and (.lineage_branch | type == "string" and length > 0)
    and (.lunch | type == "string" and contains("-"))
    and (.product_out | type == "string" and length > 0)
    and (.container | type == "string" and length > 0)
    and (.container_tag | type == "string" and length > 0)
    and (.jobs | type == "number" and . >= 1 and . <= 16)
    and (.chunk_minutes | type == "number" and . >= 1 and . <= 300)
    and (.shallow | type == "boolean")
    and (.allow_missing_dependencies | type == "boolean")
    and (.shallow_projects | type == "array" and length > 0)
    and all(.shallow_projects[];
        (.path | type == "string" and length > 0)
        and (.repo | type == "string" and test("^[^/]+(/[^/]+)+$"))
        and (.revision | type == "string" and test("^[0-9a-f]{40}$")))
' "$TARGET_JSON" >/dev/null || die "$DEVICE.json fails schema validation"
[[ -f "$WORKSPACE/$(tgt .container)" ]] || die "container file missing: $(tgt .container)"
log "target schema OK for $DEVICE"

count=$(jq '.shallow_projects | length' "$TARGET_JSON")
[[ "$count" -gt 0 ]] || die "$DEVICE.json has no shallow_projects"

log "verifying $count pinned source(s) for $DEVICE ($(tgt .lineage_branch))"
fail=0
while IFS=$'\t' read -r name rev path url; do
    printf '  %-45s %-50s %s ' "$path" "$name" "$rev"
    if [[ -n "$url" ]]; then
        # Non-GitHub pin (e.g. AOSP GCC 4.8 on googlesource): verify the
        # commit resolves via the googlesource JSON endpoint.
        # googlesource's JSON endpoint rejects GitHub runner requests
        # (runs #12/#13); verify via the git protocol instead, which is
        # also what fetch-projects.sh will use in the chunk.
        tmp=$(mktemp -d)
        if git init -q "$tmp" && git -C "$tmp" remote add origin "$url" \
            && git -C "$tmp" fetch -q --depth 1 origin "$rev" 2>/dev/null; then
            echo "OK (git fetch)"
        else
            echo "MISSING (git fetch failed)"
            fail=1
        fi
        rm -rf "$tmp"
    elif sha=$(gh api "repos/$name/commits/$rev" --jq .sha 2>/dev/null) && [[ "$sha" == "$rev" ]]; then
        echo "OK"
    else
        echo "MISSING"
        fail=1
    fi
done <<< "$(jq -r '.shallow_projects[] | "\(.repo)\t\(.revision)\t\(.path)\t\(.url // "")"' "$TARGET_JSON")"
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
