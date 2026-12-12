#!/usr/bin/env bash
# Resolve each source pair once, then reuse it for every root in that branch.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/profile-data.sh
. "$SCRIPT_DIR/lib/profile-data.sh"
# shellcheck source=lib/build-metadata.sh
. "$SCRIPT_DIR/lib/build-metadata.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
branches="$(jq -er '.[]' <<< "${MATRIX_KERNEL_BRANCHES:?}")"
roots="$(jq -er '.[]' <<< "${MATRIX_ROOT_SOLUTIONS:?}")"
while IFS= read -r branch; do
  batch=0
  if [[ "$branch" != selected ]]; then
    batch=1
    export INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH="$branch"
  fi
  : > "$tmp/env"
  INPUT_ROOT_SOLUTION="No root changes" INPUT_ANDROID_BATCH_BUILD="$batch" \
    GITHUB_ENV="$tmp/env" GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null \
    bash "$SCRIPT_DIR/resolve-profile.sh"
  lock="$(jq -Rn '[inputs | capture("^(?<key>[^=]+)=(?<value>.*)$")] | from_entries |
    {PROFILE_ID,TARGET_NAME,DEVICE_CODENAMES,DEVICE_NAMES,SOC,KERNEL_REPO,MODULES_REPO,
     KERNEL_BRANCH,MODULES_BRANCH,KERNEL_COMMIT,MODULES_COMMIT,SUPPORTED_ANDROID_VERSIONS,
     CLANG_VERSION,ROM_GKI_MODULE_COMPAT,ANDROID_BATCH_BUILD}' < "$tmp/env")"
  android="$(android_build_variant "$batch" "$(jq -r .SUPPORTED_ANDROID_VERSIONS <<< "$lock")")"
  while IFS= read -r root; do
    resolve_root_solution "$root"
    jq -cn --arg branch "$branch" --arg root "$root" --argjson lock "$lock" \
      --arg variant "$KSU_TYPE${android:+-$android}" --arg type "$KSU_TYPE" \
      '{kernel_branch:$branch,root_solution:$root,variant:$variant,ksu_type:$type,lock:$lock}' >> "$tmp/jobs"
  done <<< "$roots"
done <<< "$branches"
matrix="$(jq -cse 'if length == 0 or length != (unique_by(.variant)|length)
  then error("Missing or duplicate build variants") else {include:.} end' "$tmp/jobs")"
expected="$(jq -c '[.include[].variant]' <<< "$matrix")"
{
  echo "matrix=$matrix"
  echo "expected_packages=$expected"
} >> "${GITHUB_OUTPUT:?}"
