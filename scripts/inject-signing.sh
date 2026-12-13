#!/usr/bin/env bash
# Install the private release key from CI secrets so builds are signed with
# Ben's own key instead of the public AOSP test keys. Without the secrets
# (PR/fork builds never receive them) the build stays test-key signed and
# is marked unsigned, so it can never be published as an OTA update.
source "$(dirname "$0")/lib.sh"
if [[ -z "${RELEASE_KEY_PEM:-}" || -z "${RELEASE_KEY_X509:-}" ]]; then
    warn "no release key secrets; build will be test-key signed (unsigned)"
    echo "unsigned" > "$ROOT/.signing-mode"
    exit 0
fi
KEYDIR="$ROOT/vendor/lineage-priv/keys"
mkdir -p "$KEYDIR"
printf '%s\n' "$RELEASE_KEY_X509" > "$KEYDIR/releasekey.x509.pem"
printf '%s\n' "$RELEASE_KEY_PEM" > "$KEYDIR/releasekey.pem"
openssl pkcs8 -topk8 -nocrypt -in "$KEYDIR/releasekey.pem" -out "$KEYDIR/releasekey.pk8"
rm -f "$KEYDIR/releasekey.pem"
cat > "$ROOT/vendor/lineage-priv/keys/keys.mk" <<'MK'
PRODUCT_DEFAULT_DEV_CERTIFICATE := vendor/lineage-priv/keys/releasekey
MK
MK="$ROOT/device/amazon/$(tgt .product_out)/lineage_$(tgt .product_out).mk"
if [[ -f "$MK" ]] && ! grep -q 'lineage-priv' "$MK"; then
    printf '\n$(call inherit-product-if-exists, vendor/lineage-priv/keys/keys.mk)\n' >> "$MK"
fi
echo "release" > "$ROOT/.signing-mode"
log "release signing key installed"
