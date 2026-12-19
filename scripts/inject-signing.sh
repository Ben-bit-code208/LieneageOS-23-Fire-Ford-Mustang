#!/usr/bin/env bash
# Install the private release key from CI secrets so builds are signed with
# the maintainer's own key instead of the public AOSP test keys. Without the secrets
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
openssl pkcs8 -topk8 -nocrypt -in "$KEYDIR/releasekey.pem" -out "$KEYDIR/releasekey.pk8" -outform DER
rm -f "$KEYDIR/releasekey.pem"
# Lineage common config expects a full key set in vendor/lineage-priv/keys
# (build #17 failed missing platform.x509.pem), so copy the release key
# to every key name it looks for.
for name in platform shared media networkstack bluetooth sdk_sandbox testkey; do
    cp "$KEYDIR/releasekey.pk8" "$KEYDIR/$name.pk8"
    cp "$KEYDIR/releasekey.x509.pem" "$KEYDIR/$name.x509.pem"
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
