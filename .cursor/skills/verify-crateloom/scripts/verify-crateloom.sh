#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
APP_BUNDLE="${REPO_ROOT}/dist/CrateLoom.app"
APP_BINARY="${APP_BUNDLE}/Contents/MacOS/CrateLoom"

usage() {
  cat <<'EOF'
Usage: verify-crateloom.sh <command> --run-id <id> [options]

Commands:
  launch   --run-id <id>                                    Seed fixtures and launch dist/CrateLoom.app (PID-tracked)
  doctor   --run-id <id>                                    Read-only health check on app bundle, helpers, plugins, and tracked PID
  drive    --run-id <id> --action <action> --path <p> [...] [--format <zip|7z>] [--algorithm <sha256|sha1|crc32|all>] [--wait <sec>]
  evidence --run-id <id> --name <label> [--check-file <p>]  Capture process, window metadata, and file-system proof into evidence dir
  cleanup  --run-id <id>                                    Terminate tracked PID and delete scratch fixtures (preserves evidence dir)
EOF
  exit 2
}

[[ $# -ge 1 ]] || usage
CMD="$1"
shift

RUN_ID=""
ACTION=""
FORMAT="zip"
ALGORITHM="sha256"
WAIT_SEC="2.0"
EVIDENCE_NAME="snapshot"
declare -a PATHS=()
declare -a CHECK_FILES=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id) RUN_ID="$2"; shift 2 ;;
    --action) ACTION="$2"; shift 2 ;;
    --path) PATHS+=("$2"); shift 2 ;;
    --format) FORMAT="$2"; shift 2 ;;
    --algorithm) ALGORITHM="$2"; shift 2 ;;
    --wait) WAIT_SEC="$2"; shift 2 ;;
    --name) EVIDENCE_NAME="$2"; shift 2 ;;
    --check-file) CHECK_FILES+=("$2"); shift 2 ;;
    *) echo "Unknown argument: $1" >&2; usage ;;
  esac
done

[[ -n "${RUN_ID}" ]] || { echo "Error: --run-id is required" >&2; usage; }

SCRATCH_DIR="/tmp/crateloom-verify-${RUN_ID}"
EVIDENCE_DIR="/tmp/crateloom-evidence-${RUN_ID}"
PID_FILE="${SCRATCH_DIR}/app.pid"
LOG_FILE="${SCRATCH_DIR}/app.log"
FIXTURES_DIR="${SCRATCH_DIR}/fixtures"

read_pid() {
  [[ -f "${PID_FILE}" ]] || return 1
  cat "${PID_FILE}"
}

pid_is_alive() {
  local pid="$1"
  kill -0 "${pid}" 2>/dev/null
}

cmd_launch() {
  if [[ ! -x "${APP_BINARY}" ]]; then
    echo "FAIL: ${APP_BINARY} not found. Run ./scripts/package-dmg.sh first." >&2
    exit 1
  fi

  if pgrep -x CrateLoom >/dev/null 2>&1; then
    echo "FAIL: Another CrateLoom instance is already running. Refusing to double-drive a shared macOS instance." >&2
    exit 1
  fi

  mkdir -p "${FIXTURES_DIR}/nested" "${EVIDENCE_DIR}"
  printf 'CrateLoom verification alpha\n' > "${FIXTURES_DIR}/alpha.txt"
  printf 'CrateLoom verification beta\n' > "${FIXTURES_DIR}/beta.txt"
  printf 'Nested document content\n' > "${FIXTURES_DIR}/nested/readme.md"

  local helper_7zz="${APP_BUNDLE}/Contents/Helpers/7zz"
  "${helper_7zz}" a -tzip -y "${FIXTURES_DIR}/sample.zip" "${FIXTURES_DIR}/alpha.txt" "${FIXTURES_DIR}/nested" >/dev/null

  "${APP_BINARY}" >"${LOG_FILE}" 2>&1 &
  local pid=$!
  echo "${pid}" > "${PID_FILE}"

  sleep 0.8
  if ! pid_is_alive "${pid}"; then
    echo "FAIL: CrateLoom exited immediately during launch (see ${LOG_FILE})" >&2
    exit 1
  fi

  echo "LAUNCHED pid=${pid} scratch=${SCRATCH_DIR} evidence=${EVIDENCE_DIR}"
}

cmd_doctor() {
  local ok=0
  echo "==> Doctor check (run-id=${RUN_ID})"

  if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "FAIL: App bundle missing at ${APP_BUNDLE}" >&2
    ok=1
  else
    echo "OK: App bundle present at ${APP_BUNDLE}"
  fi

  for bin in "${APP_BUNDLE}/Contents/Helpers/7zz" "${APP_BUNDLE}/Contents/Helpers/zstd"; do
    if [[ -x "${bin}" ]]; then
      echo "OK: Helper executable: ${bin}"
    else
      echo "FAIL: Helper missing or not executable: ${bin}" >&2
      ok=1
    fi
  done

  for appex in \
    "${APP_BUNDLE}/Contents/PlugIns/CrateLoomFinderExtension.appex" \
    "${APP_BUNDLE}/Contents/PlugIns/CrateLoomQuickLook.appex"; do
    if [[ -d "${appex}" ]] && codesign --verify --strict "${appex}" 2>/dev/null; then
      echo "OK: Embedded extension valid: $(basename "${appex}")"
    else
      echo "FAIL: Embedded extension missing or invalid signature: ${appex}" >&2
      ok=1
    fi
  done

  if pid="$(read_pid 2>/dev/null)" && pid_is_alive "${pid}"; then
    local cmdline
    cmdline="$(ps -p "${pid}" -o command= || true)"
    if [[ "${cmdline}" == *"${APP_BINARY}"* ]]; then
      echo "OK: Tracked CrateLoom process alive (pid=${pid})"
    else
      echo "FAIL: PID ${pid} does not match ${APP_BINARY}: ${cmdline}" >&2
      ok=1
    fi
  else
    echo "FAIL: No live tracked CrateLoom process in ${PID_FILE}" >&2
    ok=1
  fi

  exit "${ok}"
}

cmd_drive() {
  [[ -n "${ACTION}" ]] || { echo "Error: --action is required for drive" >&2; exit 2; }
  [[ ${#PATHS[@]} -gt 0 ]] || { echo "Error: at least one --path is required for drive" >&2; exit 2; }

  local pid
  pid="$(read_pid)" || { echo "FAIL: No tracked PID at ${PID_FILE}" >&2; exit 1; }
  pid_is_alive "${pid}" || { echo "FAIL: Tracked CrateLoom (pid=${pid}) is not running" >&2; exit 1; }

  local url
  url="$(python3 - "${ACTION}" "${FORMAT}" "${ALGORITHM}" "${PATHS[@]}" <<'PY'
import sys, urllib.parse
action, fmt, alg = sys.argv[1], sys.argv[2], sys.argv[3]
paths = sys.argv[4:]
host = action
params = [("path", p) for p in paths]
if action == "quick-compress":
    host = "quick-compress-7z" if fmt == "7z" else "quick-compress-zip"
elif action == "checksum":
    params.append(("algorithm", alg))
print(f"crateloom://{host}?" + urllib.parse.urlencode(params))
PY
)"

  echo "DRIVING url=${url}"
  open -a "${APP_BUNDLE}" "${url}"
  sleep "${WAIT_SEC}"

  if ! pid_is_alive "${pid}"; then
    echo "FAIL: CrateLoom (pid=${pid}) crashed or terminated unexpectedly after driving ${ACTION}" >&2
    exit 1
  fi

  echo "OK: Tracked CrateLoom (pid=${pid}) remained alive after ${ACTION}"
}

cmd_evidence() {
  mkdir -p "${EVIDENCE_DIR}"
  local pid
  pid="$(read_pid 2>/dev/null || echo "")"
  local report="${EVIDENCE_DIR}/${EVIDENCE_NAME}.txt"

  {
    echo "run_id=${RUN_ID}"
    echo "timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "app_bundle=${APP_BUNDLE}"
    echo "tracked_pid=${pid}"
    if [[ -n "${pid}" ]] && pid_is_alive "${pid}"; then
      echo "process_state=ALIVE"
    else
      echo "process_state=NOT_RUNNING"
    fi
    echo "--- windows ---"
    if [[ -n "${pid}" ]]; then
      swift -e "
import CoreGraphics
import Foundation
let targetPID = Int32(${pid})
let list = (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]) ?? []
let matched = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == targetPID && ($0[kCGWindowLayer as String] as? Int) == 0 }
if matched.isEmpty {
    print(\"window_count=0\")
} else {
    for w in matched {
        let id = w[kCGWindowNumber as String] as? Int ?? 0
        let name = w[kCGWindowName as String] as? String ?? \"\"
        let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let width = Int((bounds[\"Width\"] as? Double) ?? 0)
        let height = Int((bounds[\"Height\"] as? Double) ?? 0)
        print(\"window_id=\\(id) title=\\\"\\(name)\\\" bounds=\\(width)x\\(height)\")
    }
}
" 2>/dev/null || echo "window_query_unavailable"
    fi
    if [[ ${#CHECK_FILES[@]} -gt 0 ]]; then
      echo "--- files ---"
      for f in "${CHECK_FILES[@]}"; do
        if [[ -e "${f}" ]]; then
          local sz
          sz="$(stat -f '%z' "${f}" 2>/dev/null || echo 0)"
          echo "EXISTS ${f} bytes=${sz}"
        else
          echo "MISSING ${f}"
        fi
      done
    fi
  } > "${report}"

  cat "${report}"
  echo "EVIDENCE_SAVED=${report}"
}

cmd_cleanup() {
  if pid="$(read_pid 2>/dev/null)"; then
    if pid_is_alive "${pid}"; then
      kill -TERM "${pid}" 2>/dev/null || true
      for _ in $(seq 1 20); do
        pid_is_alive "${pid}" || break
        sleep 0.1
      done
      if pid_is_alive "${pid}"; then
        kill -KILL "${pid}" 2>/dev/null || true
      fi
      echo "STOPPED pid=${pid}"
    fi
  fi

  rm -rf "${SCRATCH_DIR}"
  echo "CLEANED scratch=${SCRATCH_DIR} (evidence preserved at ${EVIDENCE_DIR})"
}

case "${CMD}" in
  launch) cmd_launch ;;
  doctor) cmd_doctor ;;
  drive) cmd_drive ;;
  evidence) cmd_evidence ;;
  cleanup) cmd_cleanup ;;
  *) usage ;;
esac
