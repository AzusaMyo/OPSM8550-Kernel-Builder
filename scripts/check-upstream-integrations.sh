#!/usr/bin/env bash
# Smoke-test the integrations for one profile against the same upstream sources.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${INPUT_BUILD_PROFILE:?}"
: "${INPUT_ROOT_SOLUTIONS:?}"
: "${GITHUB_STEP_SUMMARY:?}"

work_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/upstream-integrations.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT
source_env="$work_dir/source.env"
source_dir="$work_dir/sources"
checkout_dir="$work_dir/checkout"
export INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)"
export INPUT_BUILD_MODE="Patch/config validation only"
export INPUT_BRANCH_MODE="Use the recommended branch automatically"
export INPUT_KERNEL_BRANCH=""

resolve_integration() {
  INPUT_ROOT_SOLUTION="$1" GITHUB_ENV="$2" GITHUB_OUTPUT="$2.outputs" \
    bash "$SCRIPT_DIR/resolve-profile.sh"
}

resolve_integration "No root changes" "$source_env"
while IFS='=' read -r name value; do
  export "$name=$value"
done < "$source_env"

mkdir "$source_dir"
(
  cd "$source_dir"
  FETCH_SOURCE_OBJECTS_ONLY=1 GITHUB_WORKSPACE="$source_dir" bash "$SCRIPT_DIR/clone-sources.sh"
)

export RESOLVED_SOURCE_FILE="$source_env"
export LOCAL_SOURCE_ROOT="$source_dir"
export INPUT_BRANCH_MODE="I want to select the branch myself"
export INPUT_KERNEL_BRANCH="$KERNEL_BRANCH"
export CCACHE_DIR="$work_dir/ccache"
export GITHUB_WORKSPACE="$checkout_dir"
export GITHUB_ENV="$work_dir/integration.env"
status=0
while IFS= read -r integration; do
  [[ -n "$integration" ]] || continue
  echo "::group::$integration"
  mkdir "$checkout_dir"
  : > "$GITHUB_ENV"
  if (
    resolve_integration "$integration" "$GITHUB_ENV" || exit 1
    while IFS='=' read -r name value; do
      export "$name=$value" || exit 1
    done < "$GITHUB_ENV"
    cd "$checkout_dir" || exit 1
    bash "$SCRIPT_DIR/clone-sources.sh" && bash "$SCRIPT_DIR/compile-kernel.sh"
  ); then
    printf '\n- %s: passed\n' "$integration" >> "$GITHUB_STEP_SUMMARY"
  else
    echo "::error::Smoke test failed for $INPUT_BUILD_PROFILE / $integration."
    printf '\n- %s: failed\n' "$integration" >> "$GITHUB_STEP_SUMMARY"
    status=1
  fi
  echo "::endgroup::"
  rm -rf "$checkout_dir"
done <<< "$INPUT_ROOT_SOLUTIONS"
exit "$status"
