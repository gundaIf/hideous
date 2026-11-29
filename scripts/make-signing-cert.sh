#!/bin/bash
# Creates a self-signed code-signing identity, "Hideous Local Signing", in your login
# keychain. build-app.sh signs with it when it exists, so macOS keeps Hideous's
# Accessibility permission across rebuilds. (Ad hoc builds get a new identity every
# time, and macOS asks for the permission again.)
#
# Run it once, yourself: scripts/make-signing-cert.sh
# To remove it later: Keychain Access > login > My Certificates > Hideous Local Signing > Delete.
set -euo pipefail

NAME="Hideous Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"; then
    echo "\"$NAME\" already exists. Nothing to do."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Hideous Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null

PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export -legacy -name "$NAME" \
    -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout "pass:$PASS" 2>/dev/null

# -T lets codesign use the key without asking each time.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign

echo "Created \"$NAME\". Rebuild with scripts/build-app.sh."
