#!/usr/bin/env bash
# Output variables are consumed by the calling scripts.
# shellcheck disable=SC2034
# Map a normalized root type to its repository, ref and optional fixed revision.

_ROOT_SOURCE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.sh
. "${_ROOT_SOURCE_LIB_DIR}/pins.sh"
if ! declare -F parse_ksu_capabilities >/dev/null 2>&1; then
  # shellcheck source=profile-data.sh
  . "${_ROOT_SOURCE_LIB_DIR}/profile-data.sh"
fi

root_source() {
  local key=""
  KSU_REPO=""
  KSU_REF=""
  KSU_COMMIT=""

  parse_ksu_capabilities "$1" || return 1
  case "$ROOT_FLAVOR" in
    none) return 0 ;;
    official) key="official_ksu" ;;
    ksun)
      if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
        key="ksu_next_zeromount"
      elif [[ "$ENABLE_SUSFS" == 1 ]]; then
        key="ksu_next_susfs"
      else
        key="ksu_next"
      fi
      ;;
    kowsu) key="kowsu" ;;
    finasu)
      KSU_REPO="$FINASU_PIN_REPO"
      KSU_REF="$FINASU_PIN_RELEASE"
      KSU_COMMIT="$FINASU_PIN_COMMIT"
      return 0
      ;;
    sukisu)
      if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
        key="sukisu_zeromount"
      elif [[ "$ENABLE_SUSFS" == 1 ]]; then
        key="sukisu_susfs"
      else
        key="sukisu_kpm"
      fi
      ;;
    bakasu)
      if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
        key="bakasu_zeromount"
      elif [[ "$ENABLE_SUSFS" == 1 ]]; then
        key="bakasu_susfs"
      else
        key="bakasu"
      fi
      ;;
    *)
      echo "::error::Unknown root type $1" >&2
      return 1
      ;;
  esac

  KSU_REPO="${ROOT_PIN_REPO[$key]}"
  KSU_REF="${ROOT_PIN_REF[$key]}"
  KSU_COMMIT="${ROOT_PIN_COMMIT[$key]}"
}

nomount_source() {
  NOMOUNT_REPO="$NOMOUNT_PIN_REPO"
  NOMOUNT_REF=""
  NOMOUNT_COMMIT=""

  parse_ksu_capabilities "$1" || return 1
  if [[ "$ENABLE_NOMOUNT" != 1 ]]; then
    return 0
  fi

  if [[ "$ROOT_FLAVOR" == finasu ]]; then
    NOMOUNT_REPO="$FINASU_PIN_REPO"
    NOMOUNT_REF="${FINASU_PIN_RELEASE}:userspace/nomount"
    NOMOUNT_COMMIT="$FINASU_PIN_COMMIT"
  else
    NOMOUNT_REF="$NOMOUNT_PIN_REF"
  fi
}

# Resolve static integration pins identically in the plan and the build.
# The caller loads finasu-release.sh and selects a root flavor first.
resolve_integration_pins() {
  SUSFS_REPO="$SUSFS_PIN_REPO"
  SUSFS_REF=""
  SUSFS_COMMIT=""
  SUSFS_PATCH_FILE=""
  SUSFS_MIN_VERSION=""
  if [[ "$ENABLE_SUSFS" == 1 ]]; then
    SUSFS_MIN_VERSION="2.3.0"
    resolve_susfs_settings "$1" "$2"
    case "${ROOT_FLAVOR}:${ENABLE_ZEROMOUNT}" in
      finasu:*)
        SUSFS_MIN_VERSION="2.4.0"
        SUSFS_COMMIT="$(finasu_susfs_commit "$SUSFS_REF")"
        ;;
      ksun:1)
        SUSFS_COMMIT="$(kernelsu_next_zeromount_susfs_commit "$SUSFS_REF")"
        ;;
      *:1)
        SUSFS_COMMIT="$(su_session_compatible_susfs_commit "$SUSFS_REF")"
        echo "::notice::Using su-session-compatible SUSFS v2.3.0 commit $SUSFS_COMMIT for $SUSFS_REF ($KSU_TYPE)."
        ;;
      ksun:0|sukisu:0|bakasu:0)
        SUSFS_MIN_VERSION="2.4.0"
        SUSFS_COMMIT="$(susfs_v24_commit "$SUSFS_REF")"
        ;;
    esac
    if [[ ! "$SUSFS_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
      echo "::error::Could not resolve susfs branch '$SUSFS_REF' to a commit."
      return 1
    fi
  fi

  ZEROMOUNT_REPO="$ZEROMOUNT_PIN_REPO"
  ZEROMOUNT_COMMIT=""
  ZEROMOUNT_GKI_TAG=""
  if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
    ZEROMOUNT_COMMIT="$ZEROMOUNT_PIN_COMMIT"
    ZEROMOUNT_GKI_TAG="${SUSFS_REF#gki-}"
    case "$ZEROMOUNT_GKI_TAG" in
      android13-5.10|android13-5.15|android14-5.15|android14-6.1) ;;
      *)
        echo "::error::No ZeroMount patch mapping exists for SUSFS target '$SUSFS_REF'."
        return 1
        ;;
    esac
  fi
}
