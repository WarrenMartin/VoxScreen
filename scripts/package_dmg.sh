#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="VoxScreen"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "${PROJECT_DIR}/Cargo.toml" | head -n 1)"
VERSION="${VERSION:-1.0.0}"
ARCH="$(uname -m)"
BUNDLE_ID="com.voxscreen.recorder"
DIST_DIR="${PROJECT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
DMG_STAGING="${DIST_DIR}/dmg_staging"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-${ARCH}.dmg"
ICONSET_DIR="${PROJECT_DIR}/assets/AppIcon.iconset"
ICNS_PATH="${PROJECT_DIR}/assets/AppIcon.icns"

SDK_PATH="$(xcrun --show-sdk-path 2>/dev/null || true)"
if [ -z "${SDK_PATH}" ] && [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk" ]; then
  export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
fi

CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${PROJECT_DIR}/target}"
export CARGO_TARGET_DIR

CARGO_BIN="${HOME}/.cargo/bin/cargo"
if [ ! -x "${CARGO_BIN}" ]; then
  CARGO_BIN="$(command -v cargo)"
fi

cd "${PROJECT_DIR}"

echo "==> Building ${APP_NAME} v${VERSION} (${ARCH}) release binary..."
"${CARGO_BIN}" build --release "$@"

BIN_PATH="${CARGO_TARGET_DIR}/release/${APP_NAME}"
if [ ! -x "${BIN_PATH}" ]; then
  echo "Error: release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Generating native macOS AppIcon.icns..."
rm -rf "${ICONSET_DIR}" "${ICNS_PATH}"
ICON_GEN_BIN="${CARGO_TARGET_DIR}/generate_icon"
CLANG_ARGS=(-fobjc-arc -framework AppKit -framework CoreGraphics -framework Foundation)
if [ -n "${SDK_PATH}" ]; then
  CLANG_ARGS+=(-isysroot "${SDK_PATH}")
fi
clang "${CLANG_ARGS[@]}" "${PROJECT_DIR}/assets/generate_icon.m" -o "${ICON_GEN_BIN}"
"${ICON_GEN_BIN}" "${ICNS_PATH}"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}" "${DMG_STAGING}" "${DMG_PATH}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ICNS_PATH}" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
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
    <string>${VERSION}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>VoxScreen needs Screen Recording permission to capture your display or windows and internal meeting/system audio.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>VoxScreen needs Microphone permission to record your external voice alongside your screen and meeting audio.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>VoxScreen uses macOS Speech Recognition on-device to transcribe your recordings into text (.txt) and subtitle (.srt) files.</string>
</dict>
</plist>
EOF

echo "==> Code-signing ${APP_BUNDLE} (ad-hoc with stable bundle identifier)..."
codesign --force --deep --sign - --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> Packaging DMG at ${DMG_PATH}..."
mkdir -p "${DMG_STAGING}"
cp -R "${APP_BUNDLE}" "${DMG_STAGING}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGING}/Applications"

hdiutil create \
  -volname "${APP_NAME} ${VERSION}" \
  -srcfolder "${DMG_STAGING}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_PATH}"

rm -rf "${DMG_STAGING}"

echo "==> Verifying DMG integrity..."
hdiutil verify "${DMG_PATH}"

echo ""
echo "Build & packaging complete!"
echo "  App Bundle : ${APP_BUNDLE}"
echo "  DMG Image  : ${DMG_PATH}"
