#!/usr/bin/env bash
#
# Pure build-profile mappings shared by the resolver and its offline tests.
# This file performs no network or filesystem mutation operations.
#
# Functions intentionally populate globals consumed by the sourcing script.
# shellcheck disable=SC2034

_PROFILE_DATA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.sh
. "${_PROFILE_DATA_LIB_DIR}/pins.sh"
PROFILES_JSON="${_PROFILE_DATA_LIB_DIR}/../config/profiles.json"

list_build_profiles() {
  jq -r '.profiles[].name' "$PROFILES_JSON"
}

resolve_build_profile() {
  local profile="$1"
  local resolved_tsv=""

  resolved_tsv="$(jq -r --arg name "$profile" '
    (.profiles[] | select(.name == $name)) as $p
    | (.socs[$p.soc]) as $s
    | (.sources[$p.kernel_source]) as $src
    | [
        ($p.profile_id // ""),
        ($p.soc // ""),
        ($p.target_name // ""),
        ($p.device_codenames // ""),
        ($p.device_names // ""),
        ($p.kernel_source // ""),
        ($p.source_layout // ""),
        ($p.kernel_repo_override // ""),
        ($p.required_kernel_branch // ""),
        ($p.recommended_kernel_branch // ""),
        ($p.modules_repo_override // ""),
        ($p.modules_branch_override // ""),
        ($p.kernel_make_flags // ""),
        ($s.upstream_soc // ""),
        ($s.platform_slug // ""),
        ($s.platform_name // ""),
        ($s.build_configs // ""),
        ($s.official_build_target // ""),
        ($s.official_gki_fragment // ""),
        ($src.name // ""),
        ($src.slug // "")
      ]
    | join("\u001f")
  ' "$PROFILES_JSON")"

  if [[ -z "$resolved_tsv" ]]; then
    echo "::error::Unknown build profile: $profile"
    return 1
  fi

  IFS=$'\x1f' read -r \
    PROFILE_ID SOC TARGET_NAME DEVICE_CODENAMES DEVICE_NAMES \
    KERNEL_SOURCE SOURCE_LAYOUT KERNEL_REPO_OVERRIDE \
    REQUIRED_KERNEL_BRANCH RECOMMENDED_KERNEL_BRANCH \
    MODULES_REPO_OVERRIDE MODULES_BRANCH_OVERRIDE KERNEL_MAKE_FLAGS \
    UPSTREAM_SOC PLATFORM_SLUG PLATFORM_NAME BUILD_CONFIGS \
    OFFICIAL_BUILD_TARGET OFFICIAL_GKI_FRAGMENT SOURCE_NAME SOURCE_SLUG \
    <<< "$resolved_tsv"
}

parse_ksu_capabilities() {
  local ksu_type="${1:-None}"

  ENABLE_SUSFS=0
  ENABLE_NOMOUNT=0
  ENABLE_ZEROMOUNT=0
  ENABLE_KPM=0
  KPM_ABI_VERSION=""

  case "$ksu_type" in
    None)
      ROOT_FLAVOR="none"
      ;;
    Official-KernelSU)
      ROOT_FLAVOR="official"
      ;;
    KernelSU-Next)
      ROOT_FLAVOR="ksun"
      ;;
    KernelSU-Next-with-susfs)
      ROOT_FLAVOR="ksun"
      ENABLE_SUSFS=1
      ;;
    KernelSU-Next-with-susfs-nomount)
      ROOT_FLAVOR="ksun"
      ENABLE_SUSFS=1
      ENABLE_NOMOUNT=1
      ;;
    KernelSU-Next-with-susfs-zeromount)
      ROOT_FLAVOR="ksun"
      ENABLE_SUSFS=1
      ENABLE_ZEROMOUNT=1
      ;;
    KowSU)
      ROOT_FLAVOR="kowsu"
      ;;
    FinaSU)
      ROOT_FLAVOR="finasu"
      ;;
    FinaSU-with-susfs)
      ROOT_FLAVOR="finasu"
      ENABLE_SUSFS=1
      ;;
    FinaSU-with-nomount)
      ROOT_FLAVOR="finasu"
      ENABLE_NOMOUNT=1
      ;;
    FinaSU-with-susfs-nomount)
      ROOT_FLAVOR="finasu"
      ENABLE_SUSFS=1
      ENABLE_NOMOUNT=1
      ;;
    SukiSU-Ultra-with-KPM)
      ROOT_FLAVOR="sukisu"
      ENABLE_KPM=1
      KPM_ABI_VERSION="2"
      ;;
    SukiSU-Ultra-with-susfs-KPM)
      ROOT_FLAVOR="sukisu"
      ENABLE_SUSFS=1
      ENABLE_KPM=1
      KPM_ABI_VERSION="2"
      ;;
    SukiSU-Ultra-with-susfs-nomount-KPM)
      ROOT_FLAVOR="sukisu"
      ENABLE_SUSFS=1
      ENABLE_NOMOUNT=1
      ENABLE_KPM=1
      KPM_ABI_VERSION="2"
      ;;
    SukiSU-Ultra-with-susfs-zeromount-KPM)
      ROOT_FLAVOR="sukisu"
      ENABLE_SUSFS=1
      ENABLE_ZEROMOUNT=1
      ENABLE_KPM=1
      KPM_ABI_VERSION="1"
      ;;
    BakaSU)
      ROOT_FLAVOR="bakasu"
      ;;
    BakaSU-with-susfs)
      ROOT_FLAVOR="bakasu"
      ENABLE_SUSFS=1
      ;;
    BakaSU-with-susfs-nomount)
      ROOT_FLAVOR="bakasu"
      ENABLE_SUSFS=1
      ENABLE_NOMOUNT=1
      ;;
    BakaSU-with-susfs-zeromount)
      ROOT_FLAVOR="bakasu"
      ENABLE_SUSFS=1
      ENABLE_ZEROMOUNT=1
      ;;
    *)
      echo "::error::Unsupported root type: $ksu_type" >&2
      return 1
      ;;
  esac
}

resolve_root_solution() {
  case "$1" in
    "No root changes") KSU_TYPE="None" ;;
    "Official KernelSU") KSU_TYPE="Official-KernelSU" ;;
    "KernelSU-Next") KSU_TYPE="KernelSU-Next" ;;
    "KernelSU-Next + SUSFS") KSU_TYPE="KernelSU-Next-with-susfs" ;;
    "KernelSU-Next + SUSFS + NoMount (experimental)") KSU_TYPE="KernelSU-Next-with-susfs-nomount" ;;
    "KernelSU-Next + SUSFS + ZeroMount (experimental)") KSU_TYPE="KernelSU-Next-with-susfs-zeromount" ;;
    "KowSU") KSU_TYPE="KowSU" ;;
    "FinaSU (experimental)") KSU_TYPE="FinaSU" ;;
    "FinaSU + SUSFS (experimental)") KSU_TYPE="FinaSU-with-susfs" ;;
    "FinaSU + NoMount (experimental)") KSU_TYPE="FinaSU-with-nomount" ;;
    "FinaSU + SUSFS + NoMount (experimental)") KSU_TYPE="FinaSU-with-susfs-nomount" ;;
    "SukiSU Ultra + KPM (experimental)") KSU_TYPE="SukiSU-Ultra-with-KPM" ;;
    "SukiSU Ultra + SUSFS + KPM (experimental)") KSU_TYPE="SukiSU-Ultra-with-susfs-KPM" ;;
    "SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)") KSU_TYPE="SukiSU-Ultra-with-susfs-zeromount-KPM" ;;
    "SukiSU Ultra + SUSFS + NoMount + KPM (experimental)") KSU_TYPE="SukiSU-Ultra-with-susfs-nomount-KPM" ;;
    # Keep existing workflow_dispatch clients working after the upstream rename.
    "BakaSU"|"ReSukiSU") KSU_TYPE="BakaSU" ;;
    "BakaSU + SUSFS"|"ReSukiSU + susfs") KSU_TYPE="BakaSU-with-susfs" ;;
    "BakaSU + SUSFS + ZeroMount (experimental)"|"ReSukiSU + SUSFS + ZeroMount (experimental)") KSU_TYPE="BakaSU-with-susfs-zeromount" ;;
    "BakaSU + SUSFS + NoMount (experimental)"|"ReSukiSU + SUSFS + NoMount (experimental)") KSU_TYPE="BakaSU-with-susfs-nomount" ;;
    *)
      echo "::error::Unsupported root solution: $1"
      return 1
      ;;
  esac
  parse_ksu_capabilities "$KSU_TYPE"
}

resolve_clang_version() {
  local choice="$1"
  local branch="$2"

  case "$choice" in
    "Recommended (auto-select based on branch)")
      case "$branch" in
        main|master|android-mainline*) CLANG_VERSION="clang-r596125" ;;
        lineage-24*|seventeen*|android17*|17.*) CLANG_VERSION="clang-r584948" ;;
        lineage-19.1*|oneplus/*_s_12.1*|oneplus/*_s_12.0*) CLANG_VERSION="clang-r416183b1" ;;
        lineage-20*|thirteen*|android13*|13.*|oneplus/*_t_13*|oneplus_*_t_13*) CLANG_VERSION="clang-r450784d" ;;
        lineage-21*|fourteen*|android14*|14.*|oneplus/*_u_14*|oneplus_*_u_14*) CLANG_VERSION="clang-r487747c" ;;
        lineage-22*|fifteen*|android15*|15.*|oneplus/*_v_15*|oneplus_*_v_15*) CLANG_VERSION="clang-r536225" ;;
        lineage-23.0*) CLANG_VERSION="clang-r547379" ;;
        16.0|lineage-23*|sixteen*|lunaris-16.2|android16*|16.*|oneplus/*_b_16*|oneplus_*_b_16*) CLANG_VERSION="clang-r563880c" ;;
        *)
          CLANG_VERSION="clang-r563880c"
          echo "::warning::Could not confidently infer clang for '$branch'; using $CLANG_VERSION."
          ;;
      esac
      ;;
    "clang-r596125 (Clang 22.0.2 / current AOSP mainline era)") CLANG_VERSION="clang-r596125" ;;
    "clang-r584948 (Android 17 / crDroid 13 era)") CLANG_VERSION="clang-r584948" ;;
    "clang-r563880c (Android 16 / LineageOS 23.2+ era)") CLANG_VERSION="clang-r563880c" ;;
    "clang-r547379 (Android 16 / LineageOS 23.0 era)") CLANG_VERSION="clang-r547379" ;;
    "clang-r536225 (Android 15 / LineageOS 22.2 era)") CLANG_VERSION="clang-r536225" ;;
    "clang-r487747c (Android 14 / LineageOS 21 era)") CLANG_VERSION="clang-r487747c" ;;
    "clang-r450784d (Android 13 / LineageOS 20 era)") CLANG_VERSION="clang-r450784d" ;;
    "clang-r416183b1 (Android 12 / LineageOS 19.1 era)") CLANG_VERSION="clang-r416183b1" ;;
    *)
      echo "::error::Unknown clang choice: $choice"
      return 1
      ;;
  esac
}

resolve_susfs_settings() {
  local soc="$1"
  local branch="$2"

  case "$soc" in
    sm7550)
      SUSFS_REF="gki-android14-5.15"
      ;;
    sm8450)
      SUSFS_REF="gki-android13-5.10"
      ;;
    sm8550)
      case "$branch" in
        lineage-20*|thirteen*|android13*|13.*|oneplus/*_t_13*|oneplus_*_t_13*)
          SUSFS_REF="gki-android13-5.15"
          ;;
        *)
          SUSFS_REF="gki-android14-5.15"
          ;;
      esac
      ;;
    sm8650)
      SUSFS_REF="gki-android14-6.1"
      ;;
    *)
      echo "::error::No susfs mapping is configured for platform $soc"
      return 1
      ;;
  esac

  SUSFS_PATCH_FILE="50_add_susfs_in_${SUSFS_REF}.patch"
}

su_session_compatible_susfs_commit() {
  local susfs_ref="$1"
  local commit="${SUSFS_SU_SESSION_V23_COMMITS[$susfs_ref]:-}"

  if [[ -z "$commit" ]]; then
    echo "::error::No su-session-compatible SUSFS commit is pinned for $susfs_ref" >&2
    return 1
  fi
  printf '%s\n' "$commit"
}

susfs_v24_commit() {
  local susfs_ref="$1"
  local commit="${SUSFS_V24_COMMITS[$susfs_ref]:-}"

  if [[ -z "$commit" ]]; then
    echo "::error::No SUSFS v2.4.0 revision is pinned for $susfs_ref" >&2
    return 1
  fi
  printf '%s\n' "$commit"
}

kernelsu_next_zeromount_susfs_commit() {
  local susfs_ref="$1"
  local commit="${SUSFS_KSUN_ZEROMOUNT_V23_COMMITS[$susfs_ref]:-}"

  if [[ -z "$commit" ]]; then
    echo "::error::No ZeroMount-compatible KernelSU-Next SUSFS revision for $susfs_ref" >&2
    return 1
  fi
  printf '%s\n' "$commit"
}

infer_android_versions() {
  local branch="$1"

  case "$branch" in
    lineage-24*|seventeen*|android17*|17.*) SUPPORTED_ANDROID_VERSIONS="17" ;;
    lineage-19.1*|oneplus/*_s_12*|oneplus_*_s_12*) SUPPORTED_ANDROID_VERSIONS="12" ;;
    lineage-20*|thirteen*|android13*|13.*|oneplus/*_t_13*|oneplus_*_t_13*) SUPPORTED_ANDROID_VERSIONS="13" ;;
    lineage-21*|fourteen*|android14*|14.*|oneplus/*_u_14*|oneplus_*_u_14*) SUPPORTED_ANDROID_VERSIONS="14" ;;
    lineage-22*|fifteen*|android15*|15.*|oneplus/*_v_15*|oneplus_*_v_15*) SUPPORTED_ANDROID_VERSIONS="15" ;;
    16.0|lineage-23*|sixteen*|lunaris-16.2|android16*|16.*|oneplus/*_b_16*|oneplus_*_b_16*) SUPPORTED_ANDROID_VERSIONS="16" ;;
    *) SUPPORTED_ANDROID_VERSIONS="" ;;
  esac
}
