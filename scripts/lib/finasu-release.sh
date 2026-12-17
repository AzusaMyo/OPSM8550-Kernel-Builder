#!/usr/bin/env bash
# Reviewed upstream release pair. Update scripts/config/pins.json and tests together.
# Variables are consumed by the scripts sourcing this metadata file.
# shellcheck disable=SC2034

# shellcheck source=pins.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pins.sh"

FINASU_RELEASE="$FINASU_PIN_RELEASE"
FINASU_COMMIT="$FINASU_PIN_COMMIT"
FINASU_NOMOUNT_API="$FINASU_PIN_NOMOUNT_API"
FINASU_MANAGER_APK="$FINASU_PIN_MANAGER_APK"
FINASU_MANAGER_URL="$FINASU_PIN_MANAGER_URL"
FINASU_MANAGER_APK_SHA256="$FINASU_PIN_MANAGER_APK_SHA256"
FINASU_MANAGER_CERT_SIZE="$FINASU_PIN_MANAGER_CERT_SIZE"
FINASU_MANAGER_CERT_SHA256="$FINASU_PIN_MANAGER_CERT_SHA256"

# These v2.4.0 snapshots match the pinned FinaSU command dispatcher.
finasu_susfs_commit() {
  local susfs_ref="$1"
  local commit="${FINASU_SUSFS_COMMITS[$susfs_ref]:-}"

  if [[ -z "$commit" ]]; then
    echo "::error::No FinaSU-compatible SUSFS revision for $susfs_ref" >&2
    return 1
  fi
  printf '%s\n' "$commit"
}
