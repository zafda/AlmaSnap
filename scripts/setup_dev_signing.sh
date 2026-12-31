#!/bin/bash
# Create a stable local "AlmaSnap Dev" code-signing identity so rebuilds keep TCC permissions.
# Safe to re-run: exits early when the identity already exists.
set -euo pipefail

IDENTITY_NAME="AlmaSnap Dev"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"${IDENTITY_NAME}\""; then
    echo "Identity already present: ${IDENTITY_NAME}"
    security find-identity -p codesigning | sed -n '1,8p'
    exit 0
fi

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/almasnap-dev-sign.XXXXXX")"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

cat > "$WORKDIR/cert.cnf" <<'EOF'
[ req ]
distinguished_name = req_distinguished_name
x509_extensions = v3_req
prompt = no

[ req_distinguished_name ]
CN = AlmaSnap Dev

[ v3_req ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -new -newkey rsa:2048 -days 3650 -nodes -x509 \
  -config "$WORKDIR/cert.cnf" \
  -keyout "$WORKDIR/almasnap-dev.key" \
  -out "$WORKDIR/almasnap-dev.crt"

# OpenSSL 3 defaults to AES-256 PKCS#12, which macOS `security import` often rejects.
if openssl pkcs12 -help 2>&1 | grep -q -- '-legacy'; then
    openssl pkcs12 -export -legacy \
      -inkey "$WORKDIR/almasnap-dev.key" \
      -in "$WORKDIR/almasnap-dev.crt" \
      -out "$WORKDIR/almasnap-dev.p12" \
      -passout pass:almasnap-dev \
      -name "$IDENTITY_NAME"
else
    openssl pkcs12 -export \
      -inkey "$WORKDIR/almasnap-dev.key" \
      -in "$WORKDIR/almasnap-dev.crt" \
      -out "$WORKDIR/almasnap-dev.p12" \
      -passout pass:almasnap-dev \
      -name "$IDENTITY_NAME"
fi

security import "$WORKDIR/almasnap-dev.p12" \
  -k "$KEYCHAIN" \
  -P almasnap-dev \
  -T /usr/bin/codesign \
  -T /usr/bin/security

echo "Imported ${IDENTITY_NAME}."
echo "If macOS asks to change certificate trust settings, approve with Touch ID or your login password."
security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORKDIR/almasnap-dev.crt" || true

security find-identity -p codesigning
