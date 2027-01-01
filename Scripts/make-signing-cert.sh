#!/bin/sh
# Creates a self-signed code-signing identity "Voice Drop Local Signing" in the login keychain.
# Builds signed with it keep the same identity, so macOS keeps permissions (Screen Recording,
# Microphone, ...) across rebuilds. The key never leaves this Mac. Run once: make signing-cert
set -eu
NAME="Voice Drop Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "Signing identity \"$NAME\" already exists."; exit 0
fi
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
cat > "$DIR/cert.cnf" <<CNF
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
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$DIR/key.pem" -out "$DIR/cert.pem" -days 3650 -config "$DIR/cert.cnf" 2>/dev/null
PASS=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey "$DIR/key.pem" -in "$DIR/cert.pem" -out "$DIR/id.p12" -passout "pass:$PASS" -name "$NAME"
security import "$DIR/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
echo "Created signing identity \"$NAME\"."
