#!/usr/bin/env bash
# Single-variant entry point. All generated files live in a fresh directory.
set -euo pipefail
scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode=full
install=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --list) jq -r '.profiles[].name' "$scripts/config/profiles.json"; exit ;;
    --validate) mode=validate ;;
    --plan) mode=plan ;;
    --install-deps) install=1 ;;
    --help|-h)
      echo "Usage: bash scripts/build-local.sh [--list | --plan | --validate] [--install-deps]"
      echo "Choose a single build with INPUT_BUILD_PROFILE, INPUT_KERNEL_BRANCH, INPUT_ROOT_SOLUTION and INPUT_ROOT_ADDONS."
      echo "Use INPUT_PERFORMANCE_PROFILE and per-setting INPUT_* overrides from docs/tuning.md."
      exit ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
if [[ "$mode" != plan && "$(uname -sm)" != "Linux x86_64" ]]; then
  echo "Full and validation builds need x86-64 Linux. Use --plan to check inputs." >&2
  exit 2
fi
export INPUT_BUILD_PROFILE="${INPUT_BUILD_PROFILE:-SM8550 | OnePlus 11 / 12R | LineageOS (recommended)}"
export INPUT_KERNEL_BRANCH="${INPUT_KERNEL_BRANCH:-Auto (recommended)}"
export INPUT_CLANG_CHOICE="${INPUT_CLANG_CHOICE:-Recommended (auto-select based on branch)}"
export INPUT_ROOT_SOLUTION="${INPUT_ROOT_SOLUTION:-No root changes}"
export INPUT_ROOT_ADDONS="${INPUT_ROOT_ADDONS:-None}"
export INPUT_BUILD_MODE="Full build (artifact only)"
if [[ "$mode" == validate ]]; then export INPUT_BUILD_MODE="Patch/config validation only"; fi
unset GITHUB_ACTIONS RUNNER_ENVIRONMENT RESOLVED_SOURCE_FILE PLANNED_ROOT_COMMIT PLANNED_NOMOUNT_COMMIT
unset MATRIX_KERNEL_BRANCHES MATRIX_ROOT_SOLUTIONS INPUT_BRANCH_MODE INPUT_ANDROID_BATCH_BUILD
unset SOURCE_PACK_DIR LOCAL_SOURCE_ROOT FETCH_SOURCE_OBJECTS_ONLY
root="${LOCAL_BUILD_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/oneplus-kernel}"
mkdir -p "$root"
cd "$root"
workspace="$(mktemp -d "$PWD/build.XXXXXXXX")"
cd "$workspace"
echo "Local build directory: $workspace"
export GITHUB_WORKSPACE="$workspace" GITHUB_STEP_SUMMARY="$workspace/summary.md"
export GITHUB_ENV="$workspace/build.env" GITHUB_OUTPUT="$workspace/outputs"
export GITHUB_RUN_ID=local GITHUB_RUN_ATTEMPT=1 RUNNER_OS=Linux RUNNER_TEMP="$workspace"
GITHUB_SHA="$(git -C "$scripts" rev-parse HEAD)"
export GITHUB_SHA
if [[ "$install" == 1 && "$mode" != plan ]]; then
  bash "$scripts/install-dependencies.sh" git jq python3 curl
fi
bash "$scripts/plan-build.sh"
BUILD_PLAN="$(sed -n 's/^matrix=//p' "$GITHUB_OUTPUT")"
export BUILD_PLAN
if ! jq -e '.include | length == 1' <<< "$BUILD_PLAN" >/dev/null; then
  echo "Local builds require a single branch and root. Use Actions for batches." >&2
  exit 2
fi
jq . <<< "$BUILD_PLAN" > plan.json
if [[ "$mode" == plan ]]; then cat plan.json; exit 0; fi

job_value() { jq -er ".include[0].$1" plan.json; }
export RESOLVED_SOURCE_FILE="$workspace/sources.env" INPUT_BRANCH_MODE=manual
jq -er '.include[0].lock | to_entries[] | "\(.key)=\(.value)"' plan.json > "$RESOLVED_SOURCE_FILE"
PERFORMANCE_PLAN="$(jq -ce '.include[0].performance' plan.json)"
export PERFORMANCE_PLAN
INPUT_KERNEL_BRANCH="$(job_value lock.KERNEL_BRANCH)"
INPUT_ROOT_SOLUTION="$(job_value root_solution)"
PLANNED_ROOT_COMMIT="$(job_value ksu_commit)"
PLANNED_NOMOUNT_COMMIT="$(job_value nomount_commit)"
export PLANNED_ROOT_COMMIT PLANNED_NOMOUNT_COMMIT
unset INPUT_SOURCE_COMMITS INPUT_OP12_A16_SOURCE_COMMITS INPUT_ROOT_ADDONS
load_step_env() {
  while IFS='=' read -r key value; do
    [[ "$key" =~ ^[A-Z][A-Z_0-9]*$ ]] || exit 1
    export "$key=$value"
  done < "$GITHUB_ENV"
}
bash "$scripts/resolve-profile.sh"
load_step_env
if [[ "$install" == 1 ]]; then bash "$scripts/install-build-dependencies.sh"; fi
bash "$scripts/set-build-metadata.sh"
load_step_env
bash "$scripts/prepare-build-inputs.sh"
bash "$scripts/compile-kernel.sh"
load_step_env
bash "$scripts/publish-diagnostics.sh"
if [[ "$mode" == full ]]; then
  bash "$scripts/make-anykernel-zip.sh"
  RELEASE_ARTIFACTS="$(jq -c '[.include[0] | {variant,name:"release-assets"}]' plan.json)"
  export RELEASE_ARTIFACTS
  python3 "$scripts/verify-release.py" .
  (cd release-assets && sha256sum --check SHA256SUMS)
  echo "Verified package: $workspace/release-assets"
fi
echo "Build summary: $GITHUB_STEP_SUMMARY"
