#!/usr/bin/env bash
# Run the same local checks on Linux and Homebrew macOS.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck source=host-tools.sh
. scripts/tests/host-tools.sh
for script in scripts/*.sh scripts/lib/*.sh scripts/tests/*.sh; do
  bash -n "$script"
done
for script in scripts/templates/*.sh; do
  sh -n "$script"
done
shellcheck --severity=warning --external-sources -P SCRIPTDIR scripts/*.sh scripts/lib/*.sh scripts/tests/*.sh
shellcheck --severity=warning --shell=sh scripts/templates/detect-slot.sh
bash scripts/tests/profile-data-test.sh
bash scripts/tests/kpm-image-test.sh
for suite in download-clang anykernel-slot android-batch upstream-integrations pipeline; do
  python3 "scripts/tests/$suite-test.py"
done
