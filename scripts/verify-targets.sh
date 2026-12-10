#!/usr/bin/env bash
# Verify that every pinned repository/commit in the local manifest still
# resolves. This is the guard against invented or vanished sources: the build
# refuses to start if any pin cannot be fetched from GitHub.
source "$(dirname "$0")/lib.sh"

MANIFEST="$WORKSPACE/targets/local_manifests/$DEVICE.xml"
[[ -f "$MANIFEST" ]] || die "no local manifest for $DEVICE"

log "verifying pinned sources for $DEVICE ($(tgt .lineage_branch))"
fail=0
while IFS=$'\t' read -r name rev; do
    printf '  %-55s %s ' "$name" "$rev"
    if sha=$(gh api "repos/$name/commits/$rev" --jq .sha 2>/dev/null) && [[ "$sha" == "$rev" ]]; then
        echo "OK"
    else
        echo "MISSING"
        fail=1
    fi
done < <(python3 - "$MANIFEST" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
for p in root.findall("project"):
    print(f"{p.get('name')}\t{p.get('revision')}")
PY
)
[[ $fail -eq 0 ]] || die "one or more pinned sources do not resolve"

log "verifying LineageOS manifest branch $(tgt .lineage_branch)"
gh api "repos/LineageOS/android/contents/default.xml?ref=$(tgt .lineage_branch)" --jq .name >/dev/null \
    || die "LineageOS branch $(tgt .lineage_branch) not found"

log "all pins verified"
