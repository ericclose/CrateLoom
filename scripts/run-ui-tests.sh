#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
OUT_DIR="${ROOT_DIR}/build/ui-test-recordings/${TIMESTAMP}"
SCREENSHOT_DIR="${OUT_DIR}/screenshots"
DERIVED_DATA="/tmp/crateloom-uitest-dd"

mkdir -p "${OUT_DIR}" "${SCREENSHOT_DIR}"

echo "==> Generating Xcode project via XcodeGen"
(cd "${ROOT_DIR}" && xcodegen generate)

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

echo "==> Building CrateLoom + CrateLoomUITests for testing"
xcodebuild build-for-testing \
  -project "${ROOT_DIR}/CrateLoom.xcodeproj" \
  -scheme CrateLoom \
  -configuration Debug \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGN_IDENTITY="-" \
  DEVELOPMENT_TEAM="" \
  ENABLE_HARDENED_RUNTIME=NO \
  > "${OUT_DIR}/build.log" 2>&1

PASSED=0
FAILED=0

for SCENARIO in "${SCENARIOS[@]}"; do
  echo "==> Running scenario: ${SCENARIO}"
  VIDEO_PATH="${OUT_DIR}/${SCENARIO}.mov"
  XCRESULT_PATH="${OUT_DIR}/${SCENARIO}.xcresult"
  REC_PID=""

  # Attempt screen recording; gracefully fall back to screenshots/.xcresult if permission is unavailable.
  if command -v screencapture >/dev/null 2>&1; then
    screencapture -v -x "${VIDEO_PATH}" >/dev/null 2>&1 &
    REC_PID=$!
    sleep 0.5
    if ! kill -0 "${REC_PID}" 2>/dev/null; then
      echo "    (screencapture unavailable or lacks Screen Recording permission; capturing .xcresult + PNG screenshots)"
      REC_PID=""
      rm -f "${VIDEO_PATH}"
    fi
  fi

  if TEST_RUNNER_UITEST_SCREENSHOT_DIR="${SCREENSHOT_DIR}" \
     UITEST_SCREENSHOT_DIR="${SCREENSHOT_DIR}" \
     xcodebuild test-without-building \
       -project "${ROOT_DIR}/CrateLoom.xcodeproj" \
       -scheme CrateLoom \
       -configuration Debug \
       -destination "platform=macOS,arch=arm64" \
       -derivedDataPath "${DERIVED_DATA}" \
       -only-testing:"CrateLoomUITests/CrateLoomE2ETests/${SCENARIO}" \
       -resultBundlePath "${XCRESULT_PATH}" \
       > "${OUT_DIR}/${SCENARIO}.log" 2>&1; then
    echo "    PASS: ${SCENARIO}"
    PASSED=$((PASSED + 1))
  else
    echo "    FAIL: ${SCENARIO} (see ${OUT_DIR}/${SCENARIO}.log)"
    FAILED=$((FAILED + 1))
  fi

  if [[ -n "${REC_PID}" ]] && kill -0 "${REC_PID}" 2>/dev/null; then
    kill -INT "${REC_PID}" 2>/dev/null || true
    wait "${REC_PID}" 2>/dev/null || true
  fi

  if [[ -d "${XCRESULT_PATH}" ]]; then
    mkdir -p "${SCREENSHOT_DIR}/${SCENARIO}"
    xcrun xcresulttool export attachments --path "${XCRESULT_PATH}" --output-path "${SCREENSHOT_DIR}/${SCENARIO}" >/dev/null 2>&1 || true
  fi
done

echo ""
echo "==> E2E UI Test Summary: ${PASSED} passed, ${FAILED} failed"
echo "    Output directory: ${OUT_DIR}"
echo "    Screenshots:      ${SCREENSHOT_DIR}"
ls -la "${OUT_DIR}"
ls -la "${SCREENSHOT_DIR}" || true

if [[ ${FAILED} -gt 0 ]]; then
  exit 1
fi
