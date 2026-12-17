#!/usr/bin/env bash
# Backport manager-facing interfaces without replacing the tested SUSFS hooks.

_KSU_UAPI_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.sh
. "${_KSU_UAPI_LIB_DIR}/pins.sh"
if ! declare -F parse_ksu_capabilities >/dev/null 2>&1; then
  # shellcheck source=profile-data.sh
  . "${_KSU_UAPI_LIB_DIR}/profile-data.sh"
fi

apply_ksu_uapi_backports() {
  local patch_name expected_commit expected_uapi patch_file
  local repo_dir="${KSU_REPO_DIR:-}"
  local uapi_header dispatch_file

  parse_ksu_capabilities "${KSU_TYPE:-None}" || return 1

  if [[ "$ENABLE_ZEROMOUNT" == 1 && "$ENABLE_SUSFS" == 1 ]]; then
    case "$ROOT_FLAVOR" in
      bakasu)
        patch_name=bakasu-susfs-uapi5.patch
        expected_commit="${ROOT_PIN_COMMIT[bakasu_zeromount]}"
        expected_uapi=5
        ;;
      sukisu)
        patch_name=sukisu-susfs-uapi6.patch
        expected_commit="${ROOT_PIN_COMMIT[sukisu_zeromount]}"
        expected_uapi=6
        ;;
      *)
        return 0
        ;;
    esac
  elif [[ "$ROOT_FLAVOR" == bakasu || "$ROOT_FLAVOR" == ksun || "$ROOT_FLAVOR" == sukisu ]] && \
       [[ "$ENABLE_SUSFS" == 1 || "$ENABLE_KPM" == 1 ]]; then
    uapi_header="$repo_dir/uapi/supercall.h"
    [[ -f "$uapi_header" ]] || uapi_header="$repo_dir/kernel/include/uapi/supercall.h"
    if ! grep -Eq '^#define KERNEL_SU_UAPI_VERSION 6$|KERNEL_SU_UAPI_VERSION = 6;' "$uapi_header"; then
      echo "::error::$KSU_TYPE does not expose the expected native manager UAPI 6."
      return 1
    fi
    KSU_UAPI_VERSION=6
    KSU_UAPI_PATCH_SHA256=""
    export KSU_UAPI_VERSION KSU_UAPI_PATCH_SHA256
    if [[ -n "${GITHUB_ENV:-}" ]]; then
      printf 'KSU_UAPI_VERSION=%s\nKSU_UAPI_PATCH_SHA256=\n' "$KSU_UAPI_VERSION" >> "$GITHUB_ENV"
    fi
    return 0
  else
    return 0
  fi

  if [[ -z "$repo_dir" || "$(git -C "$repo_dir" rev-parse HEAD)" != "$expected_commit" ]]; then
    echo "::error::UAPI backport requires the tested $KSU_TYPE driver at $expected_commit."
    return 1
  fi
  patch_file="${_KSU_UAPI_LIB_DIR}/../patches/$patch_name"
  if git -C "$repo_dir" apply --reverse --check "$patch_file" 2>/dev/null; then
    echo "[+] $patch_name is already applied."
  else
    git -C "$repo_dir" apply --check "$patch_file" || return 1
    git -C "$repo_dir" apply "$patch_file" || return 1
  fi

  uapi_header="$repo_dir/uapi/supercall.h"
  dispatch_file="$repo_dir/kernel/supercall/dispatch.c"
  grep -Eq "KERNEL_SU_UAPI_VERSION = ${expected_uapi};" "$uapi_header" || return 1
  grep -Fq 'case EVENT_SERVICES:' "$dispatch_file" || return 1
  if [[ "$expected_uapi" == 6 ]]; then
    grep -Fq '.handler = do_extension,' "$dispatch_file" || return 1
    grep -Fq "_IOC(_IOC_READ | _IOC_WRITE, 'K', 300, sizeof(struct ksu_extension_cmd))" "$uapi_header" || return 1
    grep -Fq '.handler = do_lookup_symbols,' "$dispatch_file" || return 1
    grep -Fq 'int __nocfi ksu_lookup_kernel_symbols(' "$repo_dir/kernel/infra/symbol_resolver.c" || return 1
    grep -Fq '"/metadata/vold/ksu/modules.rc"' "$repo_dir/kernel/runtime/ksud_integration.c" || return 1
    if grep -Eq 'cmd.flags[[:space:]]*\|=[[:space:]]*KSU_GET_INFO_FLAG_PREINIT' "$dispatch_file"; then
      echo '::error::The SUSFS UAPI backport must not advertise an unavailable preinit runner.'
      return 1
    fi
  fi
  KSU_UAPI_VERSION="$expected_uapi"
  KSU_UAPI_PATCH_SHA256="$(sha256sum "$patch_file" | awk '{print $1}')"
  export KSU_UAPI_VERSION KSU_UAPI_PATCH_SHA256
  if [[ -n "${GITHUB_ENV:-}" ]]; then
    printf 'KSU_UAPI_VERSION=%s\nKSU_UAPI_PATCH_SHA256=%s\n' \
      "$KSU_UAPI_VERSION" "$KSU_UAPI_PATCH_SHA256" >> "$GITHUB_ENV"
  fi
  echo "[+] $KSU_TYPE supports manager UAPI $KSU_UAPI_VERSION ($patch_name)."
}
