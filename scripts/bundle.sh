#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

APP_NAME="iPod Sync"
EXECUTABLE_NAME="IPodSync"
BUNDLE_ID="com.elliot.ipodsync"
APP_VERSION="${APP_VERSION:-1.0.5}"
BUILD_NUMBER="${BUILD_NUMBER:-6}"
SPOTIFY_DEFAULT_CLIENT_ID="${SPOTIFY_CLIENT_ID:-}"
if [[ -z "${SPOTIFY_DEFAULT_CLIENT_ID}" && -f "${PROJECT_ROOT}/.spotify-client-id" ]]; then
    SPOTIFY_DEFAULT_CLIENT_ID="$(tr -d '[:space:]' < "${PROJECT_ROOT}/.spotify-client-id")"
fi

BUILD_DIR="${BUILD_DIR:-${PROJECT_ROOT}/build}"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BUNDLED_BIN_DIR="${RESOURCES_DIR}/bin"

echo "==> [1/5] Generating AppIcon.icns..."
if [[ ! -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
    swift "${SCRIPT_DIR}/make-icon.swift"
fi

echo "==> [2/5] Compiling ${EXECUTABLE_NAME} (Release)..."
if [[ -n "${SPM_SCRATCH_PATH:-}" ]]; then
    swift build -c release --product "${EXECUTABLE_NAME}" --scratch-path "${SPM_SCRATCH_PATH}"
    BIN_PATH="$(swift build -c release --product "${EXECUTABLE_NAME}" --scratch-path "${SPM_SCRATCH_PATH}" --show-bin-path)"
else
    swift build -c release --product "${EXECUTABLE_NAME}"
    BIN_PATH="$(swift build -c release --product "${EXECUTABLE_NAME}" --show-bin-path)"
fi

BUILT_EXECUTABLE="${BIN_PATH}/${EXECUTABLE_NAME}"
if [[ ! -f "${BUILT_EXECUTABLE}" ]]; then
    echo "error: Release executable not found at ${BUILT_EXECUTABLE}" >&2
    exit 1
fi

echo "==> [3/5] Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${BUNDLED_BIN_DIR}"

cp "${BUILT_EXECUTABLE}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod 0755 "${MACOS_DIR}/${EXECUTABLE_NAME}"

if [[ -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_ROOT}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

for helper in yt-dlp ffmpeg; do
    SRC_BIN="${PROJECT_ROOT}/Resources/bin/${helper}"
    if [[ ! -f "${SRC_BIN}" ]]; then
        echo "error: Missing required bundled binary at ${SRC_BIN}" >&2
        exit 1
    fi
    cp "${SRC_BIN}" "${BUNDLED_BIN_DIR}/${helper}"
    chmod 0755 "${BUNDLED_BIN_DIR}/${helper}"
done

echo "==> [4/5] Writing Contents/Info.plist..."
cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>SpotifyDefaultClientID</key>
    <string>${SPOTIFY_DEFAULT_CLIENT_ID}</string>
</dict>
</plist>
EOF

echo -n "APPL????" > "${CONTENTS_DIR}/PkgInfo"

# Auto-detect local Apple Development certificate so macOS TCC remembers Removable Volume permissions across rebuilds
# (Pass CODESIGN_IDENTITY="-" in CI / public release builds to force universal ad-hoc signing)
SIGN_ID="${CODESIGN_IDENTITY:-}"
if [[ -z "${SIGN_ID}" && -z "${CI:-}" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:/ {print $2; exit}')"
fi
SIGN_ID="${SIGN_ID:--}"

echo "==> [5/5] Stripping quarantine xattrs & code signing (${SIGN_ID})..."
xattr -cr "${APP_BUNDLE}" 2>/dev/null || true
codesign --force --sign "${SIGN_ID}" "${BUNDLED_BIN_DIR}/ffmpeg"
codesign --force --sign "${SIGN_ID}" "${BUNDLED_BIN_DIR}/yt-dlp"
codesign --force --sign "${SIGN_ID}" "${APP_BUNDLE}"

echo "==> Built app bundle: ${APP_BUNDLE}"
