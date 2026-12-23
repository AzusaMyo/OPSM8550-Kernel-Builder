#!/usr/bin/env bash
# Fetch independent inputs concurrently. Always collect both exit statuses.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

prepare_input() {
  local label="$1" started=$SECONDS status=0
  shift
  "$@" || status=$?
  printf -- '- %s took %ss (exit %s)\n' "$label" "$((SECONDS - started))" "$status" >> "${GITHUB_STEP_SUMMARY:?}"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    if [[ "$label" == "Clang preparation" ]]; then
      echo "compiler_seconds=$((SECONDS - started))" >> "$GITHUB_OUTPUT"
    else
      echo "checkout_seconds=$((SECONDS - started))" >> "$GITHUB_OUTPUT"
    fi
  fi
  return "$status"
}

clang_pid=""
if [[ "${BUILD_MODE:?}" != 'Patch/config validation only' ]]; then
  prepare_input "Clang preparation" timeout -k 30s 25m bash "$SCRIPT_DIR/download-clang.sh" &
  clang_pid=$!
fi
status=0
prepare_input "Source checkout" bash "$SCRIPT_DIR/clone-sources.sh" || status=$?
if [[ -n "$clang_pid" ]]; then
  wait "$clang_pid" || status=$?
fi
exit "$status"
