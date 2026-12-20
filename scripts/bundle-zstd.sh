#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="${1:-}"
if [[ -z "${DEST_DIR}" ]]; then
  if [[ -n "${TARGET_BUILD_DIR:-}" && -n "${CONTENTS_FOLDER_PATH:-}" ]]; then
    DEST_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers"
  else
    echo "error: destination directory not specified and TARGET_BUILD_DIR/CONTENTS_FOLDER_PATH not set" >&2
    exit 1
  fi
fi

SOURCE_ZSTD="${ZSTD_SOURCE:-}"
if [[ -z "${SOURCE_ZSTD}" ]]; then
  for candidate in \
    "/opt/homebrew/opt/zstd/bin/zstd" \
    "/usr/local/opt/zstd/bin/zstd"; do
    if [[ -f "${candidate}" ]]; then
      SOURCE_ZSTD="${candidate}"
      break
    fi
  done
fi

if [[ -z "${SOURCE_ZSTD}" || ! -f "${SOURCE_ZSTD}" ]]; then
  echo "error: zstd binary not found. Install zstd via Homebrew or set ZSTD_SOURCE." >&2
  exit 1
fi

BREW_PREFIX="$(cd "$(dirname "${SOURCE_ZSTD}")/../../.." && pwd)"

find_dylib() {
  local name="$1"
  local opt_pkg="$2"
  for candidate in \
    "${BREW_PREFIX}/opt/${opt_pkg}/lib/${name}" \
    "${BREW_PREFIX}/lib/${name}"; do
    if [[ -f "${candidate}" ]]; then
      echo "${candidate}"
      return 0
    fi
  done
  return 1
}

LIBZSTD_SRC="$(find_dylib "libzstd.1.dylib" "zstd")"
LIBLZMA_SRC="$(find_dylib "liblzma.5.dylib" "xz")"
LIBLZ4_SRC="$(find_dylib "liblz4.1.dylib" "lz4")"

mkdir -p "${DEST_DIR}"

cp -fL "${SOURCE_ZSTD}" "${DEST_DIR}/zstd"
cp -fL "${LIBZSTD_SRC}" "${DEST_DIR}/libzstd.1.dylib"
cp -fL "${LIBLZMA_SRC}" "${DEST_DIR}/liblzma.5.dylib"
cp -fL "${LIBLZ4_SRC}" "${DEST_DIR}/liblz4.1.dylib"

chmod 0755 "${DEST_DIR}/zstd" "${DEST_DIR}/libzstd.1.dylib" "${DEST_DIR}/liblzma.5.dylib" "${DEST_DIR}/liblz4.1.dylib"

codesign --remove-signature "${DEST_DIR}/zstd" >/dev/null 2>&1 || true
for dylib in libzstd.1.dylib liblzma.5.dylib liblz4.1.dylib; do
  codesign --remove-signature "${DEST_DIR}/${dylib}" >/dev/null 2>&1 || true
  install_name_tool -id "@loader_path/${dylib}" "${DEST_DIR}/${dylib}"
done

while IFS= read -r dep; do
  case "${dep}" in
    *libzstd.1.dylib)
      install_name_tool -change "${dep}" "@loader_path/libzstd.1.dylib" "${DEST_DIR}/zstd"
      ;;
    *liblzma.5.dylib)
      install_name_tool -change "${dep}" "@loader_path/liblzma.5.dylib" "${DEST_DIR}/zstd"
      ;;
    *liblz4.1.dylib)
      install_name_tool -change "${dep}" "@loader_path/liblz4.1.dylib" "${DEST_DIR}/zstd"
      ;;
  esac
done < <(otool -L "${DEST_DIR}/zstd" | tail -n +2 | awk '{print $1}')

for bin in zstd libzstd.1.dylib liblzma.5.dylib liblz4.1.dylib; do
  leaks="$(otool -L "${DEST_DIR}/${bin}" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/usr/lib/|/System/Library/|@loader_path/)' || true)"
  if [[ -n "${leaks}" ]]; then
    echo "error: ${DEST_DIR}/${bin} still references non-system libraries:" >&2
    echo "${leaks}" >&2
    exit 1
  fi
done

SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [[ -z "${SIGN_ID}" ]]; then
  SIGN_ID="-"
fi

sign_helper() {
  local target="$1"
  if [[ "${SIGN_ID}" == "-" ]]; then
    codesign --force --sign - "${target}" >/dev/null 2>&1
  else
    codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${target}"
  fi
}

sign_helper "${DEST_DIR}/libzstd.1.dylib"
sign_helper "${DEST_DIR}/liblzma.5.dylib"
sign_helper "${DEST_DIR}/liblz4.1.dylib"
sign_helper "${DEST_DIR}/zstd"

"${DEST_DIR}/zstd" --version >/dev/null
echo "Bundled and verified zstd + dylibs -> ${DEST_DIR}/zstd"
