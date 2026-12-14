#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

DIST_DIR="${REPO_ROOT}/dist"
BUILD_DIR="${CRATELOOM_BUILD_DIR:-/tmp/crateloom-release-dd}"
APP_DEST="${DIST_DIR}/CrateLoom.app"
DMG_DEST="${DIST_DIR}/CrateLoom.dmg"

SIGN_ID="${DEVELOPER_ID_APPLICATION:--}"
HARDENED_RUNTIME="NO"
TEAM_ID=""
if [[ "${SIGN_ID}" != "-" ]]; then
  HARDENED_RUNTIME="YES"
  TEAM_ID="${APPLE_TEAM_ID:-}"
fi

echo "==> Generating Xcode project via XcodeGen"
(cd "${REPO_ROOT}" && xcodegen generate)

echo "==> Clean Release build (arm64, macOS 14.0+, sign=${SIGN_ID})"
rm -rf "${BUILD_DIR}" "${APP_DEST}" "${DMG_DEST}"
mkdir -p "${DIST_DIR}"

xcodebuild \
  -project "${REPO_ROOT}/CrateLoom.xcodeproj" \
  -scheme CrateLoom \
  -configuration Release \
  -arch arm64 \
  -derivedDataPath "${BUILD_DIR}" \
  CODE_SIGN_IDENTITY="${SIGN_ID}" \
  DEVELOPMENT_TEAM="${TEAM_ID}" \
  ENABLE_HARDENED_RUNTIME="${HARDENED_RUNTIME}" \
  clean build

BUILT_APP="${BUILD_DIR}/Build/Products/Release/CrateLoom.app"
if [[ ! -d "${BUILT_APP}" ]]; then
  echo "error: expected built app at ${BUILT_APP}" >&2
  exit 1
fi

cp -R "${BUILT_APP}" "${APP_DEST}"

if [[ "${SIGN_ID}" != "-" ]]; then
  echo "==> Re-signing bundle components with Developer ID (${SIGN_ID})"
  codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${APP_DEST}/Contents/Helpers/7zz"
  for zstd_lib in libzstd.1.dylib liblzma.5.dylib liblz4.1.dylib; do
    codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${APP_DEST}/Contents/Helpers/${zstd_lib}"
  done
  codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${APP_DEST}/Contents/Helpers/zstd"
  codesign --force --options runtime --timestamp --sign "${SIGN_ID}" \
    --entitlements "${REPO_ROOT}/FinderExtension/Resources/FinderExtension.entitlements" \
    "${APP_DEST}/Contents/PlugIns/CrateLoomFinderExtension.appex"
  codesign --force --options runtime --timestamp --sign "${SIGN_ID}" \
    --entitlements "${REPO_ROOT}/QuickLookExtension/Resources/QuickLookExtension.entitlements" \
    "${APP_DEST}/Contents/PlugIns/CrateLoomQuickLook.appex"
  codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${APP_DEST}"
fi

echo "==> Packaging drag-to-Applications DMG -> ${DMG_DEST}"
DMG_STAGE="$(mktemp -d /tmp/crateloom-dmg-stage.XXXXXX)"
trap 'rm -rf "${DMG_STAGE}"' EXIT

cp -R "${APP_DEST}" "${DMG_STAGE}/CrateLoom.app"
ln -s /Applications "${DMG_STAGE}/Applications"

hdiutil create \
  -volname "CrateLoom" \
  -srcfolder "${DMG_STAGE}" \
  -ov \
  -format UDZO \
  "${DMG_DEST}"

if [[ "${SIGN_ID}" != "-" ]]; then
  echo "==> Signing DMG with Developer ID"
  codesign --force --timestamp --sign "${SIGN_ID}" "${DMG_DEST}"

  NOTARY_AUTH_ARGS=()
  if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
    NOTARY_AUTH_ARGS=(--keychain-profile "${NOTARYTOOL_PROFILE}")
  elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
    NOTARY_AUTH_ARGS=(--apple-id "${APPLE_ID}" --team-id "${APPLE_TEAM_ID}" --password "${APPLE_APP_PASSWORD}")
  fi

  if [[ ${#NOTARY_AUTH_ARGS[@]} -gt 0 ]]; then
    echo "==> Submitting DMG for notarization"
    xcrun notarytool submit "${DMG_DEST}" "${NOTARY_AUTH_ARGS[@]}" --wait
    xcrun stapler staple "${DMG_DEST}"
  else
    echo "==> Skipping notarization (set NOTARYTOOL_PROFILE or APPLE_ID/APPLE_TEAM_ID/APPLE_APP_PASSWORD to enable)"
  fi
else
  echo "==> Skipping notarization (ad-hoc signing; set DEVELOPER_ID_APPLICATION to enable Developer ID + notarization)"
fi

echo "==> Running automated release verification"
"${SCRIPT_DIR}/verify-release.sh" "${APP_DEST}" "${DMG_DEST}"

echo "Release packaging complete:"
echo "  App: ${APP_DEST}"
echo "  DMG: ${DMG_DEST}"
