#!/usr/bin/env bash
#
# Resolve every supported profile against live upstreams without cloning/building.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/profile-data.sh
. "${SCRIPT_DIR}/lib/profile-data.sh"
# shellcheck source=lib/git-helpers.sh
. "${SCRIPT_DIR}/lib/git-helpers.sh"

TMP_DIR="$(mktemp -d)"
LOCAL_SUMMARY=""
if [[ -z "${GITHUB_STEP_SUMMARY:-}" ]]; then
  LOCAL_SUMMARY="$(mktemp)"
  GITHUB_STEP_SUMMARY="$LOCAL_SUMMARY"
fi

cleanup() {
  rm -rf "$TMP_DIR"
  [[ -z "$LOCAL_SUMMARY" ]] || rm -f "$LOCAL_SUMMARY"
}
trap cleanup EXIT
STATUS=0
PROFILES=()
mapfile -t PROFILES < <(list_build_profiles)
PROFILE_COUNT="${#PROFILES[@]}"
MAX_JOBS="${CHECK_UPSTREAMS_JOBS:-6}"

SHARED_NOMOUNT_COMMIT=""
if SHARED_NOMOUNT_COMMIT="$(git_resolve_branch_commit "$NOMOUNT_PIN_REPO" "$NOMOUNT_PIN_REF" 2>/dev/null)"; then
  echo "[*] Resolved shared NoMount ${NOMOUNT_PIN_REF}: ${SHARED_NOMOUNT_COMMIT:0:12}"
else
  SHARED_NOMOUNT_COMMIT=""
fi

{
  echo "### Upstream resolution"
  echo
  echo "| Profile | Kernel branch | Modules branch | Kernel | Modules | SUSFS | NoMount | Result |"
  echo "| --- | --- | --- | --- | --- | --- | --- | --- |"
} >> "$GITHUB_STEP_SUMMARY"

resolve_one_profile() {
  local index="$1"
  local profile="$2"
  local env_file="${TMP_DIR}/env-${index}"
  local output_file="${TMP_DIR}/output-${index}"
  local resolver_summary="${TMP_DIR}/summary-${index}"
  local log_file="${TMP_DIR}/log-${index}"
  local status_file="${TMP_DIR}/status-${index}"

  : > "$env_file"
  : > "$output_file"
  : > "$resolver_summary"

  if (
    if [[ -n "$SHARED_NOMOUNT_COMMIT" ]]; then
      export PLANNED_NOMOUNT_COMMIT="$SHARED_NOMOUNT_COMMIT"
    fi
    INPUT_BUILD_PROFILE="$profile" \
      INPUT_BRANCH_MODE="Use the recommended branch automatically" \
      INPUT_KERNEL_BRANCH="" \
      INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)" \
      INPUT_ROOT_SOLUTION="SukiSU Ultra + SUSFS + NoMount + KPM (experimental)" \
      INPUT_BUILD_MODE="Patch/config validation only" \
      GITHUB_ENV="$env_file" \
      GITHUB_OUTPUT="$output_file" \
      GITHUB_STEP_SUMMARY="$resolver_summary" \
      bash "${SCRIPT_DIR}/resolve-profile.sh"
  ) > "$log_file" 2>&1; then
    echo 0 > "$status_file"
  else
    echo 1 > "$status_file"
  fi
}

active_pids=()
for idx in "${!PROFILES[@]}"; do
  count=$((idx + 1))
  resolve_one_profile "$count" "${PROFILES[$idx]}" &
  active_pids+=("$!")
  if (( ${#active_pids[@]} >= MAX_JOBS )); then
    wait "${active_pids[0]}" || true
    active_pids=("${active_pids[@]:1}")
  fi
done
for pid in "${active_pids[@]}"; do
  wait "$pid" || true
done

for idx in "${!PROFILES[@]}"; do
  count=$((idx + 1))
  profile="${PROFILES[$idx]}"
  output_file="${TMP_DIR}/output-${count}"
  log_file="${TMP_DIR}/log-${count}"
  status_file="${TMP_DIR}/status-${count}"

  echo "[${count}/${PROFILE_COUNT}] Resolving ${profile}"
  cat "$log_file"
  if [[ "$(cat "$status_file")" == 0 ]]; then
    profile_id="$(awk -F= '$1 == "profile_id" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    branch="$(awk -F= '$1 == "kernel_branch" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    modules_branch="$(awk -F= '$1 == "modules_branch" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    kernel_commit="$(awk -F= '$1 == "kernel_commit" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    modules_commit="$(awk -F= '$1 == "modules_commit" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    susfs_commit="$(awk -F= '$1 == "susfs_commit" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    nomount_commit="$(awk -F= '$1 == "nomount_commit" {print substr($0, index($0, "=") + 1)}' "$output_file")"
    echo "| ${profile_id} | ${branch} | ${modules_branch} | \`${kernel_commit:0:12}\` | \`${modules_commit:0:12}\` | \`${susfs_commit:0:12}\` | \`${nomount_commit:0:12}\` | pass |" \
      >> "$GITHUB_STEP_SUMMARY"
  else
    safe_profile="${profile//|/\\|}"
    echo "| ${safe_profile} | - | - | - | - | - | - | **failed** |" >> "$GITHUB_STEP_SUMMARY"
    STATUS=1
  fi
done

if [[ "$STATUS" -ne 0 ]]; then
  echo "::error::One or more upstream profiles failed to resolve."
fi
if [[ "$STATUS" == 0 && -n "${UPSTREAM_SNAPSHOT:-}" ]]; then
  python3 "$SCRIPT_DIR/upstream-report.py" "$TMP_DIR" "${PREVIOUS_SNAPSHOT:?}" "$UPSTREAM_SNAPSHOT" >> "$GITHUB_STEP_SUMMARY"
fi
if [[ -n "$LOCAL_SUMMARY" ]]; then
  cat "$LOCAL_SUMMARY"
fi
exit "$STATUS"
