#!/usr/bin/env bash
#
# Single-source loader for pinned upstream revisions, URLs, and checksums.
# Sourced, not executed.
# shellcheck disable=SC2034

if [[ -z "${_OPSM_PINS_LOADED:-}" ]]; then
  PINS_JSON="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../config/pins.json"

  declare -gA FINASU_SUSFS_COMMITS=()
  declare -gA FINASU_NOMOUNT_SHA256=()
  declare -gA SUSFS_V24_COMMITS=()
  declare -gA SUSFS_SU_SESSION_V23_COMMITS=()
  declare -gA SUSFS_KSUN_ZEROMOUNT_V23_COMMITS=()
  declare -gA ZEROMOUNT_PATCH_SHA256S=()
  declare -gA ROOT_PIN_REPO=()
  declare -gA ROOT_PIN_REF=()
  declare -gA ROOT_PIN_COMMIT=()
  declare -gA CLANG_PIN_URLS=()

  while IFS=$'\x1f' read -r _kind _k1 _k2 _v1 _v2 _v3; do
    case "$_kind" in
      scalar)
        printf -v "$_k1" '%s' "$_k2"
        ;;
      map)
        case "$_k1" in
          FINASU_SUSFS_COMMITS) FINASU_SUSFS_COMMITS["$_k2"]="$_v1" ;;
          FINASU_NOMOUNT_SHA256) FINASU_NOMOUNT_SHA256["$_k2"]="$_v1" ;;
          SUSFS_V24_COMMITS) SUSFS_V24_COMMITS["$_k2"]="$_v1" ;;
          SUSFS_SU_SESSION_V23_COMMITS) SUSFS_SU_SESSION_V23_COMMITS["$_k2"]="$_v1" ;;
          SUSFS_KSUN_ZEROMOUNT_V23_COMMITS) SUSFS_KSUN_ZEROMOUNT_V23_COMMITS["$_k2"]="$_v1" ;;
          ZEROMOUNT_PATCH_SHA256S) ZEROMOUNT_PATCH_SHA256S["$_k2"]="$_v1" ;;
          CLANG_PIN_URLS) CLANG_PIN_URLS["$_k2"]="$_v1" ;;
        esac
        ;;
      root)
        ROOT_PIN_REPO["$_k1"]="$_k2"
        ROOT_PIN_REF["$_k1"]="$_v1"
        ROOT_PIN_COMMIT["$_k1"]="$_v2"
        ;;
    esac
  done < <(jq -r '
    def row: join("\u001f");
    (["scalar", "ANYKERNEL_PIN_REPO", .anykernel.repo] | row),
    (["scalar", "ANYKERNEL_PIN_COMMIT", .anykernel.commit] | row),
    (["scalar", "MAGISK_PIN_VERSION", .magisk.version] | row),
    (["scalar", "MAGISK_PIN_APK_URL", .magisk.apk_url] | row),
    (["scalar", "MAGISK_PIN_APK_SHA256", .magisk.apk_sha256] | row),
    (["scalar", "MAGISK_PIN_MAGISKBOOT_ARM64_SHA256", .magisk.magiskboot_arm64_sha256] | row),
    (["scalar", "MAGISK_PIN_BUSYBOX_ARM64_SHA256", .magisk.busybox_arm64_sha256] | row),
    (["scalar", "KPM_PIN_REPO", .kpm.repo] | row),
    (["scalar", "KPM_LEGACY_PATCH_VERSION", .kpm.legacy.patch_version] | row),
    (["scalar", "KPM_LEGACY_TOOLS_RELEASE", .kpm.legacy.tools_release] | row),
    (["scalar", "KPM_LEGACY_TOOLS_SHA256", .kpm.legacy.tools_sha256] | row),
    (["scalar", "KPM_LEGACY_PAYLOAD_COMMIT", .kpm.legacy.payload_commit] | row),
    (["scalar", "KPM_LEGACY_PAYLOAD_SHA256", .kpm.legacy.payload_sha256] | row),
    (["scalar", "KPM_ABI2_PATCH_VERSION", .kpm.abi2.patch_version] | row),
    (["scalar", "KPM_ABI2_TOOLS_RELEASE", .kpm.abi2.tools_release] | row),
    (["scalar", "KPM_ABI2_TOOLS_SHA256", .kpm.abi2.tools_sha256] | row),
    (["scalar", "KPM_ABI2_PAYLOAD_COMMIT", .kpm.abi2.payload_commit] | row),
    (["scalar", "KPM_ABI2_PAYLOAD_SHA256", .kpm.abi2.payload_sha256] | row),
    (["scalar", "FINASU_PIN_REPO", .finasu.repo] | row),
    (["scalar", "FINASU_PIN_RELEASE", .finasu.release] | row),
    (["scalar", "FINASU_PIN_COMMIT", .finasu.commit] | row),
    (["scalar", "FINASU_PIN_NOMOUNT_API", .finasu.nomount_api] | row),
    (["scalar", "FINASU_PIN_MANAGER_APK", .finasu.manager_apk] | row),
    (["scalar", "FINASU_PIN_MANAGER_URL", .finasu.manager_url] | row),
    (["scalar", "FINASU_PIN_MANAGER_APK_SHA256", .finasu.manager_apk_sha256] | row),
    (["scalar", "FINASU_PIN_MANAGER_CERT_SIZE", .finasu.manager_cert_size] | row),
    (["scalar", "FINASU_PIN_MANAGER_CERT_SHA256", .finasu.manager_cert_sha256] | row),
    (["scalar", "SUSFS_PIN_REPO", .susfs.repo] | row),
    (["scalar", "NOMOUNT_PIN_REPO", .nomount.repo] | row),
    (["scalar", "NOMOUNT_PIN_REF", .nomount.ref] | row),
    (["scalar", "ZEROMOUNT_PIN_REPO", .zeromount.repo] | row),
    (["scalar", "ZEROMOUNT_PIN_COMMIT", .zeromount.commit] | row),
    (.finasu.susfs_commits | to_entries[] | ["map", "FINASU_SUSFS_COMMITS", .key, .value] | row),
    (.finasu.vendored_nomount_sha256 | to_entries[] | ["map", "FINASU_NOMOUNT_SHA256", .key, .value] | row),
    (.susfs.v24_commits | to_entries[] | ["map", "SUSFS_V24_COMMITS", .key, .value] | row),
    (.susfs.su_session_v23_commits | to_entries[] | ["map", "SUSFS_SU_SESSION_V23_COMMITS", .key, .value] | row),
    (.susfs.ksun_zeromount_v23_commits | to_entries[] | ["map", "SUSFS_KSUN_ZEROMOUNT_V23_COMMITS", .key, .value] | row),
    (.zeromount.patch_sha256 | to_entries[] | ["map", "ZEROMOUNT_PATCH_SHA256S", .key, .value] | row),
    (.clang | to_entries[] | ["map", "CLANG_PIN_URLS", .key, .value] | row),
    (.roots | to_entries[] | ["root", .key, .value.repo, .value.ref, .value.commit] | row)
  ' "$PINS_JSON")

  _OPSM_PINS_LOADED=1
fi

packaging_tools_cache_key() {
  local sum
  sum="$(printf '%s\n' \
    "$MAGISK_PIN_VERSION" \
    "$MAGISK_PIN_APK_URL" \
    "$MAGISK_PIN_APK_SHA256" \
    "$MAGISK_PIN_MAGISKBOOT_ARM64_SHA256" \
    "$MAGISK_PIN_BUSYBOX_ARM64_SHA256" \
    "$KPM_PIN_REPO" \
    "$KPM_LEGACY_PATCH_VERSION" \
    "$KPM_LEGACY_TOOLS_RELEASE" \
    "$KPM_LEGACY_TOOLS_SHA256" \
    "$KPM_LEGACY_PAYLOAD_SHA256" \
    "$KPM_ABI2_PATCH_VERSION" \
    "$KPM_ABI2_TOOLS_RELEASE" \
    "$KPM_ABI2_TOOLS_SHA256" \
    "$KPM_ABI2_PAYLOAD_COMMIT" \
    "$KPM_ABI2_PAYLOAD_SHA256" | sha256sum)"
  printf '%s\n' "${sum:0:16}"
}

clang_pin_url_hash() {
  local version="$1"
  local url="${CLANG_PIN_URLS[$version]:-}"
  local sum
  [[ -n "$url" ]] || {
    echo "::error::Unsupported clang version: $version" >&2
    return 1
  }
  sum="$(printf '%s\n' "$url" | sha256sum)"
  printf '%s\n' "${sum:0:16}"
}
