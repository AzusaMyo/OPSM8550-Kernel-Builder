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
        ($p.device_names // ($p.device_names_by_codename | join(" "))),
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

# Index the menu and legacy aliases once. Capability checks run repeatedly
# during integration, configuration, verification and packaging.
declare -gA ROOT_TYPES=() ROOT_CAPABILITIES=()
while IFS=$'\x1f' read -r _name _alias _type _flags; do
  ROOT_TYPES["$_name"]="$_type"
  if [[ -n "$_alias" ]]; then
    ROOT_TYPES["$_alias"]="$_type"
  fi
  ROOT_CAPABILITIES["$_type"]="$_flags"
done < <(jq -r '
  def flag: if . then 1 else 0 end;
  .root_solutions[] |
  [.name, (.alias // ""), .type, .flavor, (.susfs|flag), (.nomount|flag),
   (.zeromount|flag), (.kpm_abi|flag), (.kpm_abi // "")] | join("\u001f")
' "$PROFILES_JSON")

parse_ksu_capabilities() {
  local ksu_type="${1:-None}"
  if [[ -z "${ROOT_CAPABILITIES[$ksu_type]:-}" ]]; then
    echo "::error::Unsupported root type: $ksu_type" >&2
    return 1
  fi
  IFS=$'\x1f' read -r ROOT_FLAVOR ENABLE_SUSFS ENABLE_NOMOUNT ENABLE_ZEROMOUNT \
    ENABLE_KPM KPM_ABI_VERSION <<< "${ROOT_CAPABILITIES[$ksu_type]}"
}

resolve_root_solution() {
  if [[ -z "$1" || -z "${ROOT_TYPES[$1]:-}" ]]; then
    echo "::error::Unsupported root solution: $1"
    return 1
  fi
  KSU_TYPE="${ROOT_TYPES[$1]}"
  parse_ksu_capabilities "$KSU_TYPE"
}

expand_root_selection() {
  local solution="${1:-}"
  local addons="${2:-None}"
  [[ -n "$addons" ]] || addons="None"

  if [[ -z "$solution" ]]; then
    echo "::error::Root solution is required." >&2
    return 1
  fi

  case "$addons" in
    "None"|"SUSFS"|"SUSFS + NoMount (experimental)"|"SUSFS + ZeroMount (experimental)"|"NoMount only (FinaSU experimental)") ;;
    *)
      echo "::error::Unsupported root add-on: $addons" >&2
      return 1
      ;;
  esac

  case "$solution" in
    "Build all 3 featured SUSFS variants (batch)")
      if [[ "$addons" != "None" ]]; then
        echo "::error::Legacy batch preset '$solution' cannot be combined with add-on '$addons'. Select 'None'." >&2
        return 1
      fi
      printf '%s\n' '["SukiSU Nova + SUSFS + NoMount + KPM (experimental)","BakaSU + SUSFS + NoMount (experimental)","KernelSU-Next + SUSFS + NoMount (experimental)"]'
      return 0
      ;;
    "Build all 3 ZeroMount variants (batch)")
      if [[ "$addons" != "None" ]]; then
        echo "::error::Legacy batch preset '$solution' cannot be combined with add-on '$addons'. Select 'None'." >&2
        return 1
      fi
      printf '%s\n' '["SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)","BakaSU + SUSFS + ZeroMount (experimental)","KernelSU-Next + SUSFS + ZeroMount (experimental)"]'
      return 0
      ;;
    "Batch (SukiSU + BakaSU + KernelSU-Next)")
      case "$addons" in
        "None")
          printf '%s\n' '["SukiSU Nova + KPM (experimental)","BakaSU","KernelSU-Next"]'
          ;;
        "SUSFS")
          printf '%s\n' '["SukiSU Nova + SUSFS + KPM (experimental)","BakaSU + SUSFS","KernelSU-Next + SUSFS"]'
          ;;
        "SUSFS + NoMount (experimental)")
          printf '%s\n' '["SukiSU Nova + SUSFS + NoMount + KPM (experimental)","BakaSU + SUSFS + NoMount (experimental)","KernelSU-Next + SUSFS + NoMount (experimental)"]'
          ;;
        "SUSFS + ZeroMount (experimental)")
          printf '%s\n' '["SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)","BakaSU + SUSFS + ZeroMount (experimental)","KernelSU-Next + SUSFS + ZeroMount (experimental)"]'
          ;;
        "NoMount only (FinaSU experimental)")
          echo "::error::'NoMount only (FinaSU experimental)' is only supported by FinaSU. Select 'SUSFS + NoMount (experimental)' for the 3-variant batch." >&2
          return 1
          ;;
      esac
      return 0
      ;;
    "No root changes")
      if [[ "$addons" != "None" ]]; then
        echo "::error::Add-on '$addons' requires a compatible root solution (KernelSU-Next, BakaSU, SukiSU, FinaSU, or Batch). Select 'None' for 'No root changes'." >&2
        return 1
      fi
      jq -cn --arg root "$solution" '[$root]'
      return 0
      ;;
    "Official KernelSU"|"KowSU")
      if [[ "$addons" != "None" ]]; then
        echo "::error::$solution does not support SUSFS, NoMount, or ZeroMount add-ons. Select 'None'." >&2
        return 1
      fi
      jq -cn --arg root "$solution" '[$root]'
      return 0
      ;;
    "KernelSU-Next")
      case "$addons" in
        "None") jq -cn '["KernelSU-Next"]' ;;
        "SUSFS") jq -cn '["KernelSU-Next + SUSFS"]' ;;
        "SUSFS + NoMount (experimental)") jq -cn '["KernelSU-Next + SUSFS + NoMount (experimental)"]' ;;
        "SUSFS + ZeroMount (experimental)") jq -cn '["KernelSU-Next + SUSFS + ZeroMount (experimental)"]' ;;
        "NoMount only (FinaSU experimental)")
          echo "::error::'NoMount only (FinaSU experimental)' is only supported by FinaSU. Use 'SUSFS + NoMount (experimental)' for KernelSU-Next." >&2
          return 1
          ;;
      esac
      return 0
      ;;
    "BakaSU")
      case "$addons" in
        "None") jq -cn '["BakaSU"]' ;;
        "SUSFS") jq -cn '["BakaSU + SUSFS"]' ;;
        "SUSFS + NoMount (experimental)") jq -cn '["BakaSU + SUSFS + NoMount (experimental)"]' ;;
        "SUSFS + ZeroMount (experimental)") jq -cn '["BakaSU + SUSFS + ZeroMount (experimental)"]' ;;
        "NoMount only (FinaSU experimental)")
          echo "::error::'NoMount only (FinaSU experimental)' is only supported by FinaSU. Use 'SUSFS + NoMount (experimental)' for BakaSU." >&2
          return 1
          ;;
      esac
      return 0
      ;;
    "SukiSU + KPM (experimental)")
      case "$addons" in
        "None") jq -cn '["SukiSU Nova + KPM (experimental)"]' ;;
        "SUSFS") jq -cn '["SukiSU Nova + SUSFS + KPM (experimental)"]' ;;
        "SUSFS + NoMount (experimental)") jq -cn '["SukiSU Nova + SUSFS + NoMount + KPM (experimental)"]' ;;
        "SUSFS + ZeroMount (experimental)") jq -cn '["SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)"]' ;;
        "NoMount only (FinaSU experimental)")
          echo "::error::'NoMount only (FinaSU experimental)' is only supported by FinaSU. Use 'SUSFS + NoMount (experimental)' for SukiSU." >&2
          return 1
          ;;
      esac
      return 0
      ;;
    "FinaSU (experimental)")
      case "$addons" in
        "None") jq -cn '["FinaSU (experimental)"]' ;;
        "SUSFS") jq -cn '["FinaSU + SUSFS (experimental)"]' ;;
        "NoMount only (FinaSU experimental)") jq -cn '["FinaSU + NoMount (experimental)"]' ;;
        "SUSFS + NoMount (experimental)") jq -cn '["FinaSU + SUSFS + NoMount (experimental)"]' ;;
        "SUSFS + ZeroMount (experimental)")
          echo "::error::FinaSU does not support ZeroMount. Choose 'None', 'SUSFS', 'NoMount only (FinaSU experimental)', or 'SUSFS + NoMount (experimental)'." >&2
          return 1
          ;;
      esac
      return 0
      ;;
  esac

  if [[ -n "${ROOT_TYPES[$solution]:-}" ]]; then
    if [[ "$addons" != "None" ]]; then
      echo "::error::Preset '$solution' already encodes its add-ons and cannot be combined with '$addons'. Select 'None' or choose the base root engine." >&2
      return 1
    fi
    jq -cn --arg root "$solution" '[$root]'
    return 0
  fi

  echo "::error::Unsupported root solution: $solution" >&2
  return 1
}

resolve_clang_version() {
  local choice="$1"
  local branch="$2"

  case "$choice" in
    "Recommended (auto-select based on branch)")
      case "$branch" in
        main|master|android-mainline*|rr-17.0) CLANG_VERSION="clang-r596125" ;;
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
  local branch="$1" version
  SUPPORTED_ANDROID_VERSIONS=""
  # Recognize complete ROM branches. A GKI base like android14-6.1
  # does not identify the Android version running on the device.
  if [[ "$branch" =~ ^lineage-(19[.]1|2[0-4]([.][0-9]+)?)$ ]]; then
    version="${BASH_REMATCH[1]}"
    SUPPORTED_ANDROID_VERSIONS="$((${version%%.*} - 7))"
  elif [[ "$branch" =~ ^(1[2-7])[.][0-9]+$ || "$branch" =~ ^android(1[2-7])(-qpr[0-9]+)?$ ]]; then
    SUPPORTED_ANDROID_VERSIONS="${BASH_REMATCH[1]}"
  elif [[ "$branch" =~ ^(thirteen|fourteen|fifteen|sixteen|seventeen)(-qpr[0-9]+)?$ ]]; then
    case "${BASH_REMATCH[1]}" in
      thirteen) SUPPORTED_ANDROID_VERSIONS=13 ;;
      fourteen) SUPPORTED_ANDROID_VERSIONS=14 ;;
      fifteen) SUPPORTED_ANDROID_VERSIONS=15 ;;
      sixteen) SUPPORTED_ANDROID_VERSIONS=16 ;;
      seventeen) SUPPORTED_ANDROID_VERSIONS=17 ;;
    esac
  elif [[ "$branch" == rr-17.0 ]]; then
    SUPPORTED_ANDROID_VERSIONS=17
  elif [[ "$branch" == lunaris-16.2 ]]; then
    SUPPORTED_ANDROID_VERSIONS=16
  elif [[ "$branch" =~ ^oneplus[/_]sm[0-9]+_(s_12|t_13|u_14|v_15|b_16)([.][0-9]+){0,2}_oneplus_?[[:alnum:]_]+$ ]]; then
    SUPPORTED_ANDROID_VERSIONS="${BASH_REMATCH[1]#*_}"
  fi
}
