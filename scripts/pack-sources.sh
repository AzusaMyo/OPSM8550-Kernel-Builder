#!/usr/bin/env bash
# Share Git objects only. Each consumer creates its own repository and checkout.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for key in SOC SOURCE_LAYOUT KERNEL_CLONE_DIR MODULES_CLONE_DIR KERNEL_BRANCH MODULES_BRANCH \
           KERNEL_REPO MODULES_REPO KERNEL_COMMIT MODULES_COMMIT; do
  value="$(jq -er --arg key "$key" '.[$key] | strings | select(length > 0)' <<< "${SOURCE_LOCK:?}")"
  export "$key=$value"
done
FETCH_SOURCE_OBJECTS_ONLY=1 bash "$SCRIPT_DIR/clone-sources.sh"
mkdir source-packs
for tree in "$SOC" "$MODULES_CLONE_DIR"; do
  commit="$(git -C "$tree" rev-parse HEAD)"
  git -C "$tree" pack-objects --stdout --revs <<< "$commit" > "source-packs/$commit.pack"
done
echo "- Source pack preparation took ${SECONDS}s" >> "${GITHUB_STEP_SUMMARY:?}"
