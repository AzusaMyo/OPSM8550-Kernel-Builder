#!/usr/bin/env bash
#
# Resolve workflow inputs into an exact, reproducible build profile.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/profile-data.sh
. "${SCRIPT_DIR}/lib/profile-data.sh"
# shellcheck source=lib/git-helpers.sh
. "${SCRIPT_DIR}/lib/git-helpers.sh"
# shellcheck source=lib/finasu-release.sh
. "${SCRIPT_DIR}/lib/finasu-release.sh"

: "${INPUT_BUILD_PROFILE:?}"
: "${INPUT_BRANCH_MODE:?}"
: "${INPUT_CLANG_CHOICE:?}"
: "${INPUT_ROOT_SOLUTION:?}"
: "${INPUT_BUILD_MODE:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_OUTPUT:?}"
: "${GITHUB_STEP_SUMMARY:?}"

INPUT_KERNEL_BRANCH="${INPUT_KERNEL_BRANCH:-}"
INPUT_ROM_GKI_MODULE_COMPAT="${INPUT_ROM_GKI_MODULE_COMPAT:-Strict GKI module checks (default)}"

resolve_build_profile "$INPUT_BUILD_PROFILE"
resolve_root_solution "$INPUT_ROOT_SOLUTION"
ANDROID_BATCH_BUILD="${INPUT_ANDROID_BATCH_BUILD:-0}"
if [[ "$INPUT_BRANCH_MODE" == 'Build Android 16 + 17 (crDroid batch)' ]]; then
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

OP12_A16_SOURCE_COMMITS="${INPUT_OP12_A16_SOURCE_COMMITS:-}"
if [[ -n "$OP12_A16_SOURCE_COMMITS" ]]; then
  if [[ "$PROFILE_ID" != sm8650-oneplus12-crdroid || "$ANDROID_BATCH_BUILD" != 0 ||
        "$KERNEL_BRANCH" != 16.0 ||
        ( "$INPUT_BRANCH_MODE" != 'I want to select the branch myself' && "$INPUT_BRANCH_MODE" != manual ) ]]; then
    echo '::error::OP12 Android 16 source pins require the OnePlus 12 crDroid profile with manual branch 16.0.'
    exit 1
  fi
  source_commit_pair='^([0-9a-f]{40}) +([0-9a-f]{40})$'
  if [[ ! "$OP12_A16_SOURCE_COMMITS" =~ $source_commit_pair ]]; then
    echo '::error::Enter the full 40-character kernel SHA and modules SHA, in that order, separated by a space.'
    exit 1
  fi
  KERNEL_COMMIT="${BASH_REMATCH[1]}"
  MODULES_COMMIT="${BASH_REMATCH[2]}"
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
  KERNEL_COMMIT="${source_lock[KERNEL_COMMIT]}"
  MODULES_COMMIT="${source_lock[MODULES_COMMIT]}"
else
  # Validate source branches before resolving optional root/patch dependencies.
  KERNEL_COMMIT="$(git_resolve_branch_commit "$KERNEL_REPO" "$KERNEL_BRANCH")"
  MODULES_COMMIT="$(git_resolve_branch_commit "$MODULES_REPO" "$MODULES_BRANCH")"
fi

resolve_clang_version "$INPUT_CLANG_CHOICE" "$KERNEL_BRANCH"
infer_android_versions "$KERNEL_BRANCH"
if [[ -z "$SUPPORTED_ANDROID_VERSIONS" ]]; then
  echo "::warning::Android version could not be inferred from '$KERNEL_BRANCH'; package version checking will be disabled."
fi

KSU_REPO=""
KSU_REF=""
KSU_COMMIT=""
case "$KSU_TYPE" in
  None) ;;
  Official-KernelSU)
    KSU_REPO="https://github.com/tiann/KernelSU.git"
    KSU_REF="main"
    ;;
  KernelSU-Next)
    KSU_REPO="https://github.com/KernelSU-Next/KernelSU-Next.git"
    KSU_REF="dev"
    ;;
  KernelSU-Next-with-susfs|KernelSU-Next-with-susfs-nomount|KernelSU-Next-with-susfs-zeromount)
    KSU_REPO="https://github.com/pershoot/KernelSU-Next.git"
    KSU_REF="dev-susfs"
    KSU_COMMIT="980cce072b9f62406de0779b30b9632e8e0fcd25"
    if [[ "$KSU_TYPE" == *zeromount ]]; then
      KSU_COMMIT="83349468baf83112f7ed327d6f41ed443f443058"
    fi
    ;;
  KowSU)
    KSU_REPO="https://github.com/KOWX712/KernelSU.git"
    KSU_REF="master"
    ;;
  FinaSU|FinaSU-with-susfs|FinaSU-with-nomount|FinaSU-with-susfs-nomount)
    KSU_REPO="https://github.com/LyraVoid/FinaSU.git"
    KSU_REF="$FINASU_RELEASE"
    KSU_COMMIT="$FINASU_COMMIT"
    ;;
  SukiSU-Ultra-with-KPM|SukiSU-Ultra-with-susfs-KPM|SukiSU-Ultra-with-susfs-nomount-KPM|SukiSU-Ultra-with-susfs-zeromount-KPM)
    KSU_REPO="https://github.com/SukiSU-Nova/SukiSU-Nova.git"
    case "$KSU_TYPE" in
      *zeromount*)
        # ZeroMount still targets the v2.3.0 VFS patch layout.
        KSU_REF="7fbbb1f12e2410b69c8ebf958be84f165b8d0c93"
        KSU_COMMIT="$KSU_REF"
        ;;
      *susfs*)
        KSU_REF="builtin-new"
        KSU_COMMIT="5a3ec4145059ed2c4f22c70a16a28a616e104c33"
        ;;
      *)
        KSU_REF="v3.0.0"
        KSU_COMMIT="c60f21b9e00e35e898f8d21e0612465b76b9beec"
        ;;
    esac
    ;;
  BakaSU*)
    KSU_REPO="https://github.com/Baka-SU/BakaSU.git"
    KSU_REF="main"
    if [[ "$KSU_TYPE" == *susfs* ]]; then
      if [[ "$KSU_TYPE" == *zeromount* ]]; then
        KSU_REF="fa8311f632a215b5381ec644627c6198d1e8a13e"
        KSU_COMMIT="$KSU_REF"
      else
        KSU_COMMIT="dca70aefe5dc9e3abc09f2998ac643ffc83fd60f"
      fi
    fi
    ;;
esac

if [[ -n "$KSU_REPO" && -z "$KSU_COMMIT" ]]; then
  KSU_COMMIT="$(git_ls_remote_retry --exit-code "$KSU_REPO" "refs/heads/${KSU_REF}" \
    | awk 'NR == 1 {print $1}')"
  if [[ ! "$KSU_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Could not resolve $KSU_REPO branch '$KSU_REF' to a commit."
    exit 1
  fi
fi

SUSFS_REPO="https://gitlab.com/simonpunk/susfs4ksu.git"
SUSFS_REF=""
SUSFS_COMMIT=""
SUSFS_PATCH_FILE=""
SUSFS_MIN_VERSION=""
if [[ "$KSU_TYPE" == *susfs* ]]; then
  SUSFS_MIN_VERSION="2.3.0"
  resolve_susfs_settings "$SOC" "$KERNEL_BRANCH"
  case "$KSU_TYPE" in
    FinaSU-with-susfs|FinaSU-with-susfs-nomount)
      SUSFS_MIN_VERSION="2.4.0"
      SUSFS_COMMIT="$(finasu_susfs_commit "$SUSFS_REF")"
      ;;
    KernelSU-Next-with-susfs-zeromount)
      SUSFS_COMMIT="$(kernelsu_next_zeromount_susfs_commit "$SUSFS_REF")"
      ;;
    KernelSU-Next-with-susfs*)
      SUSFS_MIN_VERSION="2.4.0"
      SUSFS_COMMIT="$(susfs_v24_commit "$SUSFS_REF")"
      ;;
    SukiSU-Ultra-with-susfs-KPM|SukiSU-Ultra-with-susfs-nomount-KPM|BakaSU-with-susfs|BakaSU-with-susfs-nomount)
      SUSFS_MIN_VERSION="2.4.0"
      SUSFS_COMMIT="$(susfs_v24_commit "$SUSFS_REF")"
      ;;
    SukiSU-Ultra-with-susfs-zeromount-KPM|BakaSU-with-susfs-zeromount)
      SUSFS_COMMIT="$(su_session_compatible_susfs_commit "$SUSFS_REF")"
      echo "::notice::Using su-session-compatible SUSFS v2.3.0 commit $SUSFS_COMMIT for $SUSFS_REF ($KSU_TYPE)."
      ;;
  esac
  if [[ ! "$SUSFS_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Could not resolve susfs branch '$SUSFS_REF' to a commit."
    exit 1
  fi
fi

ZEROMOUNT_REPO="https://github.com/troy896/Super-Builders.git"
ZEROMOUNT_COMMIT=""
ZEROMOUNT_GKI_TAG=""
if [[ "$KSU_TYPE" == *zeromount* ]]; then
  ZEROMOUNT_COMMIT="2978dcad87dc7055e2e4596c603313c553a9a4b4"
  ZEROMOUNT_GKI_TAG="${SUSFS_REF#gki-}"
  case "$ZEROMOUNT_GKI_TAG" in
    android13-5.10|android13-5.15|android14-5.15|android14-6.1) ;;
    *)
      echo "::error::No ZeroMount patch mapping exists for SUSFS target '$SUSFS_REF'."
      exit 1
      ;;
  esac
fi

NOMOUNT_REPO="https://github.com/maxsteeel/nomount.git"
NOMOUNT_REF=""
NOMOUNT_COMMIT=""
if [[ "$KSU_TYPE" == *nomount* ]]; then
  if [[ "$KSU_TYPE" == FinaSU* ]]; then
    # Match the Manager/ksud wire ABI with FinaSU's vendored driver.
    NOMOUNT_REPO="$KSU_REPO"
    NOMOUNT_REF="$FINASU_RELEASE:userspace/nomount"
    NOMOUNT_COMMIT="$FINASU_COMMIT"
  else
    NOMOUNT_REF="master"
    NOMOUNT_COMMIT="$(git_ls_remote_retry --exit-code "$NOMOUNT_REPO" "refs/heads/${NOMOUNT_REF}" \
      | awk 'NR == 1 {print $1}')"
  fi
  if [[ ! "$NOMOUNT_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Could not resolve NoMount branch '$NOMOUNT_REF' to a commit."
    exit 1
  fi
fi

# Kernel-SU/AnyKernel3 disappeared on 2026-09-15 and made every matrix entry
# fail during profile resolution. Use the canonical upstream and pin the tested
# revision so packaging does not change underneath otherwise identical builds.
ANYKERNEL_REPO="https://github.com/osm0sis/AnyKernel3.git"
ANYKERNEL_COMMIT="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"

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
  echo "CLANG_VERSION=$CLANG_VERSION"
  echo "KSU_TYPE=$KSU_TYPE"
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
  echo "ksu_type=$KSU_TYPE"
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
  echo "- Branch: $KERNEL_BRANCH"
  echo "- Kernel commit: \`${KERNEL_COMMIT}\`"
  echo "- Modules branch: $MODULES_BRANCH"
  echo "- Modules commit: \`${MODULES_COMMIT}\`"
  echo "- Clang: $CLANG_VERSION"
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
    echo "- Android package check: disabled (branch could not be inferred)"
  fi
  if [[ -n "$KSU_COMMIT" ]]; then
    echo "- KernelSU commit: \`${KSU_COMMIT}\` ($KSU_REF)"
  fi
  if [[ "$KSU_TYPE" == FinaSU* ]]; then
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
  if [[ "$KSU_TYPE" == *KPM* ]]; then
    echo "- KPM: enabled (experimental)"
  fi
  echo "- AnyKernel3 commit: \`${ANYKERNEL_COMMIT}\`"
} >> "$GITHUB_STEP_SUMMARY"
