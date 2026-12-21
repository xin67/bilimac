#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="BiliMac"
EXECUTABLE_NAME="BiliMacApp"
BUNDLE_ID="com.bilimac.app"
VERSION="20261216"
BUILD_NUM="20261216"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_WORK_DIR="$ROOT_DIR/Resources/Icons"
XCASSETS_DIR="$ROOT_DIR/Resources/Assets.xcassets/AppIcon.appiconset"

echo "==> [1/5] Generating Light & Dark Bilibili icons (.iconset + Apple ImageIO ICNS)..."
mkdir -p "$ICON_WORK_DIR" "$XCASSETS_DIR"
swift "$ROOT_DIR/Scripts/generate_icons.swift" "$ICON_WORK_DIR"

echo "==> [2/5] Updating Adaptive Assets.xcassets (10-size Light & Dark luminosity)..."

# Populate macOS adaptive Assets.xcassets with full 10-slot Light + Dark luminosity variants
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_16x16.png"      "$XCASSETS_DIR/AppIcon-Light-16.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_16x16@2x.png"   "$XCASSETS_DIR/AppIcon-Light-32.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_32x32@2x.png"   "$XCASSETS_DIR/AppIcon-Light-64.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_128x128.png"    "$XCASSETS_DIR/AppIcon-Light-128.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_128x128@2x.png" "$XCASSETS_DIR/AppIcon-Light-256.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_256x256@2x.png" "$XCASSETS_DIR/AppIcon-Light-512.png"
cp "$ICON_WORK_DIR/AppIcon.iconset/icon_512x512@2x.png" "$XCASSETS_DIR/AppIcon-Light-1024.png"

cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_16x16.png"      "$XCASSETS_DIR/AppIcon-Dark-16.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_16x16@2x.png"   "$XCASSETS_DIR/AppIcon-Dark-32.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_32x32@2x.png"   "$XCASSETS_DIR/AppIcon-Dark-64.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_128x128.png"    "$XCASSETS_DIR/AppIcon-Dark-128.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_128x128@2x.png" "$XCASSETS_DIR/AppIcon-Dark-256.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_256x256@2x.png" "$XCASSETS_DIR/AppIcon-Dark-512.png"
cp "$ICON_WORK_DIR/AppIcon-Dark.iconset/icon_512x512@2x.png" "$XCASSETS_DIR/AppIcon-Dark-1024.png"

cat > "$XCASSETS_DIR/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "AppIcon-Light-16.png",   "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-16.png",   "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "AppIcon-Light-32.png",   "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-32.png",   "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "AppIcon-Light-32.png",   "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-32.png",   "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "AppIcon-Light-64.png",   "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-64.png",   "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "AppIcon-Light-128.png",  "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-128.png",  "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "AppIcon-Light-256.png",  "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-256.png",  "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "AppIcon-Light-256.png",  "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-256.png",  "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "AppIcon-Light-512.png",  "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-512.png",  "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "AppIcon-Light-512.png",  "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-512.png",  "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "AppIcon-Light-1024.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark-1024.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

echo "==> [3/5] Compiling BiliMacApp (Release, macOS 26+, size-optimized)..."
swift build -c release \
  --disable-sandbox \
  --cache-path /tmp/spm-cache \
  --config-path /tmp/spm-cfg \
  --security-path /tmp/spm-sec \
  -Xswiftc -Osize \
  -Xlinker -dead_strip

RELEASE_BIN="$ROOT_DIR/.build/release/$EXECUTABLE_NAME"
if [[ ! -x "$RELEASE_BIN" ]]; then
  echo "ERROR: Release binary not found at $RELEASE_BIN" >&2
  exit 1
fi

echo "==> [4/5] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$RELEASE_BIN" "$MACOS_DIR/$EXECUTABLE_NAME"
strip -x "$MACOS_DIR/$EXECUTABLE_NAME"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"

cp "$ICON_WORK_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
cp "$ICON_WORK_DIR/AppIcon-Dark.icns" "$RESOURCES_DIR/AppIcon-Dark.icns"

# Locate Xcode's actool (either via active developer dir or /Applications/Xcode*.app)
ACTOOL_BIN=""
if xcrun --find actool >/dev/null 2>&1; then
  ACTOOL_BIN="$(xcrun --find actool)"
else
  for candidate in /Applications/Xcode*.app/Contents/Developer/usr/bin/actool; do
    if [[ -x "$candidate" ]]; then
      ACTOOL_BIN="$candidate"
      break
    fi
  done
fi

# Compile Assets.xcassets into Assets.car when Xcode's actool is available;
# otherwise fall back to a precompiled Resources/Precompiled/Assets.car (e.g. from GitHub Actions);
# if neither exists, omit CFBundleIconName so macOS IconServices cleanly uses AppIcon.icns.
PRECOMPILED_CAR="$ROOT_DIR/Resources/Precompiled/Assets.car"
HAS_ASSETS_CAR=0
if [[ -n "$ACTOOL_BIN" ]]; then
  echo "==> Compiling Assets.xcassets with $ACTOOL_BIN..."
  pkill -x ibtoold >/dev/null 2>&1 || true
  if "$ACTOOL_BIN" "$ROOT_DIR/Resources/Assets.xcassets" \
      --compile "$RESOURCES_DIR" \
      --platform macosx \
      --minimum-deployment-target 26.0 \
      --app-icon AppIcon \
      --output-partial-info-plist /tmp/bilimac-asset-info.plist < /dev/null >/dev/null 2>&1; then
    if [[ -f "$RESOURCES_DIR/Assets.car" ]]; then
      HAS_ASSETS_CAR=1
    fi
  fi
elif [[ -f "$PRECOMPILED_CAR" ]]; then
  echo "==> Using precompiled Assets.car from $PRECOMPILED_CAR..."
  cp "$PRECOMPILED_CAR" "$RESOURCES_DIR/Assets.car"
  HAS_ASSETS_CAR=1
else
  echo "==> Notice: Xcode actool not installed and no Resources/Precompiled/Assets.car found; packaged standard AppIcon.icns."
fi

ICON_NAME_PLIST=""
if [[ "$HAS_ASSETS_CAR" -eq 1 ]]; then
  ICON_NAME_PLIST=$'    <key>CFBundleIconName</key>\n    <string>AppIcon</string>'
fi

printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
${ICON_NAME_PLIST}
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.entertainment</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

plutil -lint "$CONTENTS_DIR/Info.plist"

echo "==> [5/5] Ad-hoc signing & verifying $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
touch "$APP_BUNDLE"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "==> Packaging complete: $APP_BUNDLE"
du -sh "$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing $APP_BUNDLE to /Applications/${APP_NAME}.app..."
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
  touch "/Applications/${APP_NAME}.app"
  echo "==> Installed to /Applications/${APP_NAME}.app"
fi
