#!/usr/bin/env bash
#
# Resolve workflow inputs into an exact, reproducible build profile.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/profile-data.sh
. "${SCRIPT_DIR}/lib/profile-data.sh"
# shellcheck source=lib/rom-releases.sh
. "${SCRIPT_DIR}/lib/rom-releases.sh"
# shellcheck source=lib/git-helpers.sh
. "${SCRIPT_DIR}/lib/git-helpers.sh"
# shellcheck source=lib/finasu-release.sh
. "${SCRIPT_DIR}/lib/finasu-release.sh"

: "${INPUT_BUILD_PROFILE:?}"
: "${INPUT_CLANG_CHOICE:?}"
: "${INPUT_ROOT_SOLUTION:?}"
: "${INPUT_BUILD_MODE:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_OUTPUT:?}"
: "${GITHUB_STEP_SUMMARY:?}"

INPUT_BRANCH_MODE="${INPUT_BRANCH_MODE:-}"
INPUT_KERNEL_BRANCH="${INPUT_KERNEL_BRANCH:-}"
INPUT_ROOT_ADDONS="${INPUT_ROOT_ADDONS:-}"
INPUT_ROM_GKI_MODULE_COMPAT="${INPUT_ROM_GKI_MODULE_COMPAT:-Strict GKI module checks (default)}"

if [[ -z "$INPUT_BRANCH_MODE" ]]; then
  case "$INPUT_KERNEL_BRANCH" in
    ""|"Auto (recommended)"|"Use the recommended branch automatically")
      INPUT_BRANCH_MODE="Use the recommended branch automatically"
      ;;
    "Android 16 + 17 (crDroid batch)"|"Build Android 16 + 17 (crDroid batch)")
      INPUT_BRANCH_MODE="$INPUT_KERNEL_BRANCH"
      ;;
    *)
      INPUT_BRANCH_MODE="manual"
      ;;
  esac
elif [[ "$INPUT_BRANCH_MODE" == "Auto (recommended)" ]]; then
  INPUT_BRANCH_MODE="Use the recommended branch automatically"
fi

if [[ -n "$INPUT_ROOT_ADDONS" || "$INPUT_ROOT_SOLUTION" == "SukiSU + KPM (experimental)" || "$INPUT_ROOT_SOLUTION" == "Batch (SukiSU + BakaSU + KernelSU-Next)" ]]; then
  expanded_roots="$(expand_root_selection "$INPUT_ROOT_SOLUTION" "${INPUT_ROOT_ADDONS:-None}")"
  if [[ "$(jq -er 'length' <<< "$expanded_roots")" != 1 ]]; then
    echo '::error::Batch root presets must be expanded by the workflow plan step.'
    exit 1
  fi
  INPUT_ROOT_SOLUTION="$(jq -er '.[0]' <<< "$expanded_roots")"
fi

resolve_build_profile "$INPUT_BUILD_PROFILE"
resolve_root_solution "$INPUT_ROOT_SOLUTION"
ANDROID_BATCH_BUILD="${INPUT_ANDROID_BATCH_BUILD:-0}"
if [[ "$INPUT_BRANCH_MODE" == 'Build Android 16 + 17 (crDroid batch)' ||
      "$INPUT_BRANCH_MODE" == 'Android 16 + 17 (crDroid batch)' ]]; then
  echo '::error::Android batch mode must be expanded into 16.0/17.0 jobs by the workflow matrix.'
  exit 1
fi
case "$ANDROID_BATCH_BUILD" in
  0) ;;
  1)
    if [[ "$KERNEL_SOURCE" != crdroidandroid || ( "$INPUT_KERNEL_BRANCH" != 16.0 && "$INPUT_KERNEL_BRANCH" != 17.0 ) ||
          ( "$INPUT_BRANCH_MODE" != 'I want to select the branch myself' && "$INPUT_BRANCH_MODE" != manual ) ]]; then
      echo '::error::Android 16 + 17 batch builds require a crDroid profile with explicit 16.0/17.0 branches.'
      exit 1
    fi
    ;;
  *) echo "::error::Invalid Android batch flag: $ANDROID_BATCH_BUILD"; exit 1 ;;
esac

case "$INPUT_ROM_GKI_MODULE_COMPAT" in
  "Strict GKI module checks (default)") ROM_GKI_MODULE_COMPAT=0 ;;
  "Use existing ROM system_dlkm modules (experimental)")
    if [[ "$PROFILE_ID" != sm8650-oneplus12-crdroid ]]; then
      echo "::error::ROM GKI module compatibility mode is currently validated only for the OnePlus 12 crDroid profile."
      exit 1
    fi
    ROM_GKI_MODULE_COMPAT=1
    ;;
  *)
    echo "::error::Unknown ROM GKI module compatibility mode: $INPUT_ROM_GKI_MODULE_COMPAT"
    exit 1
    ;;
esac

case "$INPUT_BUILD_MODE" in
  "Full build (artifact only)"|"Full build and publish release"|"Patch/config validation only") ;;
  *)
    echo "::error::Unsupported build mode: $INPUT_BUILD_MODE"
    exit 1
    ;;
esac

if [[ "$SOURCE_LAYOUT" == "oneplus-official" ]]; then
  DEFAULT_KERNEL_REPO="https://github.com/${KERNEL_SOURCE}/android_kernel_oneplus_${UPSTREAM_SOC}.git"
  DEFAULT_MODULES_REPO="https://github.com/${KERNEL_SOURCE}/android_kernel_modules_and_devicetree_oneplus_${UPSTREAM_SOC}.git"
  KERNEL_CLONE_DIR="${SOC}-kernel"
  MODULES_CLONE_DIR="${SOC}-modules"
else
  DEFAULT_KERNEL_REPO="https://github.com/${KERNEL_SOURCE}/android_kernel_oneplus_${UPSTREAM_SOC}.git"
  DEFAULT_MODULES_REPO="https://github.com/${KERNEL_SOURCE}/android_kernel_oneplus_${UPSTREAM_SOC}-modules.git"
  KERNEL_CLONE_DIR="${SOC}"
  # Vendor kernel symlinks point to the upstream repository stem, which can
  # intentionally differ from the marketed SoC (Nord CE4: sm7550 -> sm8550).
  MODULES_CLONE_DIR="${UPSTREAM_SOC}-modules"
fi
KERNEL_REPO="${KERNEL_REPO_OVERRIDE:-$DEFAULT_KERNEL_REPO}"
MODULES_REPO="${MODULES_REPO_OVERRIDE:-$DEFAULT_MODULES_REPO}"

if [[ -n "${INPUT_SOURCE_COMMITS:-}" && ( "$ANDROID_BATCH_BUILD" != 0 ||
      ( "$INPUT_BRANCH_MODE" != manual && "$INPUT_BRANCH_MODE" != 'I want to select the branch myself' ) ) ]]; then
  echo "::error::Choose one explicit kernel branch for a ROM ID or source pins."
  exit 1
fi

if [[ "$INPUT_BRANCH_MODE" == "Use the recommended branch automatically" ]]; then
  KERNEL_BRANCH="${REQUIRED_KERNEL_BRANCH:-$RECOMMENDED_KERNEL_BRANCH}"
  if [[ -z "$KERNEL_BRANCH" ]]; then
    KERNEL_BRANCH="$(git_ls_remote_retry --symref "$KERNEL_REPO" HEAD \
      | awk '/^ref:/ {sub("refs/heads/", "", $2); print $2; exit}')"
  fi
  if [[ -z "$KERNEL_BRANCH" ]]; then
    echo "::error::Could not detect the default branch from $KERNEL_REPO"
    exit 1
  fi
else
  KERNEL_BRANCH="$INPUT_KERNEL_BRANCH"
  if [[ -z "$KERNEL_BRANCH" ]]; then
    echo "::error::Please select a branch when using manual branch mode."
    exit 1
  fi
  if ! git check-ref-format --branch "$KERNEL_BRANCH" >/dev/null 2>&1; then
    echo "::error::Invalid Git branch name: $KERNEL_BRANCH"
    exit 1
  fi
fi

if [[ -n "$REQUIRED_KERNEL_BRANCH" && "$KERNEL_BRANCH" != "$REQUIRED_KERNEL_BRANCH" ]]; then
  echo "::error::Profile '$INPUT_BUILD_PROFILE' requires '$REQUIRED_KERNEL_BRANCH' for both source trees."
  exit 1
fi
if [[ "$KERNEL_SOURCE" == OnePlusOSS && "$KERNEL_BRANCH" == oneplus/sm8550_b_16.0.0_oneplus_12r &&
      "$PROFILE_ID" != sm8550-oneplus12r-official ]]; then
  echo '::error::Select the OnePlus 12R official profile for the OnePlus 12R branch.'
  exit 1
fi

MODULES_BRANCH="${MODULES_BRANCH_OVERRIDE:-$KERNEL_BRANCH}"
infer_android_versions "$KERNEL_BRANCH"

ROM_RELEASE=""
SOURCE_COMMITS="${INPUT_SOURCE_COMMITS:-}"
OP12_A16_SOURCE_COMMITS="${INPUT_OP12_A16_SOURCE_COMMITS:-}"
if [[ -n "$OP12_A16_SOURCE_COMMITS" ]]; then
  if [[ -n "$SOURCE_COMMITS" ]]; then
    echo "::error::Specify only one source commit pair."
    exit 1
  fi
  if [[ "$PROFILE_ID" != sm8650-oneplus12-crdroid || "$ANDROID_BATCH_BUILD" != 0 ||
        "$KERNEL_BRANCH" != 16.0 ||
        ( "$INPUT_BRANCH_MODE" != 'I want to select the branch myself' && "$INPUT_BRANCH_MODE" != manual ) ]]; then
    echo '::error::OP12 Android 16 source pins require the OnePlus 12 crDroid profile with manual branch 16.0.'
    exit 1
  fi
  SOURCE_COMMITS="$OP12_A16_SOURCE_COMMITS"
fi
if [[ -n "$SOURCE_COMMITS" ]]; then
  source_commit_pair='^([0-9a-f]{40}) +([0-9a-f]{40})$'
  if [[ "$SOURCE_COMMITS" =~ $source_commit_pair ]]; then
    KERNEL_COMMIT="${BASH_REMATCH[1]}"
    MODULES_COMMIT="${BASH_REMATCH[2]}"
    # Legacy OP12 pins also support historical, no-longer-advertised branch tips.
    if [[ -z "$OP12_A16_SOURCE_COMMITS" ]]; then
      verify_branch_commit "$KERNEL_REPO" "$KERNEL_BRANCH" "$KERNEL_COMMIT"
      verify_branch_commit "$MODULES_REPO" "$MODULES_BRANCH" "$MODULES_COMMIT"
    fi
  elif [[ -n "$OP12_A16_SOURCE_COMMITS" ]]; then
    echo '::error::Legacy OP12 pins require two full lowercase SHAs, kernel first.'
    exit 1
  else
    resolve_rom_release "$SOURCE_COMMITS"
  fi
elif [[ -n "${RESOLVED_SOURCE_FILE:-}" ]]; then
  declare -A source_lock=()
  while IFS='=' read -r key value; do
    source_lock["$key"]="$value"
  done < "$RESOLVED_SOURCE_FILE"
  if [[ "${source_lock[PROFILE_ID]:-}" != "$PROFILE_ID" ||
        "${source_lock[KERNEL_REPO]:-}" != "$KERNEL_REPO" ||
        "${source_lock[MODULES_REPO]:-}" != "$MODULES_REPO" ||
        "${source_lock[KERNEL_BRANCH]:-}" != "$KERNEL_BRANCH" ||
        "${source_lock[MODULES_BRANCH]:-}" != "$MODULES_BRANCH" ||
        ! "${source_lock[KERNEL_COMMIT]:-}" =~ ^[0-9a-f]{40}$ ||
        ! "${source_lock[MODULES_COMMIT]:-}" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Resolved upstream sources do not match $PROFILE_ID ($KERNEL_BRANCH / $MODULES_BRANCH)."
    exit 1
  fi
  if [[ "${source_lock[SUPPORTED_ANDROID_VERSIONS]-missing}" != "$SUPPORTED_ANDROID_VERSIONS" ]]; then
    echo "::error::Planned Android target differs from ROM branch '$KERNEL_BRANCH'."
    exit 1
  fi
  if [[ -n "${source_lock[ROM_RELEASE]:-}" ]]; then
    resolve_rom_release "${source_lock[ROM_RELEASE]}"
    if [[ "$ANDROID_BATCH_BUILD" != 0 || "$DEVICE_NAMES" != "${source_lock[DEVICE_NAMES]:-}" ||
          "$DEVICE_CODENAMES" != "${source_lock[DEVICE_CODENAMES]:-}" ||
          "$KERNEL_COMMIT" != "${source_lock[KERNEL_COMMIT]}" ||
          "$MODULES_COMMIT" != "${source_lock[MODULES_COMMIT]}" ]]; then
      echo "::error::Planned sources do not match ROM release $ROM_RELEASE."
      exit 1
    fi
  else
    KERNEL_COMMIT="${source_lock[KERNEL_COMMIT]}"
    MODULES_COMMIT="${source_lock[MODULES_COMMIT]}"
  fi
else
  # Validate source branches before resolving optional root/patch dependencies.
  KERNEL_COMMIT="$(git_resolve_branch_commit "$KERNEL_REPO" "$KERNEL_BRANCH")"
  MODULES_COMMIT="$(git_resolve_branch_commit "$MODULES_REPO" "$MODULES_BRANCH")"
fi

auto_clang="Recommended (auto-select based on branch)"
resolve_clang_version "$auto_clang" "$KERNEL_BRANCH"
recommended_clang="$CLANG_VERSION"
if [[ "$INPUT_CLANG_CHOICE" != "$auto_clang" ]]; then
  resolve_clang_version "$INPUT_CLANG_CHOICE" "$KERNEL_BRANCH"
  if [[ "$CLANG_VERSION" != "$recommended_clang" ]]; then
    echo "::warning::Selected $CLANG_VERSION for $KERNEL_BRANCH. The recommended compiler is $recommended_clang."
  fi
fi
if [[ -z "$SUPPORTED_ANDROID_VERSIONS" ]]; then
  if [[ "$INPUT_BUILD_MODE" != 'Patch/config validation only' ]]; then
    echo "::error::Unknown Android version for '$KERNEL_BRANCH'. Select a recognized ROM branch before packaging."
    exit 1
  fi
  echo "::warning::Unknown Android version for '$KERNEL_BRANCH'. Only patch/config validation is available."
fi

# shellcheck source=lib/root-source.sh
. "$SCRIPT_DIR/lib/root-source.sh"
root_source "$KSU_TYPE"
if [[ -n "${PLANNED_ROOT_COMMIT+x}" ]]; then
  if [[ -z "$KSU_REPO" && -n "$PLANNED_ROOT_COMMIT" ]] ||
     [[ -n "$KSU_REPO" && ! "$PLANNED_ROOT_COMMIT" =~ ^[0-9a-f]{40}$ ]] ||
     [[ -n "$KSU_COMMIT" && "$PLANNED_ROOT_COMMIT" != "$KSU_COMMIT" ]]; then
    echo "::error::Invalid planned root revision for $KSU_TYPE"
    exit 1
  fi
  KSU_COMMIT="$PLANNED_ROOT_COMMIT"
elif [[ -n "$KSU_REPO" && -z "$KSU_COMMIT" ]]; then
  KSU_COMMIT="$(git_resolve_branch_commit "$KSU_REPO" "$KSU_REF")"
fi

resolve_integration_pins "$SOC" "$KERNEL_BRANCH"

nomount_source "$KSU_TYPE"
if [[ -n "${PLANNED_NOMOUNT_COMMIT+x}" ]]; then
  if [[ -z "$NOMOUNT_REF" && -n "$PLANNED_NOMOUNT_COMMIT" ]] ||
     [[ -n "$NOMOUNT_REF" && ! "$PLANNED_NOMOUNT_COMMIT" =~ ^[0-9a-f]{40}$ ]] ||
     [[ -n "$NOMOUNT_COMMIT" && "$PLANNED_NOMOUNT_COMMIT" != "$NOMOUNT_COMMIT" ]]; then
    echo "::error::Invalid planned NoMount revision for $KSU_TYPE"
    exit 1
  fi
  NOMOUNT_COMMIT="$PLANNED_NOMOUNT_COMMIT"
elif [[ -n "$NOMOUNT_REF" && -z "$NOMOUNT_COMMIT" ]]; then
  NOMOUNT_COMMIT="$(git_resolve_branch_commit "$NOMOUNT_REPO" "$NOMOUNT_REF")"
fi

# Kernel-SU/AnyKernel3 disappeared on 2026-09-15 and made every matrix entry
# fail during profile resolution. Use the canonical upstream and pin the tested
# revision so packaging does not change underneath otherwise identical builds.
ANYKERNEL_REPO="$ANYKERNEL_PIN_REPO"
ANYKERNEL_COMMIT="$ANYKERNEL_PIN_COMMIT"
CLANG_PIN_HASH="$(clang_pin_url_hash "$CLANG_VERSION")"
PACKAGING_TOOLS_KEY="$(packaging_tools_cache_key)"

case "$KERNEL_SOURCE" in
  OnePlusOSS)
    [[ "$KERNEL_BRANCH" =~ ^oneplus[/_] ]] \
      || echo "::warning::OnePlus official source usually uses oneplus/* branches; selected '$KERNEL_BRANCH'."
    ;;
  LineageOS|lineage-ovaltine-dev)
    [[ "$KERNEL_BRANCH" =~ ^lineage- ]] \
      || echo "::warning::Lineage-style source usually uses lineage-* branches; selected '$KERNEL_BRANCH'."
    ;;
  LunarisOS)
    [[ "$KERNEL_BRANCH" =~ ^lineage- ]] \
      || echo "::warning::LunarisOS OnePlus 11 source usually uses a lineage-* kernel branch; selected '$KERNEL_BRANCH'."
    ;;
  OnePlus12R-development)
    [[ "$KERNEL_BRANCH" == lineage-* || "$KERNEL_BRANCH" == sixteen* ]] \
      || echo "::warning::Unexpected OnePlus 12R development branch: '$KERNEL_BRANCH'."
    ;;
  OnePlus-Nord-CE4-development)
    [[ "$KERNEL_BRANCH" == lineage-* || "$KERNEL_BRANCH" == sixteen* || "$KERNEL_BRANCH" == seventeen* ]] \
      || echo "::warning::Unexpected OnePlus Nord CE4 development branch: '$KERNEL_BRANCH'."
    ;;
  crdroidandroid)
    echo "Note: crDroid branch naming may differ from LineageOS."
    ;;
esac

{
  echo "PROFILE_ID=$PROFILE_ID"
  echo "TARGET_NAME=$TARGET_NAME"
  echo "DEVICE_CODENAMES=$DEVICE_CODENAMES"
  echo "DEVICE_NAMES=$DEVICE_NAMES"
  echo "SUPPORTED_ANDROID_VERSIONS=$SUPPORTED_ANDROID_VERSIONS"
  echo "ANDROID_BATCH_BUILD=$ANDROID_BATCH_BUILD"
  echo "BUILD_MODE=$INPUT_BUILD_MODE"
  echo "SOC=$SOC"
  echo "UPSTREAM_SOC=$UPSTREAM_SOC"
  echo "PLATFORM_SLUG=$PLATFORM_SLUG"
  echo "PLATFORM_NAME=$PLATFORM_NAME"
  echo "BUILD_CONFIGS=$BUILD_CONFIGS"
  echo "KERNEL_MAKE_FLAGS=$KERNEL_MAKE_FLAGS"
  echo "ROM_GKI_MODULE_COMPAT=$ROM_GKI_MODULE_COMPAT"
  echo "SOURCE_LAYOUT=$SOURCE_LAYOUT"
  echo "KERNEL_SOURCE=$KERNEL_SOURCE"
  echo "SOURCE_NAME=$SOURCE_NAME"
  echo "SOURCE_SLUG=$SOURCE_SLUG"
  echo "KERNEL_REPO=$KERNEL_REPO"
  echo "MODULES_REPO=$MODULES_REPO"
  echo "KERNEL_CLONE_DIR=$KERNEL_CLONE_DIR"
  echo "MODULES_CLONE_DIR=$MODULES_CLONE_DIR"
  echo "OFFICIAL_BUILD_TARGET=$OFFICIAL_BUILD_TARGET"
  echo "OFFICIAL_GKI_FRAGMENT=$OFFICIAL_GKI_FRAGMENT"
  echo "KERNEL_BRANCH=$KERNEL_BRANCH"
  echo "MODULES_BRANCH=$MODULES_BRANCH"
  echo "KERNEL_COMMIT=$KERNEL_COMMIT"
  echo "MODULES_COMMIT=$MODULES_COMMIT"
  echo "ROM_RELEASE=$ROM_RELEASE"
  echo "CLANG_VERSION=$CLANG_VERSION"
  echo "CLANG_PIN_HASH=$CLANG_PIN_HASH"
  echo "PACKAGING_TOOLS_KEY=$PACKAGING_TOOLS_KEY"
  echo "KSU_TYPE=$KSU_TYPE"
  echo "ROOT_FLAVOR=$ROOT_FLAVOR"
  echo "ENABLE_SUSFS=$ENABLE_SUSFS"
  echo "ENABLE_NOMOUNT=$ENABLE_NOMOUNT"
  echo "ENABLE_ZEROMOUNT=$ENABLE_ZEROMOUNT"
  echo "ENABLE_KPM=$ENABLE_KPM"
  echo "KPM_ABI_VERSION=$KPM_ABI_VERSION"
  echo "KSU_REPO=$KSU_REPO"
  echo "KSU_REF=$KSU_REF"
  echo "KSU_COMMIT=$KSU_COMMIT"
  echo "SUSFS_REPO=$SUSFS_REPO"
  echo "SUSFS_REF=$SUSFS_REF"
  echo "SUSFS_COMMIT=$SUSFS_COMMIT"
  echo "SUSFS_PATCH_FILE=$SUSFS_PATCH_FILE"
  echo "SUSFS_MIN_VERSION=$SUSFS_MIN_VERSION"
  echo "ZEROMOUNT_REPO=$ZEROMOUNT_REPO"
  echo "ZEROMOUNT_COMMIT=$ZEROMOUNT_COMMIT"
  echo "ZEROMOUNT_GKI_TAG=$ZEROMOUNT_GKI_TAG"
  echo "NOMOUNT_REPO=$NOMOUNT_REPO"
  echo "NOMOUNT_REF=$NOMOUNT_REF"
  echo "NOMOUNT_COMMIT=$NOMOUNT_COMMIT"
  echo "ANYKERNEL_REPO=$ANYKERNEL_REPO"
  echo "ANYKERNEL_COMMIT=$ANYKERNEL_COMMIT"
} >> "$GITHUB_ENV"

{
  echo "profile_id=$PROFILE_ID"
  echo "target_name=$TARGET_NAME"
  echo "device_codenames=$DEVICE_CODENAMES"
  echo "device_names=$DEVICE_NAMES"
  echo "supported_android_versions=$SUPPORTED_ANDROID_VERSIONS"
  echo "android_batch_build=$ANDROID_BATCH_BUILD"
  echo "build_mode=$INPUT_BUILD_MODE"
  echo "soc=$SOC"
  echo "upstream_soc=$UPSTREAM_SOC"
  echo "platform_slug=$PLATFORM_SLUG"
  echo "platform_name=$PLATFORM_NAME"
  echo "kernel_source=$KERNEL_SOURCE"
  echo "source_name=$SOURCE_NAME"
  echo "source_slug=$SOURCE_SLUG"
  echo "source_layout=$SOURCE_LAYOUT"
  echo "kernel_branch=$KERNEL_BRANCH"
  echo "modules_branch=$MODULES_BRANCH"
  echo "kernel_commit=$KERNEL_COMMIT"
  echo "modules_commit=$MODULES_COMMIT"
  echo "clang_version=$CLANG_VERSION"
  echo "clang_pin_hash=$CLANG_PIN_HASH"
  echo "packaging_tools_key=$PACKAGING_TOOLS_KEY"
  echo "ksu_type=$KSU_TYPE"
  echo "root_flavor=$ROOT_FLAVOR"
  echo "enable_susfs=$ENABLE_SUSFS"
  echo "enable_nomount=$ENABLE_NOMOUNT"
  echo "enable_zeromount=$ENABLE_ZEROMOUNT"
  echo "enable_kpm=$ENABLE_KPM"
  echo "kpm_abi_version=$KPM_ABI_VERSION"
  echo "rom_gki_module_compat=$ROM_GKI_MODULE_COMPAT"
  echo "ksu_commit=$KSU_COMMIT"
  echo "susfs_ref=$SUSFS_REF"
  echo "susfs_commit=$SUSFS_COMMIT"
  echo "susfs_min_version=$SUSFS_MIN_VERSION"
  echo "zeromount_commit=$ZEROMOUNT_COMMIT"
  echo "zeromount_gki_tag=$ZEROMOUNT_GKI_TAG"
  echo "nomount_ref=$NOMOUNT_REF"
  echo "nomount_commit=$NOMOUNT_COMMIT"
  echo "anykernel_commit=$ANYKERNEL_COMMIT"
} >> "$GITHUB_OUTPUT"

{
  echo "### Build profile"
  echo "- Target: $TARGET_NAME ($SOC)"
  echo "- Device codenames: $DEVICE_CODENAMES"
  echo "- Accepted device IDs: $DEVICE_NAMES"
  echo "- Source: $SOURCE_NAME"
  if [[ -n "$ROM_RELEASE" ]]; then echo "- ROM release: \`$ROM_RELEASE\`"; fi
  echo "- Branch: $KERNEL_BRANCH"
  echo "- Kernel commit: \`${KERNEL_COMMIT}\`"
  echo "- Modules branch: $MODULES_BRANCH"
  echo "- Modules commit: \`${MODULES_COMMIT}\`"
  echo "- Clang: $CLANG_VERSION (recommended $recommended_clang)"
  if [[ -n "$KERNEL_MAKE_FLAGS" ]]; then
    echo "- Device make flags: $KERNEL_MAKE_FLAGS"
  fi
  echo "- Root solution: $KSU_TYPE"
  echo "- ROM GKI module compatibility: $ROM_GKI_MODULE_COMPAT"
  echo "- Mode: $INPUT_BUILD_MODE"
  echo "- Android 16/17 batch: $ANDROID_BATCH_BUILD"
  if [[ -n "$SUPPORTED_ANDROID_VERSIONS" ]]; then
    echo "- Android package check: $SUPPORTED_ANDROID_VERSIONS"
  else
    echo "- Android package check: unavailable (unknown ROM branch)"
  fi
  if [[ -n "$KSU_COMMIT" ]]; then
    echo "- KernelSU commit: \`${KSU_COMMIT}\` ($KSU_REF)"
  fi
  if [[ "$ROOT_FLAVOR" == finasu ]]; then
    echo "- FinaSU manager: [$FINASU_MANAGER_APK]($FINASU_MANAGER_URL)"
    echo "- Manager APK SHA-256: \`$FINASU_MANAGER_APK_SHA256\`"
  fi
  if [[ -n "$SUSFS_REF" ]]; then
    echo "- SUSFS: $SUSFS_REF (\`${SUSFS_COMMIT}\`, required >= v${SUSFS_MIN_VERSION})"
  fi
  if [[ -n "$NOMOUNT_REF" ]]; then
    echo "- NoMount: $NOMOUNT_REF (\`${NOMOUNT_COMMIT}\`, experimental)"
  fi
  if [[ -n "$ZEROMOUNT_COMMIT" ]]; then
    echo "- ZeroMount: $ZEROMOUNT_GKI_TAG (\`${ZEROMOUNT_COMMIT}\`, experimental)"
  fi
  if [[ "$ENABLE_KPM" == 1 ]]; then
    echo "- KPM: enabled (experimental)"
  fi
  echo "- AnyKernel3 commit: \`${ANYKERNEL_COMMIT}\`"
} >> "$GITHUB_STEP_SUMMARY"
