#!/usr/bin/env bash
# Creates a self-signed code-signing identity in your login keychain, once.
#
# Why: macOS ties the Accessibility permission to the app's code signature. Ad-hoc signed builds
# get a new signature on every build, so you would have to grant the permission again each time.
# A stable identity keeps the grant across rebuilds and updates.
#
# The certificate is only trusted for code signing, only for your user, and never leaves this Mac.
# macOS asks for your password once to store the trust setting.
#
# Usage: scripts/create-signing-identity.sh            -> then build with
#        CF_SIGN_IDENTITY="CenterFrame Local Signing" scripts/build-app.sh
set -euo pipefail

NAME="${CF_SIGN_IDENTITY:-CenterFrame Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "This script needs macOS." >&2
    exit 1
fi

if security find-identity -v -p codesigning | grep -qF "\"$NAME\""; then
    echo "Signing identity \"$NAME\" already exists."
    exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

# macOS ships LibreSSL as /usr/bin/openssl; its PKCS#12 output imports into the keychain as is.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -config "$tmp/openssl.cnf" 2>/dev/null
PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
    -out "$tmp/identity.p12" -passout "pass:$PASS" -name "$NAME"

security import "$tmp/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$tmp/cert.pem"

security find-identity -v -p codesigning | grep -F "\"$NAME\""
echo "Done. Build with: CF_SIGN_IDENTITY=\"$NAME\" scripts/build-app.sh"
