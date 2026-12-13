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
# Setting PRODUCT_DEFAULT_DEV_CERTIFICATE to .../keys/releasekey also moves
# the directory Soong/Make resolve named certificates (certificate:
# "platform", "media", ...) from: they are looked up next to the default
# certificate, not in build/target/product/security. Run #17 failed in
# chunk 1 with "vendor/lineage-priv/keys/platform.x509.pem ... missing and
# no known rule to make it" (DocumentsUI) because only releasekey existed.
# We only have Ben's single release key pair in the secrets, so install it
# under every certificate name the 14.1/18.1 trees reference. That keeps
# signatures stable across builds/OTA updates; the trade-off is that the
# platform/shared/media separation is lost (all ROM apps share one signer).
# Proper fix long-term: generate a full key set and store each pair.
for name in platform shared media networkstack bluetooth nfc testkey cyngn-priv-app; do
    cp "$KEYDIR/releasekey.x509.pem" "$KEYDIR/$name.x509.pem"
    cp "$KEYDIR/releasekey.pk8" "$KEYDIR/$name.pk8"
done
cat > "$ROOT/vendor/lineage-priv/keys/keys.mk" <<'MK'
PRODUCT_DEFAULT_DEV_CERTIFICATE := vendor/lineage-priv/keys/releasekey
MK
# Do not append an inherit-product-if-exists for keys.mk to the device
# lineage mk: the vendor/lineage common config already inherits
# vendor/lineage-priv/keys/keys.mk. Inheriting it twice duplicated
# PRODUCT_DEFAULT_DEV_CERTIFICATE and broke build #16.
echo "release" > "$ROOT/.signing-mode"
log "release signing key installed"
