#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="${1:-}"
if [[ -z "${DEST_DIR}" ]]; then
  if [[ -n "${TARGET_BUILD_DIR:-}" && -n "${CONTENTS_FOLDER_PATH:-}" ]]; then
    DEST_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Frameworks"
  else
    echo "error: destination directory not specified and TARGET_BUILD_DIR/CONTENTS_FOLDER_PATH not set" >&2
    exit 1
  fi
fi

find_dylib() {
  local name="$1"
  local opt_pkg="$2"
  for candidate in \
    "/opt/homebrew/opt/${opt_pkg}/lib/${name}" \
    "/opt/homebrew/lib/${name}" \
    "/usr/local/opt/${opt_pkg}/lib/${name}" \
    "/usr/local/lib/${name}"; do
    if [[ -f "${candidate}" ]]; then
      echo "${candidate}"
      return 0
    fi
  done
  return 1
}

LIBLZMA_SRC="$(find_dylib "liblzma.5.dylib" "xz" || true)"
if [[ -z "${LIBLZMA_SRC}" || ! -f "${LIBLZMA_SRC}" ]]; then
  echo "error: liblzma.5.dylib not found. Install xz via Homebrew." >&2
  exit 1
fi

LIBZSTD_SRC="$(find_dylib "libzstd.1.dylib" "zstd" || true)"
if [[ -z "${LIBZSTD_SRC}" || ! -f "${LIBZSTD_SRC}" ]]; then
  echo "error: libzstd.1.dylib not found. Install zstd via Homebrew." >&2
  exit 1
fi

mkdir -p "${DEST_DIR}"

cp -fL "${LIBLZMA_SRC}" "${DEST_DIR}/liblzma.5.dylib"
cp -fL "${LIBZSTD_SRC}" "${DEST_DIR}/libzstd.1.dylib"
chmod 0755 "${DEST_DIR}/liblzma.5.dylib" "${DEST_DIR}/libzstd.1.dylib"

for dylib in liblzma.5.dylib libzstd.1.dylib; do
  codesign --remove-signature "${DEST_DIR}/${dylib}" >/dev/null 2>&1 || true
  install_name_tool -id "@loader_path/${dylib}" "${DEST_DIR}/${dylib}"
  leaks="$(otool -L "${DEST_DIR}/${dylib}" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/usr/lib/|/System/Library/|@loader_path/)' || true)"
  if [[ -n "${leaks}" ]]; then
    echo "error: ${DEST_DIR}/${dylib} still references non-system libraries:" >&2
    echo "${leaks}" >&2
    exit 1
  fi
done

SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [[ -z "${SIGN_ID}" ]]; then
  SIGN_ID="-"
fi

sign_dylib() {
  local target="$1"
  if [[ "${SIGN_ID}" == "-" ]]; then
    codesign --force --sign - "${target}" >/dev/null 2>&1
  else
    codesign --force --options runtime --timestamp --sign "${SIGN_ID}" "${target}"
  fi
}

sign_dylib "${DEST_DIR}/liblzma.5.dylib"
sign_dylib "${DEST_DIR}/libzstd.1.dylib"

echo "Bundled and verified Quick Look frameworks -> ${DEST_DIR}"
