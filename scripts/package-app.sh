#!/bin/bash
# Build dist/yWindow.app from the SwiftPM yWindowApp product. Does not move any windows.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c release --product yWindowApp

APP="$ROOT/dist/yWindow.app"
BIN="$ROOT/.build/release/yWindowApp"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/yWindow"
cp "$ROOT/packaging/Info.plist" "$APP/Contents/Info.plist"
chmod 755 "$APP/Contents/MacOS/yWindow"

if swiftc -framework AppKit -O -o "$ROOT/.build/make-icon" "$ROOT/scripts/make-icon.swift"; then
  PNG="$ROOT/.build/AppIcon-1024.png"
  ICONSET="$ROOT/.build/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  if "$ROOT/.build/make-icon" "$PNG"; then
    sips -z 16 16 "$PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
    sips -z 32 32 "$PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
    sips -z 32 32 "$PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
    sips -z 64 64 "$PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
    sips -z 128 128 "$PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
    sips -z 256 256 "$PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256 "$PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
    sips -z 512 512 "$PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512 "$PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
    sips -z 1024 1024 "$PNG" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" || echo "iconutil failed; app will use a generic icon"
  fi
fi

# Finder cannot see the Swift toolchain rpath. Copy any non-system libraries next to the executable.
vendor_one() {
  local target="$1"
  local dep="$2"
  local base
  base="$(basename "$dep")"
  case "$dep" in
    /usr/lib/*|/System/*) return 0 ;;
    @rpath/*|@executable_path/*) return 0 ;;
  esac
  if [[ ! -f "$dep" ]]; then
    return 0
  fi
  cp -f "$dep" "$APP/Contents/Frameworks/$base"
  chmod 755 "$APP/Contents/Frameworks/$base"
  install_name_tool -change "$dep" "@executable_path/../Frameworks/$base" "$target"
}

vendor_binary() {
  local target="$1"
  local deps
  deps="$(otool -L "$target" | awk 'NR>1 { print $1 }')"
  local dep
  while IFS= read -r dep; do
    [[ -z "$dep" ]] && continue
    vendor_one "$target" "$dep"
  done <<<"$deps"
}

vendor_binary "$APP/Contents/MacOS/yWindow"
shopt -s nullglob
for lib in "$APP/Contents/Frameworks/"*.dylib; do
  vendor_binary "$lib"
done

install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/yWindow" 2>/dev/null || true
"$ROOT/scripts/sign-app.sh" "$APP"
echo "PACKAGED $APP"
