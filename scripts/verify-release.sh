#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=scripts/7zz-pin.env
source "${SCRIPT_DIR}/7zz-pin.env"

APP_PATH="${1:-${REPO_ROOT}/dist/CrateLoom.app}"
DMG_PATH="${2:-${REPO_ROOT}/dist/CrateLoom.dmg}"
EXPECTED_VERSION="${3:-${CRATELOOM_EXPECTED_VERSION:-}}"
EXPECTED_VERSION="${EXPECTED_VERSION#v}"

check_binary_linkage() {
  local binary="$1"
  local leaks
  leaks="$(otool -L "${binary}" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/usr/lib/|/System/Library/|@rpath/|@executable_path/|@loader_path/)' || true)"
  if [[ -n "${leaks}" ]]; then
    echo "FAIL: non-system dynamic library dependency detected in ${binary}:" >&2
    echo "${leaks}" >&2
    exit 1
  fi
}

assert_plist_value() {
  local plist="$1"
  local key="$2"
  local expected="$3"
  local label="$4"
  local actual
  actual="$(/usr/libexec/PlistBuddy -c "Print ${key}" "${plist}")"
  if [[ "${actual}" != "${expected}" ]]; then
    echo "FAIL: ${label} (expected '${expected}', got '${actual}')" >&2
    exit 1
  fi
}

verify_app_bundle() {
  local app="$1"
  echo "Verifying app bundle: ${app}"

  [[ -d "${app}" ]] || { echo "FAIL: app bundle missing at ${app}" >&2; exit 1; }

  local helper="${app}/Contents/Helpers/7zz"
  [[ -x "${helper}" ]] || { echo "FAIL: embedded 7zz missing or not executable at ${helper}" >&2; exit 1; }

  local helper_arch
  helper_arch="$(file "${helper}")"
  [[ "${helper_arch}" == *"arm64"* ]] || { echo "FAIL: embedded 7zz is not arm64: ${helper_arch}" >&2; exit 1; }

  codesign --verify --strict "${helper}"

  local helper_info
  helper_info="$("${helper}" i)" || { echo "FAIL: embedded 7zz failed to execute" >&2; exit 1; }
  [[ "${helper_info}" == *"${PINNED_7ZZ_VERSION}"* ]] || {
    echo "FAIL: embedded 7zz version mismatch (expected ${PINNED_7ZZ_VERSION})" >&2
    exit 1
  }

  check_binary_linkage "${helper}"

  local zstd_helper="${app}/Contents/Helpers/zstd"
  [[ -x "${zstd_helper}" ]] || { echo "FAIL: embedded zstd missing or not executable at ${zstd_helper}" >&2; exit 1; }
  local zstd_arch
  zstd_arch="$(file "${zstd_helper}")"
  [[ "${zstd_arch}" == *"arm64"* ]] || { echo "FAIL: embedded zstd is not arm64: ${zstd_arch}" >&2; exit 1; }
  "${zstd_helper}" --version >/dev/null || { echo "FAIL: embedded zstd failed to execute" >&2; exit 1; }
  check_binary_linkage "${zstd_helper}"
  for zstd_lib in libzstd.1.dylib liblzma.5.dylib liblz4.1.dylib; do
    local lib_path="${app}/Contents/Helpers/${zstd_lib}"
    [[ -f "${lib_path}" ]] || { echo "FAIL: embedded ${zstd_lib} missing at ${lib_path}" >&2; exit 1; }
    check_binary_linkage "${lib_path}"
  done

  check_binary_linkage "${app}/Contents/MacOS/CrateLoom"

  local appex="${app}/Contents/PlugIns/CrateLoomFinderExtension.appex"
  [[ -d "${appex}" ]] || { echo "FAIL: Finder Sync Extension missing at ${appex}" >&2; exit 1; }
  check_binary_linkage "${appex}/Contents/MacOS/CrateLoomFinderExtension"

  assert_plist_value "${appex}/Contents/Info.plist" ":CFBundleIdentifier" "com.crateloom.app.FinderExtension" "Finder Sync Extension CFBundleIdentifier"
  assert_plist_value "${appex}/Contents/Info.plist" ":NSExtension:NSExtensionPointIdentifier" "com.apple.FinderSync" "Finder Sync Extension point"

  local ext_entitlements
  ext_entitlements="$(codesign -d --entitlements :- "${appex}" 2>/dev/null || true)"
  [[ "${ext_entitlements}" == *"com.apple.security.app-sandbox"* ]] || { echo "FAIL: Finder Sync Extension missing App Sandbox entitlement" >&2; exit 1; }

  local ql_appex="${app}/Contents/PlugIns/CrateLoomQuickLook.appex"
  [[ -d "${ql_appex}" ]] || { echo "FAIL: Quick Look Extension missing at ${ql_appex}" >&2; exit 1; }
  check_binary_linkage "${ql_appex}/Contents/MacOS/CrateLoomQuickLook"
  for ql_lib in liblzma.5.dylib libzstd.1.dylib; do
    local ql_lib_path="${ql_appex}/Contents/Frameworks/${ql_lib}"
    [[ -f "${ql_lib_path}" ]] || { echo "FAIL: Quick Look embedded ${ql_lib} missing at ${ql_lib_path}" >&2; exit 1; }
    local ql_lib_arch
    ql_lib_arch="$(file "${ql_lib_path}")"
    [[ "${ql_lib_arch}" == *"arm64"* ]] || { echo "FAIL: Quick Look embedded ${ql_lib} is not arm64: ${ql_lib_arch}" >&2; exit 1; }
    check_binary_linkage "${ql_lib_path}"
    codesign --verify --strict "${ql_lib_path}"
  done
  assert_plist_value "${ql_appex}/Contents/Info.plist" ":CFBundleIdentifier" "com.crateloom.app.quicklook" "Quick Look Extension CFBundleIdentifier"
  assert_plist_value "${ql_appex}/Contents/Info.plist" ":NSExtension:NSExtensionPointIdentifier" "com.apple.quicklook.preview" "Quick Look Extension point"
  local ql_entitlements
  ql_entitlements="$(codesign -d --entitlements :- "${ql_appex}" 2>/dev/null || true)"
  [[ "${ql_entitlements}" == *"com.apple.security.app-sandbox"* ]] || { echo "FAIL: Quick Look Extension missing App Sandbox entitlement" >&2; exit 1; }
  codesign --verify --strict "${ql_appex}"

  local info_plist="${app}/Contents/Info.plist"
  assert_plist_value "${info_plist}" ":CFBundleIdentifier" "com.crateloom.app" "App CFBundleIdentifier"
  assert_plist_value "${info_plist}" ":NSServices:0:NSMessage" "compressSelectedFiles" "NSServices message"
  assert_plist_value "${info_plist}" ":CFBundleURLTypes:0:CFBundleURLSchemes:0" "crateloom" "CFBundleURLTypes scheme"
  assert_plist_value "${info_plist}" ":LSMinimumSystemVersion" "14.0" "LSMinimumSystemVersion"

  if [[ -n "${EXPECTED_VERSION}" ]]; then
    assert_plist_value "${info_plist}" ":CFBundleShortVersionString" "${EXPECTED_VERSION}" "App CFBundleShortVersionString"
    assert_plist_value "${appex}/Contents/Info.plist" ":CFBundleShortVersionString" "${EXPECTED_VERSION}" "Finder Extension CFBundleShortVersionString"
    assert_plist_value "${ql_appex}/Contents/Info.plist" ":CFBundleShortVersionString" "${EXPECTED_VERSION}" "Quick Look Extension CFBundleShortVersionString"
  fi

  codesign --verify --deep --strict --verbose=1 "${app}"
  echo "PASS: ${app}"
}

verify_app_bundle "${APP_PATH}"

[[ -f "${DMG_PATH}" ]] || { echo "FAIL: DMG missing at ${DMG_PATH}" >&2; exit 1; }

echo "Verifying DMG: ${DMG_PATH}"
MOUNT_POINT="$(mktemp -d /tmp/crateloom-dmg-verify.XXXXXX)"
cleanup_mount() {
  hdiutil detach "${MOUNT_POINT}" -quiet >/dev/null 2>&1 || true
  rmdir "${MOUNT_POINT}" >/dev/null 2>&1 || true
}
trap cleanup_mount EXIT

if diskutil image attach --help >/dev/null 2>&1; then
  diskutil image attach --nobrowse --readOnly --mountPoint "${MOUNT_POINT}" "${DMG_PATH}" >/dev/null
else
  hdiutil attach "${DMG_PATH}" -nobrowse -readonly -mountpoint "${MOUNT_POINT}" >/dev/null
fi

[[ -L "${MOUNT_POINT}/Applications" ]] || { echo "FAIL: DMG missing /Applications symlink" >&2; exit 1; }
applications_link_target="$(readlink "${MOUNT_POINT}/Applications")"
[[ "${applications_link_target}" == "/Applications" ]] || { echo "FAIL: Applications symlink points to ${applications_link_target}" >&2; exit 1; }

verify_app_bundle "${MOUNT_POINT}/CrateLoom.app"

DMG_DIR="$(cd "$(dirname "${DMG_PATH}")" && pwd)"
if [[ -f "${DMG_DIR}/SHA256SUMS.txt" ]]; then
  echo "Verifying checksums: ${DMG_DIR}/SHA256SUMS.txt"
  (cd "${DMG_DIR}" && shasum -a 256 -c SHA256SUMS.txt)
fi

echo "PASS: ${DMG_PATH}"
