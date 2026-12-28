#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
LOCK_DIR="/tmp/crateloom-verify.lock"

SCENARIOS=(
  "test01_LocalBrowsingAndSidebarBookmarks"
  "test02_CompressionOptionsAndExclusionRules"
  "test03_ArchiveBrowsingSearchAndInspectorPane"
  "test04_SpacebarQuickLookAndBinaryQuickInfoCard"
  "test05_EncryptedArchiveUnlock"
  "test06_BatchArchiveConversion"
  "test07_SidebarSettingsAndPreviewCache"
  "test08_OnboardingWizardProgression"
)

usage() {
  cat <<'EOF'
Usage:
  verify-crateloom.sh list
  verify-crateloom.sh build   --run-id <id>
  verify-crateloom.sh doctor  --run-id <id>
  verify-crateloom.sh drive   <scenario> --run-id <id>
  verify-crateloom.sh cleanup --run-id <id>
EOF
}

CMD="${1:-}"
shift || true

SCENARIO=""
RUN_ID=""

if [[ "${CMD}" == "drive" ]]; then
  SCENARIO="${1:-}"
  shift || true
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id)
      RUN_ID="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

require_run_id() {
  if [[ -z "${RUN_ID}" ]]; then
    echo "error: --run-id <id> is required" >&2
    exit 2
  fi
  if [[ ! "${RUN_ID}" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "error: invalid --run-id '${RUN_ID}'" >&2
    exit 2
  fi
}

derived_data_path() {
  echo "/tmp/crateloom-verify-${RUN_ID}-dd"
}

evidence_dir_path() {
  echo "${ROOT_DIR}/build/verification/${RUN_ID}"
}

pid_file_path() {
  echo "/tmp/crateloom-verify-${RUN_ID}.pids"
}

app_bundle_path() {
  echo "$(derived_data_path)/Build/Products/Debug/CrateLoom.app"
}

runner_bundle_path() {
  echo "$(derived_data_path)/Build/Products/Debug/CrateLoomUITests-Runner.app"
}

find_sevenzip() {
  local candidates=(
    "${SEVENZIP_SOURCE:-}"
    "/opt/homebrew/opt/sevenzip/libexec/7zz"
    "/opt/homebrew/bin/7zz"
    "/usr/local/bin/7zz"
  )
  for c in "${candidates[@]}"; do
    if [[ -n "${c}" && -x "${c}" ]]; then
      echo "${c}"
      return 0
    fi
  done
  return 1
}

case "${CMD}" in
  list)
    printf '%s\n' "${SCENARIOS[@]}"
    ;;

  build)
    require_run_id
    DD="$(derived_data_path)"
    EV="$(evidence_dir_path)"
    mkdir -p "${EV}/screenshots"

    echo "==> [verify-crateloom] Generating Xcode project (if needed)"
    if [[ ! -d "${ROOT_DIR}/CrateLoom.xcodeproj" ]]; then
      (cd "${ROOT_DIR}" && xcodegen generate)
    fi

    echo "==> [verify-crateloom] Building CrateLoom + CrateLoomUITests into ${DD}"
    xcodebuild build-for-testing \
      -project "${ROOT_DIR}/CrateLoom.xcodeproj" \
      -scheme CrateLoom \
      -configuration Debug \
      -destination "platform=macOS,arch=arm64" \
      -derivedDataPath "${DD}" \
      CODE_SIGN_IDENTITY="-" \
      DEVELOPMENT_TEAM="" \
      ENABLE_HARDENED_RUNTIME=NO \
      > "${EV}/build.log" 2>&1

    APP="$(app_bundle_path)"
    if [[ ! -d "${APP}" ]]; then
      echo "error: CrateLoom.app not found at ${APP} (see ${EV}/build.log)" >&2
      exit 1
    fi
    echo "READY: ${APP}"
    ;;

  doctor)
    require_run_id
    OK=1
    ARCH="$(uname -m)"
    echo "Host arch: ${ARCH}"
    [[ "${ARCH}" == "arm64" ]] || { echo "FAIL: requires arm64 macOS" >&2; OK=0; }

    for tool in xcodebuild xcrun xcodegen; do
      if command -v "${tool}" >/dev/null 2>&1; then
        echo "Tool ${tool}: $(command -v "${tool}")"
      else
        echo "FAIL: missing tool '${tool}'" >&2
        OK=0
      fi
    done

    if SZ="$(find_sevenzip)"; then
      echo "Host 7zz: ${SZ}"
    else
      echo "FAIL: host 7zz not found (required for E2E fixture creation)" >&2
      OK=0
    fi

    APP="$(app_bundle_path)"
    RUNNER="$(runner_bundle_path)"
    for path in \
      "${APP}" \
      "${RUNNER}" \
      "${APP}/Contents/Helpers/7zz" \
      "${APP}/Contents/Helpers/zstd" \
      "${APP}/Contents/PlugIns/CrateLoomFinderExtension.appex" \
      "${APP}/Contents/PlugIns/CrateLoomQuickLook.appex"; do
      if [[ -e "${path}" ]]; then
        echo "Bundle OK: ${path}"
      else
        echo "FAIL: missing built artifact ${path} (run build --run-id ${RUN_ID} first)" >&2
        OK=0
      fi
    done

    if [[ -d "${LOCK_DIR}" ]]; then
      HOLDER="$(cat "${LOCK_DIR}/run_id" 2>/dev/null || echo unknown)"
      if [[ "${HOLDER}" != "${RUN_ID}" ]]; then
        echo "FAIL: another verification run holds ${LOCK_DIR} (run_id=${HOLDER})" >&2
        OK=0
      fi
    fi

    if [[ "${OK}" -ne 1 ]]; then
      exit 1
    fi
    echo "DOCTOR OK (run_id=${RUN_ID})"
    ;;

  drive)
    require_run_id
    if [[ -z "${SCENARIO}" ]]; then
      echo "error: scenario name required" >&2
      usage >&2
      exit 2
    fi

    if ! mkdir "${LOCK_DIR}" 2>/dev/null; then
      HOLDER="$(cat "${LOCK_DIR}/run_id" 2>/dev/null || echo unknown)"
      echo "error: desktop UI lock held by run_id=${HOLDER}; refusing concurrent drive" >&2
      exit 1
    fi
    echo "${RUN_ID}" > "${LOCK_DIR}/run_id"
    trap 'rm -rf "${LOCK_DIR}"' EXIT

    DD="$(derived_data_path)"
    EV="$(evidence_dir_path)"
    SHOTS="${EV}/screenshots"
    XCRESULT="${EV}/${SCENARIO}.xcresult"
    LOG="${EV}/${SCENARIO}.log"
    PIDFILE="$(pid_file_path)"

    mkdir -p "${SHOTS}"
    rm -rf "${XCRESULT}"

    echo "==> [verify-crateloom] Driving ${SCENARIO} (run_id=${RUN_ID})"
    TEST_RUNNER_UITEST_SCREENSHOT_DIR="${SHOTS}" \
    UITEST_SCREENSHOT_DIR="${SHOTS}" \
    xcodebuild test-without-building \
      -project "${ROOT_DIR}/CrateLoom.xcodeproj" \
      -scheme CrateLoom \
      -configuration Debug \
      -destination "platform=macOS,arch=arm64" \
      -derivedDataPath "${DD}" \
      -only-testing:"CrateLoomUITests/CrateLoomE2ETests/${SCENARIO}" \
      -resultBundlePath "${XCRESULT}" \
      > "${LOG}" 2>&1 &
    CHILD_PID=$!
    echo "${CHILD_PID}" >> "${PIDFILE}"

    if wait "${CHILD_PID}"; then
      STATUS="PASS"
    else
      STATUS="FAIL"
    fi

    if [[ -d "${XCRESULT}" ]]; then
      mkdir -p "${SHOTS}/${SCENARIO}"
      xcrun xcresulttool export attachments --path "${XCRESULT}" --output-path "${SHOTS}/${SCENARIO}" >/dev/null 2>&1 || true
    fi

    echo "${STATUS}: ${SCENARIO}"
    echo "Evidence: ${EV}"
    echo "Log:      ${LOG}"
    echo "Shots:    ${SHOTS}"

    if [[ "${STATUS}" != "PASS" ]]; then
      exit 1
    fi
    ;;

  cleanup)
    require_run_id
    DD="$(derived_data_path)"
    PIDFILE="$(pid_file_path)"
    EV="$(evidence_dir_path)"

    if [[ -f "${PIDFILE}" ]]; then
      while IFS= read -r pid; do
        if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
          kill -TERM "${pid}" 2>/dev/null || true
          wait "${pid}" 2>/dev/null || true
        fi
      done < "${PIDFILE}"
      rm -f "${PIDFILE}"
    fi

    if [[ -d "${LOCK_DIR}" ]]; then
      HOLDER="$(cat "${LOCK_DIR}/run_id" 2>/dev/null || echo "")"
      if [[ "${HOLDER}" == "${RUN_ID}" ]]; then
        rm -rf "${LOCK_DIR}"
      fi
    fi

    rm -rf "${DD}"
    echo "CLEANUP OK (removed ${DD}; preserved evidence at ${EV})"
    ;;

  *)
    usage >&2
    exit 2
    ;;
esac
