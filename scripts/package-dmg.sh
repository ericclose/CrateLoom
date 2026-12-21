#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

RAW_VERSION="${CRATELOOM_VERSION:-}"
VERSION_EXPLICIT=0
if [[ -n "${RAW_VERSION}" ]]; then
  VERSION_EXPLICIT=1
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      if [[ $# -lt 2 ]]; then
        echo "error: --version requires a value (e.g. --version 1.3.0 or --version v1.3.0)" >&2
        exit 1
      fi
      RAW_VERSION="$2"
      VERSION_EXPLICIT=1
      shift 2
      ;;
    --version=*)
      RAW_VERSION="${1#--version=}"
      VERSION_EXPLICIT=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--version <version|vVersion>]"
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

VERSION="${RAW_VERSION#v}"
if [[ "${VERSION_EXPLICIT}" -eq 1 ]]; then
  if [[ -z "${VERSION}" || ! "${VERSION}" =~ ^[0-9][0-9A-Za-z._+-]*$ ]]; then
    echo "error: invalid version string '${RAW_VERSION}'" >&2
    exit 1
  fi
fi

ARCH="arm64"
DIST_DIR="${REPO_ROOT}/dist"
BUILD_DIR="${CRATELOOM_BUILD_DIR:-/tmp/crateloom-release-dd}"
APP_DEST="${DIST_DIR}/CrateLoom.app"
if [[ -n "${VERSION}" ]]; then
  DMG_FILENAME="CrateLoom-${ARCH}-v${VERSION}.dmg"
else
  DMG_FILENAME="CrateLoom.dmg"
fi
DMG_DEST="${DIST_DIR}/${DMG_FILENAME}"
SHA256_DEST="${DIST_DIR}/SHA256SUMS.txt"

SIGN_ID="${DEVELOPER_ID_APPLICATION:--}"
HARDENED_RUNTIME="NO"
TEAM_ID=""
if [[ "${SIGN_ID}" != "-" ]]; then
  HARDENED_RUNTIME="YES"
  TEAM_ID="${APPLE_TEAM_ID:-}"
fi

echo "==> Generating Xcode project via XcodeGen"
(cd "${REPO_ROOT}" && xcodegen generate)

echo "==> Clean Release build (${ARCH}, macOS 14.0+, sign=${SIGN_ID})"
rm -rf "${BUILD_DIR}" "${APP_DEST}" "${DMG_DEST}" "${SHA256_DEST}"
mkdir -p "${DIST_DIR}"

XCODEBUILD_ARGS=(
  -project "${REPO_ROOT}/CrateLoom.xcodeproj"
  -scheme CrateLoom
  -configuration Release
  -destination "platform=macOS,arch=${ARCH}"
  -derivedDataPath "${BUILD_DIR}"
  CODE_SIGN_IDENTITY="${SIGN_ID}"
  DEVELOPMENT_TEAM="${TEAM_ID}"
  ENABLE_HARDENED_RUNTIME="${HARDENED_RUNTIME}"
)
if [[ -n "${VERSION}" ]]; then
  echo "==> Syncing CFBundleShortVersionString to ${VERSION}"
  XCODEBUILD_ARGS+=(MARKETING_VERSION="${VERSION}")
fi

xcodebuild "${XCODEBUILD_ARGS[@]}" clean build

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
  for ql_lib in liblzma.5.dylib libzstd.1.dylib; do
    codesign --force --options runtime --timestamp --sign "${SIGN_ID}" \
      "${APP_DEST}/Contents/PlugIns/CrateLoomQuickLook.appex/Contents/Frameworks/${ql_lib}"
  done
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

if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from \
    --volumeName "CrateLoom" \
    --format UDZO \
    "${DMG_STAGE}" \
    "${DMG_DEST}"
else
  hdiutil create \
    -volname "CrateLoom" \
    -srcfolder "${DMG_STAGE}" \
    -ov \
    -format UDZO \
    "${DMG_DEST}"
fi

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

echo "==> Generating SHA256SUMS.txt -> ${SHA256_DEST}"
(cd "${DIST_DIR}" && shasum -a 256 "${DMG_FILENAME}" > SHA256SUMS.txt)

echo "==> Running automated release verification"
"${SCRIPT_DIR}/verify-release.sh" "${APP_DEST}" "${DMG_DEST}" "${VERSION}"

echo "Release packaging complete:"
echo "  App:       ${APP_DEST}"
echo "  DMG:       ${DMG_DEST}"
echo "  Checksums: ${SHA256_DEST}"
