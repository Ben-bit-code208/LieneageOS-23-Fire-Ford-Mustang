#!/usr/bin/env bash
# Update ota/<device>.json in this repository so the LineageOS Updater in
# published builds finds the newest release. Called from the publish job
# after a release was created. Needs GH_TOKEN with contents:write.
set -euo pipefail
DEVICE="${DEVICE:?}"; TAG="${TAG:?}"; ROM="${ROM:?}"
REPO="${GITHUB_REPOSITORY:?}"
SIZE=$(stat -c%s "release/$ROM")
SHA=$(sha256sum "release/$ROM" | cut -d' ' -f1)
VERSION=$(jq -r .lineage_branch "targets/$DEVICE.json" | sed 's/lineage-//;s/cm-//')
JSON=$(jq -n --argjson dt "$(date +%s)" --arg fn "$ROM" --arg id "$SHA" \
  --argjson size "$SIZE" --arg ver "$VERSION" \
  --arg url "https://github.com/$REPO/releases/download/$TAG/$ROM" \
  '{response:[{datetime:$dt,filename:$fn,id:$id,romtype:"UNOFFICIAL",size:$size,url:$url,version:$ver}]}')
B64=$(printf '%s' "$JSON" | base64 -w0)
SHA_FILE=$(gh api "repos/$REPO/contents/ota/$DEVICE.json" --jq .sha 2>/dev/null || true)
gh api -X PUT "repos/$REPO/contents/ota/$DEVICE.json" \
  -f message="ota: $DEVICE $TAG" -f content="$B64" \
  ${SHA_FILE:+-f sha="$SHA_FILE"} >/dev/null
echo "ota/$DEVICE.json updated for $TAG"
