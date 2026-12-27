#!/usr/bin/env bash
# Resolve each source pair once, then reuse it for every root in that branch.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/profile-data.sh
. "$SCRIPT_DIR/lib/profile-data.sh"
# shellcheck source=lib/build-metadata.sh
. "$SCRIPT_DIR/lib/build-metadata.sh"

# shellcheck source=lib/git-helpers.sh
. "$SCRIPT_DIR/lib/git-helpers.sh"
# shellcheck source=lib/finasu-release.sh
. "$SCRIPT_DIR/lib/finasu-release.sh"
# shellcheck source=lib/root-source.sh
. "$SCRIPT_DIR/lib/root-source.sh"

performance="$(python3 "$SCRIPT_DIR/kernel_tuning.py" plan)"
declare -A revisions=()
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if [[ -z "${MATRIX_ROOT_SOLUTIONS:-}" ]]; then
  MATRIX_ROOT_SOLUTIONS="$(expand_root_selection "${INPUT_ROOT_SOLUTION:?}" "${INPUT_ROOT_ADDONS:-None}")"
fi
if [[ -z "${MATRIX_KERNEL_BRANCHES:-}" ]]; then
  if [[ "${INPUT_BRANCH_MODE:-}" == "Build Android 16 + 17 (crDroid batch)" ||
        "${INPUT_BRANCH_MODE:-}" == "Android 16 + 17 (crDroid batch)" ||
        ( -z "${INPUT_BRANCH_MODE:-}" && (
            "${INPUT_KERNEL_BRANCH:-}" == "Android 16 + 17 (crDroid batch)" ||
            "${INPUT_KERNEL_BRANCH:-}" == "Build Android 16 + 17 (crDroid batch)" ) ) ]]; then
    MATRIX_KERNEL_BRANCHES='["16.0","17.0"]'
  else
    MATRIX_KERNEL_BRANCHES='["selected"]'
  fi
fi
branches="$(jq -er '.[]' <<< "${MATRIX_KERNEL_BRANCHES:?}")"
roots="$(jq -er '.[]' <<< "${MATRIX_ROOT_SOLUTIONS:?}")"
while IFS= read -r branch; do
  batch=0
  if [[ "$branch" != selected ]]; then
    batch=1
    export INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH="$branch"
  fi
  : > "$tmp/env"
  INPUT_ROOT_SOLUTION="No root changes" INPUT_ROOT_ADDONS="None" INPUT_ANDROID_BATCH_BUILD="$batch" \
    GITHUB_ENV="$tmp/env" GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null \
    bash "$SCRIPT_DIR/resolve-profile.sh"
  lock="$(jq -Rn '[inputs | capture("^(?<key>[^=]+)=(?<value>.*)$")] | from_entries |
    {PROFILE_ID,TARGET_NAME,DEVICE_CODENAMES,DEVICE_NAMES,SOC,KERNEL_REPO,MODULES_REPO,
     SOURCE_LAYOUT,KERNEL_CLONE_DIR,MODULES_CLONE_DIR,KERNEL_BRANCH,MODULES_BRANCH,KERNEL_COMMIT,MODULES_COMMIT,ROM_RELEASE,SUPPORTED_ANDROID_VERSIONS,
     CLANG_VERSION,CLANG_PIN_HASH,ROM_GKI_MODULE_COMPAT,ANDROID_BATCH_BUILD}' < "$tmp/env")"
  android="$(android_build_variant "$batch" "$(jq -r .SUPPORTED_ANDROID_VERSIONS <<< "$lock")")"
  soc="$(jq -er .SOC <<< "$lock")"
  kernel_branch="$(jq -er .KERNEL_BRANCH <<< "$lock")"
  while IFS= read -r root; do
    resolve_root_solution "$root"
    root_source "$KSU_TYPE"
    nomount_source "$KSU_TYPE"
    resolve_integration_pins "$soc" "$kernel_branch"
    if [[ -n "$NOMOUNT_REF" && -z "$NOMOUNT_COMMIT" ]]; then
      if [[ ! -v revisions[nomount] ]]; then
        revisions[nomount]="$(git_resolve_branch_commit "$NOMOUNT_REPO" "$NOMOUNT_REF")"
      fi
      NOMOUNT_COMMIT="${revisions[nomount]}"
    fi
    if [[ ! -v revisions[$KSU_TYPE] ]]; then
      if [[ -n "$KSU_REPO" && -z "$KSU_COMMIT" ]]; then
        KSU_COMMIT="$(git_resolve_branch_commit "$KSU_REPO" "$KSU_REF")"
      fi
      revisions[$KSU_TYPE]="$KSU_COMMIT"
    fi
    jq -cn --arg nomount "$NOMOUNT_COMMIT" --arg commit "${revisions[$KSU_TYPE]}" --arg branch "$branch" --arg root "$root" --argjson lock "$lock" \
      --argjson performance "$performance" --arg susfs "$SUSFS_COMMIT" --arg zero "$ZEROMOUNT_COMMIT" \
      --arg ak "$ANYKERNEL_PIN_COMMIT" --arg kpm "$ENABLE_KPM" \
      --arg variant "$KSU_TYPE${android:+-$android}" --arg type "$KSU_TYPE" \
      '{kernel_branch:$branch,performance:$performance,root_solution:$root,variant:$variant,ksu_type:$type,ksu_commit:$commit,nomount_commit:$nomount,lock:$lock,
        integrations:{susfs_commit:$susfs,zeromount_patch_commit:$zero,anykernel_commit:$ak,kpm_enabled:($kpm=="1")}}' >> "$tmp/jobs"
  done <<< "$roots"
done <<< "$branches"
matrix="$(jq -cse 'if length == 0 or length != (unique_by(.variant)|length)
  then error("Missing or duplicate build variants") else {include:.} end' "$tmp/jobs")"
expected="$(jq -c '[.include[].variant]' <<< "$matrix")"
sources="$(jq -c '[.include | group_by(.kernel_branch)[] | select(length > 1) | .[0] | {kernel_branch,lock}]' <<< "$matrix")"
{
  echo "clang_matrix=$(jq -c '[.include | group_by(.lock.CLANG_VERSION)[] | select(length > 1)
    | .[0].lock | {version:.CLANG_VERSION, pin:.CLANG_PIN_HASH}]' <<< "$matrix")"
  echo "source_matrix=$sources"
  echo "matrix=$matrix"
  echo "expected_packages=$expected"
} >> "${GITHUB_OUTPUT:?}"
