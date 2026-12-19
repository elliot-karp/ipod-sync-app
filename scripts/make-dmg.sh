#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

APP_NAME="iPod Sync"
BUILD_DIR="${BUILD_DIR:-${PROJECT_ROOT}/build}"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
DMG_PATH="${BUILD_DIR}/${APP_NAME}.dmg"

"${SCRIPT_DIR}/bundle.sh"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "error: Expected app bundle at ${APP_BUNDLE}" >&2
    exit 1
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ipodsync-dmg.XXXXXX")"
cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

echo "==> Staging ${APP_NAME}.app and /Applications shortcut..."
ditto "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"
xattr -cr "${STAGING_DIR}/${APP_NAME}.app" 2>/dev/null || true

rm -f "${DMG_PATH}"
echo "==> Creating compressed disk image ${DMG_PATH}..."
hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

xattr -cr "${DMG_PATH}" 2>/dev/null || true
echo "==> Ready: ${DMG_PATH}"
