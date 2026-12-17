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
