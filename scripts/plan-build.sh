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

declare -A revisions=()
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
    root_source "$KSU_TYPE"
    nomount_source "$KSU_TYPE"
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
      --arg variant "$KSU_TYPE${android:+-$android}" --arg type "$KSU_TYPE" \
      '{kernel_branch:$branch,root_solution:$root,variant:$variant,ksu_type:$type,ksu_commit:$commit,nomount_commit:$nomount,lock:$lock}' >> "$tmp/jobs"
  done <<< "$roots"
done <<< "$branches"
matrix="$(jq -cse 'if length == 0 or length != (unique_by(.variant)|length)
  then error("Missing or duplicate build variants") else {include:.} end' "$tmp/jobs")"
expected="$(jq -c '[.include[].variant]' <<< "$matrix")"
{
  echo "matrix=$matrix"
  echo "expected_packages=$expected"
} >> "${GITHUB_OUTPUT:?}"
