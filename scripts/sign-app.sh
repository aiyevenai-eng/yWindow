#!/bin/bash
# Sign a .app with the stable local identity. Designated requirement is
# bundle id + certificate CN, not a per-build cdhash, so Accessibility
# permission survives replacing the binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-}"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "usage: $0 /path/to/yWindow.app" >&2
  exit 1
fi
HASH="$("$ROOT/scripts/ensure-signing-identity.sh" | tail -1)"
KC="${HOME}/Library/Keychains/ywindow-signing.keychain-db"
security unlock-keychain -p ywindow "$KC" >/dev/null
REQ='=designated => identifier "app.ywindow.desktop" and certificate leaf[subject.CN] = "yWindow Signing"'
codesign --force --deep --keychain "$KC" --sign "$HASH" --identifier app.ywindow.desktop --requirements "$REQ" "$APP"
codesign -d -r- "$APP" 2>&1 | grep -E 'designated =>' || true
