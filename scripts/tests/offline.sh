#!/usr/bin/env bash
# Run the same local checks on Linux and Homebrew macOS.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=host-tools.sh
. scripts/tests/host-tools.sh

for config in scripts/config/*.json; do
  jq empty "$config"
done

for script in scripts/*.sh scripts/lib/*.sh scripts/tests/*.sh; do
  bash -n "$script"
done
for script in scripts/templates/*.sh; do
  sh -n "$script"
done

python3 -c '
import pathlib, sys
for p in sys.argv[1:]:
    compile(pathlib.Path(p).read_text(encoding="utf-8"), p, "exec")
' scripts/*.py scripts/tests/*.py

shellcheck --severity=warning --external-sources -P SCRIPTDIR scripts/*.sh scripts/lib/*.sh scripts/tests/*.sh
shellcheck --severity=warning --shell=sh scripts/templates/detect-slot.sh scripts/templates/check-android.sh scripts/templates/performance.sh

log_dir="$(mktemp -d)"
trap 'rm -rf "$log_dir"' EXIT

suites=(
  "bash:scripts/tests/profile-data-test.sh"
  "bash:scripts/tests/config-verify-test.sh"
  "bash:scripts/tests/integrations-compat-test.sh"
  "bash:scripts/tests/anykernel-package-test.sh"
  "bash:scripts/tests/kpm-image-test.sh"
  "python3:scripts/tests/download-clang-test.py"
  "python3:scripts/tests/anykernel-slot-test.py"
  "python3:scripts/tests/android-version-test.py"
  "python3:scripts/tests/android-batch-test.py"
  "python3:scripts/tests/upstream-integrations-test.py"
  "python3:scripts/tests/pipeline-test.py"
  "python3:scripts/tests/performance-test.py"
  "python3:scripts/tests/kernel-tuning-test.py"
  "python3:scripts/tests/maintenance-test.py"
)

pids=()
for i in "${!suites[@]}"; do
  IFS=':' read -r runner script <<< "${suites[$i]}"
  "$runner" "$script" > "${log_dir}/${i}.log" 2>&1 &
  pids+=("$!")
done

status=0
for i in "${!suites[@]}"; do
  if ! wait "${pids[$i]}"; then
    status=1
    echo "::error::Test suite failed: ${suites[$i]}" >&2
  fi
  cat "${log_dir}/${i}.log"
done

exit "$status"
