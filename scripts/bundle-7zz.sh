#!/usr/bin/env bash
set -euo pipefail

PINNED_7ZZ_VERSION="26.06"
PINNED_7ZZ_SHA256="f45be05e8a8dbc25643865d183443a587a49e8b95e3bb796252141c5bb9ace7c"

DEST_PATH="${1:-}"
if [[ -z "${DEST_PATH}" ]]; then
  if [[ -n "${TARGET_BUILD_DIR:-}" && -n "${CONTENTS_FOLDER_PATH:-}" ]]; then
    DEST_PATH="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers/7zz"
  else
    echo "error: destination path not specified and TARGET_BUILD_DIR/CONTENTS_FOLDER_PATH not set" >&2
    exit 1
  fi
fi

SOURCE_7ZZ="${SEVENZIP_SOURCE:-}"
if [[ -z "${SOURCE_7ZZ}" ]]; then
  for candidate in \
    "/opt/homebrew/opt/sevenzip/libexec/7zz" \
    "/usr/local/opt/sevenzip/libexec/7zz"; do
    if [[ -f "${candidate}" ]]; then
      SOURCE_7ZZ="${candidate}"
      break
    fi
  done
fi

if [[ -z "${SOURCE_7ZZ}" || ! -f "${SOURCE_7ZZ}" ]]; then
  echo "error: standalone 7zz (${PINNED_7ZZ_VERSION}) binary not found. Install sevenzip via Homebrew or set SEVENZIP_SOURCE." >&2
  exit 1
fi

ACTUAL_SHA256="$(shasum -a 256 "${SOURCE_7ZZ}" | awk '{print $1}')"
if [[ "${ACTUAL_SHA256}" != "${PINNED_7ZZ_SHA256}" ]]; then
  echo "error: 7zz SHA-256 mismatch!" >&2
  echo "  source:   ${SOURCE_7ZZ}" >&2
  echo "  expected: ${PINNED_7ZZ_SHA256} (7-Zip ${PINNED_7ZZ_VERSION} arm64)" >&2
  echo "  actual:   ${ACTUAL_SHA256}" >&2
  exit 1
fi

NON_SYSTEM_LIBS="$(otool -L "${SOURCE_7ZZ}" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/usr/lib/|/System/Library/)' || true)"
if [[ -n "${NON_SYSTEM_LIBS}" ]]; then
  echo "error: 7zz links non-system dynamic libraries:" >&2
  echo "${NON_SYSTEM_LIBS}" >&2
  exit 1
fi

mkdir -p "$(dirname "${DEST_PATH}")"
cp -f "${SOURCE_7ZZ}" "${DEST_PATH}"
chmod 0755 "${DEST_PATH}"

SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [[ -z "${SIGN_ID}" ]]; then
  SIGN_ID="-"
fi
codesign --force --sign "${SIGN_ID}" "${DEST_PATH}"

echo "Bundled and verified 7zz (${PINNED_7ZZ_VERSION}, sha256=${ACTUAL_SHA256}) -> ${DEST_PATH}"
