#!/bin/bash
# OWNER ONLY, once (slice 9, R18). Creates a self-signed code-signing certificate and key named 'Tacquin Dev' in the
# login keychain, so scripts/build-app.sh signs every build with the same identity and macOS keeps Tacquin's
# Accessibility and Input Monitoring grants across rebuilds. Idempotent: if the identity is there, nothing is done.
# Local only: no network, no Apple account, nothing leaves this Mac. No trust setting is added (codesign needs the
# key, not trust), so this certificate vouches for nothing outside Tacquin's own signature.
set -euo pipefail

NAME="Tacquin Dev"
KC="$HOME/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl          # macOS's own LibreSSL: its .p12 is one `security import` reads

say_delete() {
  echo "make-cert: to delete it later (certificate and key):"
  echo "    security delete-identity -c \"$NAME\" \"$KC\""
  echo "  or Keychain Access ▸ login ▸ My Certificates ▸ $NAME ▸ Delete. After that, builds are ad-hoc again."
}

if security find-identity -p codesigning "$KC" 2>/dev/null | grep -q "\"$NAME\""; then
  echo "make-cert: '$NAME' is already in the login keychain: nothing done."
  say_delete
  exit 0
fi
if security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then
  echo "make-cert: a certificate '$NAME' is in the login keychain but its private key is not: nothing done."
  echo "  Delete it (security delete-certificate -c \"$NAME\" \"$KC\") and run this again."
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT          # the key file lives only until the import
chmod 700 "$TMP"
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF

echo "make-cert: creating a 10-year self-signed code-signing certificate '$NAME' (RSA 2048)"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem"
PASS="$("$OPENSSL" rand -hex 16)"   # protects the temporary .p12 only
LEGACY=()
"$OPENSSL" version | grep -q '^OpenSSL 3' && LEGACY=(-legacy)   # in case /usr/bin/openssl is ever OpenSSL 3
"$OPENSSL" pkcs12 -export ${LEGACY[@]+"${LEGACY[@]}"} -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/tacquin.p12" -passout "pass:$PASS"

echo "make-cert: importing into $KC (codesign may use the key without asking)"
security import "$TMP/tacquin.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null

if security find-identity -p codesigning "$KC" | grep -q "\"$NAME\""; then
  echo "make-cert: done: '$NAME' is a code-signing identity in the login keychain."
  echo "  Next: ./go app (or scripts/build-app.sh). If macOS asks whether codesign may use the key, click Always Allow."
  echo "  The first signed build is a new app to macOS: grant Tacquin once; later rebuilds keep the grant."
  say_delete
else
  echo "make-cert: imported, but 'security find-identity -p codesigning' does not list '$NAME'. Check Keychain Access."
  say_delete
  exit 1
fi
