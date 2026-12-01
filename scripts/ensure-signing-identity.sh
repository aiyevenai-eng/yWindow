#!/bin/bash
# Keep a stable local code-signing identity so Accessibility TCC survives rebuilds.
# Ad-hoc signatures bind to a cdhash and force a re-grant on every sign.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="yWindow Signing"
PASS="ywindow"
KC="${HOME}/Library/Keychains/ywindow-signing.keychain-db"
P12="$ROOT/packaging/ywindow-signing.p12"

ensure_keychain() {
  if [[ ! -f "$KC" ]]; then
    security create-keychain -p "$PASS" "$KC" >/dev/null
  fi
  security set-keychain-settings -lut 21600 "$KC" >/dev/null
  security unlock-keychain -p "$PASS" "$KC"
}

identity_hash() {
  security find-identity -p codesigning "$KC" | awk -v n="$NAME" '
    $0 ~ n { print $2; exit }
  '
}

ensure_keychain
HASH="$(identity_hash)"
if [[ -z "$HASH" ]]; then
  if [[ -f "$P12" ]]; then
    security import "$P12" -k "$KC" -P "$PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  else
    TMP="$(mktemp -d)"
    openssl genrsa -out "$TMP/key.pem" 2048 >/dev/null 2>&1
    cat > "$TMP/req.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = ${NAME}
O = yWindow
[ext]
basicConstraints = CA:FALSE
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
EOF
    openssl req -new -x509 -key "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 \
      -config "$TMP/req.cnf" -extensions ext >/dev/null 2>&1
    openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
      -out "$P12" -passout pass:$PASS -name "$NAME" >/dev/null 2>&1
    security import "$P12" -k "$KC" -P "$PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
    rm -rf "$TMP"
  fi
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KC" >/dev/null
  HASH="$(identity_hash)"
fi
if [[ -z "$HASH" ]]; then
  echo "failed to install code-signing identity '$NAME'" >&2
  exit 1
fi
echo "SIGN_IDENTITY=$HASH"
echo "$HASH"
