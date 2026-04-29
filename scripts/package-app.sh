#!/usr/bin/env bash
set -euo pipefail

APP_NAME="MenuIP"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
BUILD_OUTPUT="$ROOT_DIR/.build/release/$APP_NAME"
ICON_SOURCE="${ICON_SOURCE:-$HOME/Downloads/MenuIP.icon}"
ICON_DEST="$RESOURCES_DIR/AppIcon.icns"

BUNDLE_ID="${BUNDLE_ID:-com.moises.menuip}"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

build_icns_from_png() {
  local input_png="$1"
  local iconset_dir="$DIST_DIR/.AppIcon.iconset"

  rm -rf "$iconset_dir"
  mkdir -p "$iconset_dir"

  sips -z 16 16 "$input_png" --out "$iconset_dir/icon_16x16.png" >/dev/null
  sips -z 32 32 "$input_png" --out "$iconset_dir/icon_16x16@2x.png" >/dev/null
  sips -z 32 32 "$input_png" --out "$iconset_dir/icon_32x32.png" >/dev/null
  sips -z 64 64 "$input_png" --out "$iconset_dir/icon_32x32@2x.png" >/dev/null
  sips -z 128 128 "$input_png" --out "$iconset_dir/icon_128x128.png" >/dev/null
  sips -z 256 256 "$input_png" --out "$iconset_dir/icon_128x128@2x.png" >/dev/null
  sips -z 256 256 "$input_png" --out "$iconset_dir/icon_256x256.png" >/dev/null
  sips -z 512 512 "$input_png" --out "$iconset_dir/icon_256x256@2x.png" >/dev/null
  sips -z 512 512 "$input_png" --out "$iconset_dir/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$input_png" --out "$iconset_dir/icon_512x512@2x.png" >/dev/null

  iconutil -c icns "$iconset_dir" -o "$ICON_DEST"
  rm -rf "$iconset_dir"
}

build_icon() {
  if [[ ! -e "$ICON_SOURCE" ]]; then
    echo "Warning: icon source not found at $ICON_SOURCE"
    return
  fi

  local lowercase_source
  lowercase_source="$(printf '%s' "$ICON_SOURCE" | tr '[:upper:]' '[:lower:]')"
  if [[ -f "$ICON_SOURCE" && "$lowercase_source" == *.icns ]]; then
    cp "$ICON_SOURCE" "$ICON_DEST"
    return
  fi

  if [[ -d "$ICON_SOURCE" && "$lowercase_source" == *.iconset ]]; then
    iconutil -c icns "$ICON_SOURCE" -o "$ICON_DEST"
    return
  fi

  if [[ -d "$ICON_SOURCE" && "$lowercase_source" == *.icon ]]; then
    local asset_png
    if [[ -d "$ICON_SOURCE/Assets" ]]; then
      asset_png="$(find "$ICON_SOURCE/Assets" -type f -name '*.png' | head -n 1)"
    fi
    if [[ -n "${asset_png:-}" ]]; then
      build_icns_from_png "$asset_png"
      return
    fi
  fi

  if [[ -f "$ICON_SOURCE" && "$lowercase_source" == *.png ]]; then
    build_icns_from_png "$ICON_SOURCE"
    return
  fi

  echo "Warning: unsupported icon source format at $ICON_SOURCE"
}

echo "Building $APP_NAME in release mode..."
swift build -c release --product "$APP_NAME"

echo "Creating app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BUILD_OUTPUT" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
build_icon

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "Signing app bundle with identity: ${SIGN_IDENTITY}"
codesign --force --deep --sign "${SIGN_IDENTITY}" "$APP_BUNDLE"

ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-macOS.zip"
rm -f "$ZIP_PATH"
echo "Creating zip archive: $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "Done."
echo "App: $APP_BUNDLE"
echo "Zip: $ZIP_PATH"
