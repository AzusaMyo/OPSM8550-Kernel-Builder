#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/profile-data.sh
. "${SCRIPT_DIR}/../lib/profile-data.sh"
# shellcheck source=../lib/git-helpers.sh
. "${SCRIPT_DIR}/../lib/git-helpers.sh"
# shellcheck source=../lib/finasu-release.sh
. "${SCRIPT_DIR}/../lib/finasu-release.sh"
# shellcheck source=../lib/anykernel-helpers.sh
. "${SCRIPT_DIR}/../lib/anykernel-helpers.sh"
# shellcheck source=../lib/nomount-setup.sh
. "${SCRIPT_DIR}/../lib/nomount-setup.sh"
# shellcheck source=../lib/zeromount-setup.sh
. "${SCRIPT_DIR}/../lib/zeromount-setup.sh"
# shellcheck source=../lib/susfs-apply.sh
. "${SCRIPT_DIR}/../lib/susfs-apply.sh"
# shellcheck source=../lib/kernel-helpers.sh
. "${SCRIPT_DIR}/../lib/kernel-helpers.sh"
# shellcheck source=../lib/verify.sh
. "${SCRIPT_DIR}/../lib/verify.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  [[ "$actual" == "$expected" ]] || fail "$label: expected '$expected', got '$actual'"
}

profiles=()
mapfile -t profiles < <(list_build_profiles)
assert_eq "14" "${#profiles[@]}" "profile count"

WORKFLOW_FILE="${SCRIPT_DIR}/../../.github/workflows/build.yml"
UPSTREAM_HEALTH_WORKFLOW="${SCRIPT_DIR}/../../.github/workflows/upstream-health.yml"
COMPILE_SCRIPT="${SCRIPT_DIR}/../compile-kernel.sh"
ANYKERNEL_PACKAGE_SCRIPT="${SCRIPT_DIR}/../make-anykernel-zip.sh"
ANYKERNEL_TEMPLATE="${SCRIPT_DIR}/../templates/anykernel.sh"
RESOLVER_SCRIPT="${SCRIPT_DIR}/../resolve-profile.sh"
KSU_SETUP_SCRIPT="${SCRIPT_DIR}/../lib/ksu-setup.sh"
GIT_HELPERS_SCRIPT="${SCRIPT_DIR}/../lib/git-helpers.sh"
SUSFS_APPLY_SCRIPT="${SCRIPT_DIR}/../lib/susfs-apply.sh"
ZEROMOUNT_SETUP_SCRIPT="${SCRIPT_DIR}/../lib/zeromount-setup.sh"
SUKISU_SUSFS_COMPAT_PATCH="${SCRIPT_DIR}/../patches/sukisu-susfs-core-init-compat.patch"
SUKISU_SUSFS_POLICY_COMPAT_PATCH="${SCRIPT_DIR}/../patches/sukisu-susfs-policy-compat.patch"
sh -n "$ANYKERNEL_TEMPLATE" || fail "AnyKernel device template has invalid shell syntax"
for profile in "${profiles[@]}"; do
  grep -Fq -- "- ${profile}" "$WORKFLOW_FILE" \
    || fail "workflow is missing profile option: $profile"
done
kernel_branch_input="$(sed -n '/^      kernel_branch:/,/^      clang_choice:/p' "$WORKFLOW_FILE")"
grep -Fq 'type: choice' <<< "$kernel_branch_input" \
  || fail "manual kernel branch input must be a choice"
grep -Fq -- '- "16.0"' <<< "$kernel_branch_input" \
  || fail "manual kernel branch choices must include crDroid 16.0"
grep -Fq -- '- "17.0"' <<< "$kernel_branch_input" \
  || fail "manual kernel branch choices must include crDroid 13 / Android 17"
grep -Fq -- '- clang-r584948 (Android 17 / crDroid 13 era)' "$WORKFLOW_FILE" \
  || fail "workflow must offer the crDroid 13 compiler"
grep -Fq '/b896c53892be0ae507473a9f3dce67907edf4965/clang-r584948.tar.gz' \
  "${SCRIPT_DIR}/../download-clang.sh" \
  || fail "crDroid 13 compiler download must use the pinned AOSP revision"
grep -Fq '"CC=ccache clang"' "$COMPILE_SCRIPT" \
  || fail "compile script is not passing ccache on the make command line"
grep -Fq 'KBUILD_BUILD_TIMESTAMP=' "$COMPILE_SCRIPT" \
  || fail "compile script is missing deterministic Kbuild metadata"
if grep -Fq 'CCACHE_PREFIX' "$WORKFLOW_FILE"; then
  fail "workflow must not export ccache's reserved CCACHE_PREFIX variable"
fi
grep -Fq 'CCACHE_KEY_PREFIX' "$WORKFLOW_FILE" \
  || fail "workflow is missing the cache-key-only ccache prefix"
grep -Fq 'RELEASE_TAG="kernel-build-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"' "$WORKFLOW_FILE" \
  || fail "release workflow is missing its immutable tag reservation"
grep -Fq 'if ! EXISTING_SHA="$(gh api' "$WORKFLOW_FILE" \
  || fail "release tag lookup must distinguish a missing tag from an existing SHA"
grep -Fq 'gh release create "$RELEASE_TAG"' "$WORKFLOW_FILE" \
  || fail "release workflow must publish the pre-reserved tag"
grep -Fq 'gh api "repos/${GH_REPO}/git/refs/tags/${RELEASE_TAG}" --method DELETE' "$WORKFLOW_FILE" \
  || fail "release workflow must clean up a reserved tag after a failed build"
for validation_workflow in "$WORKFLOW_FILE" "$UPSTREAM_HEALTH_WORKFLOW"; do
  grep -Eq '^[[:space:]]+lld \\' "$validation_workflow" \
    || fail "$validation_workflow is missing the LLVM linker"
  grep -Eq '^[[:space:]]+llvm \\' "$validation_workflow" \
    || fail "$validation_workflow is missing the LLVM binutils"
done
grep -Fq 'MODULES_CLONE_DIR="${UPSTREAM_SOC}-modules"' "$RESOLVER_SCRIPT" \
  || fail "community module checkout must preserve the upstream repository stem"
grep -Fq 'clone_repo "$MODULES_REPO" "$MODULES_BRANCH"' "${SCRIPT_DIR}/../clone-sources.sh" \
  || fail "modules checkout must use its independently resolved branch"
grep -Fq 'MAKE_ARGS+=("${KERNEL_MAKE_FLAG_ARRAY[@]}")' "$COMPILE_SCRIPT" \
  || fail "compile script must pass profile-specific flags to every make invocation"
grep -Fq 'make "${MAKE_ARGS[@]}" "$EXTRACT_CERT_TARGET"' "$COMPILE_SCRIPT" \
  || fail "validation mode must smoke-compile the kernel certificate host tool"
grep -Fq 'local max_attempts=5' "$GIT_HELPERS_SCRIPT" \
  || fail "git network helpers must tolerate a longer transient outage"
grep -Fq 'GIT_TERMINAL_PROMPT=0 git ls-remote' "$GIT_HELPERS_SCRIPT" \
  || fail "git ref lookup must not wait for credentials in CI"
grep -Fq 'GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" fetch' "$GIT_HELPERS_SCRIPT" \
  || fail "git fetch must not wait for credentials in CI"
grep -Fq 'ANYKERNEL_REPO="https://github.com/osm0sis/AnyKernel3.git"' "$RESOLVER_SCRIPT" \
  || fail "resolver must use the canonical live AnyKernel3 repository"
grep -Fq 'ANYKERNEL_COMMIT="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"' "$RESOLVER_SCRIPT" \
  || fail "resolver must pin the tested AnyKernel3 revision"
grep -Fq 'sanitize_cached_anykernel_checkout AnyKernel3' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must sanitize a restored checkout"
grep -Fq 'install_anykernel_template "$ANYKERNEL_TEMPLATE" "$ANYKERNEL_SCRIPT"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must install the device-specific flash template"
grep -Fq 'patch_anykernel_app_flash_staging "$ANYKERNEL_UPDATE_BINARY"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must move app-triggered flashes out of app-private data"
grep -Fq 'install_anykernel_arm64_magiskboot \' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "KPM packaging must replace AnyKernel's legacy ARM MagiskBoot"
grep -Fq 'prepare_anykernel_arm64_toolset "AnyKernel3/tools"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "KPM packaging must reject remaining non-AArch64 runtime tools"
grep -Fq 'add_anykernel_preflight_diagnostics \' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must report the device and BusyBox ABIs"
grep -Fq 'git checkout -q --force --detach FETCH_HEAD' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must force the pinned detached checkout"
if grep -Fq 'Kernel-SU/AnyKernel3.git' "$RESOLVER_SCRIPT"; then
  fail "resolver still references the removed Kernel-SU AnyKernel3 fork"
fi
grep -Fq 'profile: SM8650 | OnePlus 12 | crDroid' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the crDroid SM8650 certificate compatibility path"
grep -Fq 'integration: SukiSU Ultra + SUSFS + NoMount + KPM (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the featured KPM integration"
awk '
  /integration: SukiSU Ultra \+ SUSFS \+ NoMount \+ KPM \(experimental\)/ { kpm = 1; next }
  kpm && /profile: SM8650 \| OnePlus 12 \| crDroid/ { found = 1; exit }
  kpm && /integration:/ { kpm = 0 }
  END { exit !found }
' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise KPM on the crDroid OnePlus 12 source"

expected_socs=(sm7550 sm7550 sm8450 sm8450 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8650 sm8650 sm8650)
expected_upstream_socs=(sm8550 sm8550 sm8450 sm8450 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8650 sm8650 sm8650)
expected_codenames=(benz benz negroni ovaltine salami salami "salami aston astonc" "salami aston astonc" aston "aston astonc" aston waffle waffle waffle)
expected_devices=("benz OP5D3FL1 CPH2613" "benz OP5D3FL1 CPH2613" "negroni OP516EL1 OP516FL1" "ovaltine OP5551L1 OP5552L1" "salami OP591BL1 OP594DL1" "salami OP591BL1 OP594DL1" "salami OP591BL1 OP594DL1 aston OP5D35L1 astonc OP5CF9L1" "salami OP591BL1 OP594DL1 aston OP5D35L1 astonc OP5CF9L1" "aston OP5D35L1" "aston OP5D35L1 astonc OP5CF9L1" "aston OP5D35L1" "waffle OP5929L1 OP595DL1" "waffle OP5929L1 OP595DL1" "waffle OP5929L1 OP595DL1")

for i in "${!profiles[@]}"; do
  resolve_build_profile "${profiles[$i]}"
  assert_eq "${expected_socs[$i]}" "$SOC" "${profiles[$i]} SoC"
  assert_eq "${expected_upstream_socs[$i]}" "$UPSTREAM_SOC" "${profiles[$i]} upstream SoC"
  assert_eq "${expected_codenames[$i]}" "$DEVICE_CODENAMES" "${profiles[$i]} codenames"
  assert_eq "${expected_devices[$i]}" "$DEVICE_NAMES" "${profiles[$i]} devices"
  [[ -n "$PROFILE_ID" && -n "$BUILD_CONFIGS" && -n "$SOURCE_SLUG" ]] \
    || fail "${profiles[$i]} did not resolve all required metadata"
done

resolve_build_profile "SM7550 | OnePlus Nord CE4 | development"
assert_eq "CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_BENZ_DTB=y" "$KERNEL_MAKE_FLAGS" "Nord CE4 development make flags"
resolve_build_profile "SM7550 | OnePlus Nord CE4 | crDroid (recommended for crDroid)"
assert_eq "crdroidandroid" "$KERNEL_SOURCE" "Nord CE4 crDroid kernel source"
assert_eq "sm8550" "$UPSTREAM_SOC" "Nord CE4 crDroid upstream repository SoC"
assert_eq "CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_BENZ_DTB=y" "$KERNEL_MAKE_FLAGS" "Nord CE4 crDroid make flags"

resolve_build_profile "SM8650 | OnePlus 12 | LineageOS (recommended)"
assert_eq "CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_WAFFLE_DTB=y" "$KERNEL_MAKE_FLAGS" "OnePlus 12 LineageOS make flags"
resolve_build_profile "SM8650 | OnePlus 12 | crDroid"
assert_eq "CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_WAFFLE_DTB=y" "$KERNEL_MAKE_FLAGS" "OnePlus 12 crDroid make flags"
resolve_build_profile "SM8550 | OnePlus 11 / 12R | crDroid"
assert_eq "CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_SALAMI_DTB=y CONFIG_ASTON_DTB=y" \
  "$KERNEL_MAKE_FLAGS" "OnePlus 11 / 12R crDroid make flags"
grep -Fq -- '- SM8550 | OnePlus 11 / 12R | crDroid' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the crDroid SM8550 source"
grep -Fq 'device_kernel_make_flags: ($kernel_make_flags | split(" ") | map(select(length > 0)))' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "build provenance does not record device kernel make flags"
grep -Fq "out/Module.symvers" "$WORKFLOW_FILE" \
  || fail "diagnostics do not retain the kernel module CRC table"
grep -Fq "it does not replace the ROM's system_dlkm or vendor_dlkm modules" "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "release notes do not warn about the retained ROM modules"
grep -Fq 'INPUT_ROM_GKI_MODULE_COMPAT: ${{ inputs.rom_gki_module_compat }}' "$WORKFLOW_FILE" \
  || fail "workflow does not pass the selected ROM GKI module compatibility mode"
grep -Fq 'rom_gki_module_compat: $rom_gki_module_compat' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "package provenance does not record ROM GKI module compatibility"

resolve_build_profile "SM8550 | OnePlus 11 | LunarisOS"
assert_eq "https://github.com/osm1019/kernel_oneplus_sm8550.git" "$KERNEL_REPO_OVERRIDE" "LunarisOS kernel repository"
assert_eq "https://github.com/osm1019/android_kernel_oneplus_sm8550-modules.git" "$MODULES_REPO_OVERRIDE" "LunarisOS modules repository"
assert_eq "los" "$MODULES_BRANCH_OVERRIDE" "LunarisOS modules branch"
assert_eq "lunarisos" "$SOURCE_SLUG" "LunarisOS source slug"

resolve_build_profile "SM8550 | OnePlus 12R | Lunaris-AOSP"
assert_eq "gaurav-paul9" "$KERNEL_SOURCE" "Lunaris-AOSP source owner"
assert_eq "lunaris-16.2" "$REQUIRED_KERNEL_BRANCH" "Lunaris-AOSP required branch"
assert_eq "" "$MODULES_BRANCH_OVERRIDE" "Lunaris-AOSP modules follow the kernel branch"
assert_eq "" "$KERNEL_MAKE_FLAGS" "Lunaris-AOSP uses standard SM8550 fragments"
resolve_clang_version "Recommended (auto-select based on branch)" "$REQUIRED_KERNEL_BRANCH"
assert_eq "clang-r563880c" "$CLANG_VERSION" "Lunaris-AOSP compiler"
infer_android_versions "$REQUIRED_KERNEL_BRANCH"
assert_eq "16" "$SUPPORTED_ANDROID_VERSIONS" "Lunaris-AOSP Android version"
grep -Fxq '          - lunaris-16.2' <<< "$kernel_branch_input" \
  || fail "workflow must offer the Lunaris-AOSP branch"
grep -Fq 'profile: SM8550 | OnePlus 12R | Lunaris-AOSP' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the Lunaris-AOSP OnePlus 12R source"
grep -Fq 'profile: SM8550 | OnePlus 12R | OnePlus official' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the OnePlus 12R official source"
if lunaris_wrong_branch_output="$(
  INPUT_BUILD_PROFILE='SM8550 | OnePlus 12R | Lunaris-AOSP' \
    INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH=seventeen \
    INPUT_ROOT_SOLUTION='No root changes' \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    INPUT_BUILD_MODE='Patch/config validation only' \
    GITHUB_ENV=/dev/null GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null \
    bash "$RESOLVER_SCRIPT" 2>&1
)"; then
  fail "Lunaris-AOSP must reject branches for other ROMs"
fi
grep -Fq "requires 'lunaris-16.2' for both source trees" <<< "$lunaris_wrong_branch_output" \
  || fail "Lunaris-AOSP rejected an unsupported branch for the wrong reason"

resolve_root_solution "BakaSU + SUSFS"
assert_eq "BakaSU-with-susfs" "$KSU_TYPE" "root mapping"
for finasu_choice in 'FinaSU (experimental)' 'FinaSU + SUSFS (experimental)' \
  'FinaSU + NoMount (experimental)' 'FinaSU + SUSFS + NoMount (experimental)'; do
  resolve_root_solution "$finasu_choice"
  grep -Fxq "          - $finasu_choice" "$WORKFLOW_FILE" \
    || fail "workflow is missing $finasu_choice"
  (
    # shellcheck source=../lib/ksu-setup.sh
    . "$KSU_SETUP_SCRIPT"
    KSU_COMMIT=3333333333333333333333333333333333333333
    setup_kernelsu_repo() {
      assert_eq LyraVoid "$1" "FinaSU checkout owner"
      assert_eq FinaSU "$2" "FinaSU checkout repository"
      assert_eq "$KSU_COMMIT" "$3" "FinaSU checkout exact commit"
    }
    install_ksu_variant "$KSU_TYPE"
  )
done
for bakasu_suffix in "" " + SUSFS" " + SUSFS + NoMount (experimental)" " + SUSFS + ZeroMount (experimental)"; do
  resolve_root_solution "BakaSU${bakasu_suffix}"
  bakasu_type="$KSU_TYPE"
  grep -Fxq "          - BakaSU${bakasu_suffix}" "$WORKFLOW_FILE" \
    || fail "workflow is missing BakaSU${bakasu_suffix}"
  legacy_suffix="$bakasu_suffix"
  [[ "$legacy_suffix" != " + SUSFS" ]] || legacy_suffix=" + susfs"
  resolve_root_solution "ReSukiSU${legacy_suffix}"
  assert_eq "$bakasu_type" "$KSU_TYPE" "legacy ReSukiSU${legacy_suffix} mapping"
  (
    # shellcheck source=../lib/ksu-setup.sh
    . "$KSU_SETUP_SCRIPT"
    KSU_COMMIT=1111111111111111111111111111111111111111
    setup_kernelsu_repo() {
      assert_eq "Baka-SU" "$1" "BakaSU checkout owner"
      assert_eq "BakaSU" "$2" "BakaSU checkout repository"
      assert_eq "$KSU_COMMIT" "$3" "BakaSU checkout exact commit"
    }
    install_ksu_variant "$KSU_TYPE"
  )
done
resolve_root_solution "KernelSU-Next + SUSFS"
assert_eq "KernelSU-Next-with-susfs" "$KSU_TYPE" "KernelSU-Next SUSFS root mapping"
resolve_root_solution "KernelSU-Next + SUSFS + NoMount (experimental)"
assert_eq "KernelSU-Next-with-susfs-nomount" "$KSU_TYPE" "KernelSU-Next NoMount root mapping"
resolve_root_solution "KernelSU-Next + SUSFS + ZeroMount (experimental)"
assert_eq "KernelSU-Next-with-susfs-zeromount" "$KSU_TYPE" "KernelSU-Next ZeroMount root mapping"
resolve_root_solution "BakaSU + SUSFS + NoMount (experimental)"
assert_eq "BakaSU-with-susfs-nomount" "$KSU_TYPE" "NoMount root mapping"
resolve_root_solution "SukiSU Ultra + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-KPM" "$KSU_TYPE" "KPM root mapping"
resolve_root_solution "SukiSU Ultra + SUSFS + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-KPM" "$KSU_TYPE" "SukiSU SUSFS/KPM root mapping"
resolve_root_solution "SukiSU Ultra + SUSFS + NoMount + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-nomount-KPM" "$KSU_TYPE" "SukiSU SUSFS/NoMount/KPM root mapping"
resolve_root_solution "SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-zeromount-KPM" "$KSU_TYPE" "SukiSU SUSFS/ZeroMount/KPM root mapping"
resolve_root_solution "BakaSU + SUSFS + ZeroMount (experimental)"
assert_eq "BakaSU-with-susfs-zeromount" "$KSU_TYPE" "BakaSU ZeroMount root mapping"
grep -Fq -- '- BakaSU + SUSFS + NoMount (experimental)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the NoMount root option"
grep -Fq -- '- KernelSU-Next + SUSFS' "$WORKFLOW_FILE" \
  || fail "workflow is missing the KernelSU-Next SUSFS root option"
grep -Fq -- '- KernelSU-Next + SUSFS + NoMount (experimental)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the KernelSU-Next NoMount root option"
grep -Fq -- '- Build all 3 featured SUSFS variants (batch)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the three-variant batch root option"
grep -Fq -- '- Build all 3 ZeroMount variants (batch)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the three-variant ZeroMount batch option"
grep -Fq 'name: Build ${{ matrix.root_solution }}' "$WORKFLOW_FILE" \
  || fail "workflow build job does not use the root-solution matrix"
grep -Fq '"SukiSU Ultra + SUSFS + NoMount + KPM (experimental)","BakaSU + SUSFS + NoMount (experimental)","KernelSU-Next + SUSFS + NoMount (experimental)"' "$WORKFLOW_FILE" \
  || fail "workflow featured SUSFS batch matrix does not contain all three NoMount variants"
grep -Fq '"SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)","BakaSU + SUSFS + ZeroMount (experimental)","KernelSU-Next + SUSFS + ZeroMount (experimental)"' "$WORKFLOW_FILE" \
  || fail "workflow batch matrix does not contain the three ZeroMount variants"
grep -Fq 'ARTIFACT_NAME="kernel-package-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-${KSU_TYPE}${ANDROID_VARIANT:+-${ANDROID_VARIANT}}"' "$SCRIPT_DIR/../set-build-metadata.sh" \
  || fail "workflow package artifact names must be unique across the batch matrix"
grep -Fq 'KSU_REPO="https://github.com/pershoot/KernelSU-Next.git"' "$RESOLVER_SCRIPT" \
  || fail "KernelSU-Next SUSFS must resolve the compatible dev-susfs fork"
grep -Fq 'KSU_REF="dev-susfs"' "$RESOLVER_SCRIPT" \
  || fail "KernelSU-Next SUSFS must resolve the dev-susfs branch"
grep -Fq 'KernelSU-Next-with-susfs|KernelSU-Next-with-susfs-nomount|KernelSU-Next-with-susfs-zeromount)' "$RESOLVER_SCRIPT" \
  || fail "resolver does not route the KernelSU-Next NoMount preset to the SUSFS-compatible fork"
grep -Fq '"KernelSU-Next-with-susfs"|"KernelSU-Next-with-susfs-nomount"|"KernelSU-Next-with-susfs-zeromount")' "$KSU_SETUP_SCRIPT" \
  || fail "KernelSU setup does not install the SUSFS-compatible fork for the NoMount preset"
grep -Fq -- '- SukiSU Ultra + KPM (experimental)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the KPM root option"
grep -Fq -- '- SukiSU Ultra + SUSFS + KPM (experimental)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the combined SukiSU SUSFS/KPM root option"
grep -Fq -- '- SukiSU Ultra + SUSFS + NoMount + KPM (experimental)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the combined SukiSU SUSFS/NoMount/KPM root option"
grep -Fq -- '- SukiSU Ultra + SUSFS + NoMount + KPM (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing the combined SukiSU SUSFS/NoMount/KPM preset"
grep -Fq -- '- KernelSU-Next + SUSFS + NoMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing KernelSU-Next NoMount"
grep -Fq -- '- integration: KernelSU-Next + SUSFS + ZeroMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing KernelSU-Next ZeroMount"
grep -Fq -- '- integration: BakaSU + SUSFS + ZeroMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing BakaSU ZeroMount"
grep -Fq -- '- SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing SukiSU ZeroMount"
grep -Fq 'SukiSU-Ultra-with-KPM|SukiSU-Ultra-with-susfs-KPM|SukiSU-Ultra-with-susfs-nomount-KPM|SukiSU-Ultra-with-susfs-zeromount-KPM)' "$RESOLVER_SCRIPT" \
  || fail "resolver does not route all SukiSU presets to SukiSU Ultra"
grep -Fq 'SUSFS_COMMIT="$(su_session_compatible_susfs_commit "$SUSFS_REF")"' "$RESOLVER_SCRIPT" \
  || fail "resolver does not use the su-session-compatible SUSFS commit map"
grep -Fq '"SukiSU-Ultra-with-KPM"|"SukiSU-Ultra-with-susfs-KPM"|"SukiSU-Ultra-with-susfs-nomount-KPM"|"SukiSU-Ultra-with-susfs-zeromount-KPM")' "$KSU_SETUP_SCRIPT" \
  || fail "KernelSU setup does not install SukiSU Ultra for all combined presets"
grep -Fq 'ZEROMOUNT_COMMIT="2978dcad87dc7055e2e4596c603313c553a9a4b4"' "$RESOLVER_SCRIPT" \
  || fail "ZeroMount patch source is not pinned to the tested commit"
for zeromount_tag in android13-5.10 android13-5.15 android14-5.15 android14-6.1; do
  [[ "$(zeromount_patch_sha256 "$zeromount_tag")" =~ ^[0-9a-f]{64}$ ]] \
    || fail "ZeroMount checksum mapping is missing for $zeromount_tag"
done
grep -Fq 'patch --dry-run --batch --forward --fuzz=3 -p1' "$ZEROMOUNT_SETUP_SCRIPT" \
  || fail "ZeroMount integration must validate the whole patch before applying it"
grep -Fq 'resolve_known_sukisu_susfs_rejects' "$SUSFS_APPLY_SCRIPT" \
  || fail "SUSFS integration is missing the guarded SukiSU drift resolver"
KSU_TYPE="SukiSU-Ultra-with-susfs-KPM"
is_sukisu_susfs_variant || fail "SukiSU SUSFS/KPM preset must allow guarded SUSFS drift repair"
KSU_TYPE="SukiSU-Ultra-with-susfs-nomount-KPM"
is_sukisu_susfs_variant || fail "SukiSU SUSFS/NoMount/KPM preset must allow guarded SUSFS drift repair"
KSU_TYPE="SukiSU-Ultra-with-susfs-zeromount-KPM"
is_sukisu_susfs_variant || fail "SukiSU SUSFS/ZeroMount/KPM preset must allow guarded SUSFS drift repair"
KSU_TYPE="SukiSU-Ultra-with-KPM"
if is_sukisu_susfs_variant; then
  fail "SukiSU KPM-only preset must not enter SUSFS drift repair"
fi
test -f "$SUKISU_SUSFS_COMPAT_PATCH" \
  || fail "SUSFS integration is missing the guarded SukiSU compatibility patch"
grep -Fq 'kernelsu-objs += infra/symbol_resolver.o' "$SUKISU_SUSFS_COMPAT_PATCH" \
  || fail "SukiSU SUSFS/KPM compatibility patch does not restore the symbol resolver object"
grep -Fq 'ksu_init_symbol_resolver();' "$SUKISU_SUSFS_COMPAT_PATCH" \
  && fail "SukiSU SUSFS/KPM compatibility patch must preserve, not duplicate, resolver initialization"
grep -Fq -- '-    ksu_late_loaded = (current->pid != 1);' "$SUKISU_SUSFS_COMPAT_PATCH" \
  || fail "SukiSU SUSFS/KPM compatibility patch does not remove stale late-load initialization"
grep -Fq -- '-bool ksu_bundled = false;' "$SUKISU_SUSFS_COMPAT_PATCH" \
  || fail "SukiSU SUSFS/KPM compatibility patch does not remove stale bundled state"
grep -Fq "ksu_(late_loaded|bundled)" "$SUSFS_APPLY_SCRIPT" \
  || fail "SukiSU SUSFS drift resolver does not reject stale late-load state"
test -f "$SUKISU_SUSFS_POLICY_COMPAT_PATCH" \
  || fail "SUSFS integration is missing the guarded SukiSU policy compatibility patch"
grep -Fq 'webview_zygote (controlled by feature policy)' "$SUKISU_SUSFS_POLICY_COMPAT_PATCH" \
  || fail "SukiSU policy compatibility patch does not resolve kernel umount drift"
grep -Fq 'ksu_get_manager_appid() == uid % PER_USER_RANGE' "$SUKISU_SUSFS_POLICY_COMPAT_PATCH" \
  || fail "SukiSU policy compatibility patch does not resolve allowlist drift"
grep -Fq 'kernel/feature/kernel_umount.c.rej' "$SUSFS_APPLY_SCRIPT" \
  || fail "SukiSU drift resolver does not guard the kernel umount reject"
grep -Fq 'kernel/policy/allowlist.c.rej' "$SUSFS_APPLY_SCRIPT" \
  || fail "SukiSU drift resolver does not guard the allowlist reject"
grep -Fq 'SukiSU KPM symbol resolver is not linked into kernelsu.o.' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM source verification does not check symbol resolver linkage"
grep -Fq '"${KSU_DRIVER_DIR}/kernelsu/"' "$COMPILE_SCRIPT" \
  || fail "KPM smoke compilation does not build the composite KernelSU object"
grep -Fq 'out/${KSU_DRIVER_DIR}/kernelsu/infra/symbol_resolver.o' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not inspect the compiled symbol resolver object"
grep -Fq 'local llvm_nm="${CLANG_ROOT:?}/llvm-nm"' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not use the active LTO-aware LLVM symbol tool"
grep -Fq 'toolchains/${CLANG_VERSION}/bin/llvm-nm' "$WORKFLOW_FILE" \
  || fail "workflow does not validate the KPM symbol inspection tool"
grep -Fq 'compiled symbol_resolver.o does not define find_kernel_symbol_exact' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not require a defined symbol resolver"
grep -Fq 'CONFIG_KPM CONFIG_KALLSYMS CONFIG_KALLSYMS_ALL' "${SCRIPT_DIR}/../lib/kernel-helpers.sh" \
  || fail "KPM preset is missing required config values"

resolve_clang_version "Recommended (auto-select based on branch)" "lineage-23.2"
assert_eq "clang-r563880c" "$CLANG_VERSION" "LineageOS 23.2 clang"
resolve_clang_version "Recommended (auto-select based on branch)" "main"
assert_eq "clang-r596125" "$CLANG_VERSION" "mainline clang"
for android17_branch in 17.0 17.1 lineage-24.0 seventeen seventeen-qpr1 android17; do
  resolve_clang_version "Recommended (auto-select based on branch)" "$android17_branch"
  assert_eq "clang-r584948" "$CLANG_VERSION" "$android17_branch clang"
  infer_android_versions "$android17_branch"
  assert_eq "17" "$SUPPORTED_ANDROID_VERSIONS" "$android17_branch Android version"
done
resolve_clang_version "clang-r584948 (Android 17 / crDroid 13 era)" 16.0
assert_eq "clang-r584948" "$CLANG_VERSION" "manual crDroid 13 compiler override"
for older_branch in 13.0 14.0 15.0 16.0; do
  infer_android_versions "$older_branch"
  assert_eq "${older_branch%%.*}" "$SUPPORTED_ANDROID_VERSIONS" "$older_branch Android version"
done
resolve_clang_version "Recommended (auto-select based on branch)" 16.0
assert_eq "clang-r563880c" "$CLANG_VERSION" "retained crDroid 12 compiler"

resolve_susfs_settings sm8550 lineage-20.0
assert_eq "gki-android13-5.15" "$SUSFS_REF" "Android 13 susfs"
resolve_susfs_settings sm8550 lineage-23.2
assert_eq "gki-android14-5.15" "$SUSFS_REF" "Android 16 susfs"
resolve_susfs_settings sm7550 lineage-23.0
assert_eq "gki-android14-5.15" "$SUSFS_REF" "Nord CE4 susfs"
for crdroid_soc in sm7550 sm8550 sm8650; do
  resolve_susfs_settings "$crdroid_soc" 17.0
  if [[ "$crdroid_soc" == sm8650 ]]; then
    assert_eq "gki-android14-6.1" "$SUSFS_REF" "crDroid 13 OnePlus 12 GKI base"
  else
    assert_eq "gki-android14-5.15" "$SUSFS_REF" "crDroid 13 $crdroid_soc GKI base"
  fi
  [[ "$(zeromount_patch_sha256 "${SUSFS_REF#gki-}")" =~ ^[0-9a-f]{64}$ ]] \
    || fail "crDroid 13 $crdroid_soc ZeroMount patch mapping"
done
assert_eq "7b08b969e3577d282b352a267cb343b02b707d2a" \
  "$(su_session_compatible_susfs_commit gki-android13-5.10)" "SukiSU Android 13 5.10 SUSFS pin"
assert_eq "adaef1c599e770707311ad36b015a0de3f30ac28" \
  "$(su_session_compatible_susfs_commit gki-android13-5.15)" "SukiSU Android 13 5.15 SUSFS pin"
assert_eq "ffa69590787d097f54cb60ed79fa6fd5e285bb41" \
  "$(su_session_compatible_susfs_commit gki-android14-5.15)" "SukiSU Android 14 5.15 SUSFS pin"
assert_eq "2e9f720d3af25e2c6678633cc5be82edae9708b3" \
  "$(su_session_compatible_susfs_commit gki-android14-6.1)" "SukiSU Android 14 6.1 SUSFS pin"
if su_session_compatible_susfs_commit unsupported >/dev/null 2>&1; then
  fail "unknown SukiSU SUSFS branches must not silently fall back to HEAD"
fi
version_is_at_least 2.3.0 2.3.0 || fail "SUSFS minimum version equality"
version_is_at_least 2.3.1 2.3.0 || fail "SUSFS newer version acceptance"
if version_is_at_least 2.2.9 2.3.0; then
  fail "SUSFS old version rejection"
fi

infer_android_versions oneplus/sm8550_v_15.0.0_oneplus11
assert_eq "15" "$SUPPORTED_ANDROID_VERSIONS" "OnePlus Android 15 detection"
infer_android_versions sixteen-qpr2
assert_eq "16" "$SUPPORTED_ANDROID_VERSIONS" "Android 16 development detection"

ANYKERNEL_FIXTURE="$(mktemp)"
UPDATE_BINARY_FIXTURE="$(mktemp)"
APP_STAGING_FIXTURE="$(mktemp)"
KPM_CONFIG_FIXTURE="$(mktemp)"
KSUN_NOMOUNT_CONFIG_FIXTURE="$(mktemp)"
ZEROMOUNT_CONFIG_FIXTURE="$(mktemp)"
ZEROMOUNT_FIXTURE_DIR="$(mktemp -d)"
MODULE_CONFIG_FIXTURE="$(mktemp)"
SCMVERSION_FIXTURE="$(mktemp)"
KPM_VERIFY_FIXTURE="$(mktemp -d)"
NOMOUNT_FIXTURE_DIR="$(mktemp -d)"
EXTRACT_CERT_FIXTURE_DIR="$(mktemp -d)"
ANYKERNEL_CACHE_FIXTURE_DIR="$(mktemp -d)"
ANYKERNEL_PACKAGE_FIXTURE_DIR="$(mktemp -d)"
ANYKERNEL_SLOT_FIXTURE_DIR="$(mktemp -d)"
SUSFS_VENDOR_FIXTURE_DIR="$(mktemp -d)"
RESOLVER_FIXTURE_DIR="$(mktemp -d)"
trap 'rm -f "$ANYKERNEL_FIXTURE" "$UPDATE_BINARY_FIXTURE" "$APP_STAGING_FIXTURE" "$KPM_CONFIG_FIXTURE" "$KSUN_NOMOUNT_CONFIG_FIXTURE" "$ZEROMOUNT_CONFIG_FIXTURE" "$MODULE_CONFIG_FIXTURE" "$SCMVERSION_FIXTURE"; rm -rf "$KPM_VERIFY_FIXTURE" "$NOMOUNT_FIXTURE_DIR" "$ZEROMOUNT_FIXTURE_DIR" "$EXTRACT_CERT_FIXTURE_DIR" "$ANYKERNEL_CACHE_FIXTURE_DIR" "$ANYKERNEL_PACKAGE_FIXTURE_DIR" "$ANYKERNEL_SLOT_FIXTURE_DIR" "$SUSFS_VENDOR_FIXTURE_DIR" "$RESOLVER_FIXTURE_DIR"' EXIT

# Reproduce the Telegram report: LineageOS + manual seventeen must identify the
# missing branch immediately, including when only the modules branch is absent.
(
  export BRANCH_FIXTURE="$RESOLVER_FIXTURE_DIR"
  git() {
    if [[ "$1" != ls-remote ]]; then
      command git "$@"
      return
    fi
    printf '%s\n' "$*" >> "$BRANCH_FIXTURE/git.log"
    case "$BRANCH_FAILURE" in
      kernel) return 2 ;;
      modules) [[ "$*" != *-modules.git* ]] || return 2 ;;
      network) echo 'fatal: unable to access remote' >&2; return 128 ;;
    esac
    printf '%s\t%s\n' 1111111111111111111111111111111111111111 "${@: -1}"
  }
  sleep() { :; }
  export -f git sleep
  for BRANCH_FAILURE in kernel modules network; do
    export BRANCH_FAILURE
    : > "$BRANCH_FIXTURE/git.log"
    : > "$BRANCH_FIXTURE/env"
    branch=lineage-24.0
    [[ "$BRANCH_FAILURE" != kernel ]] || branch=seventeen
    if INPUT_BUILD_PROFILE="SM8550 | OnePlus 11 / 12R | LineageOS (recommended)" \
      INPUT_BRANCH_MODE="I want to select the branch myself" \
      INPUT_KERNEL_BRANCH="$branch" \
      INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)" \
      INPUT_ROOT_SOLUTION="KernelSU-Next + SUSFS + NoMount (experimental)" \
      INPUT_BUILD_MODE="Full build (artifact only)" \
      GITHUB_ENV="$BRANCH_FIXTURE/env" \
      GITHUB_OUTPUT="$BRANCH_FIXTURE/output" \
      GITHUB_STEP_SUMMARY="$BRANCH_FIXTURE/summary" \
      bash "$RESOLVER_SCRIPT" > "$BRANCH_FIXTURE/log" 2>&1; then
      fail "resolver accepted $BRANCH_FAILURE branch lookup failure"
    fi
    [[ ! -s "$BRANCH_FIXTURE/env" ]] || fail "failed resolver exported a partial profile"
    if grep -Eq 'KernelSU|susfs4ksu|nomount' "$BRANCH_FIXTURE/git.log"; then
      fail "invalid source branches must fail before optional dependency lookups"
    fi
    if [[ "$BRANCH_FAILURE" == network ]]; then
      assert_eq 5 "$(wc -l < "$BRANCH_FIXTURE/git.log" | tr -d ' ')" "network retry count"
      grep -Fq 'check the upstream connection and repository access' "$BRANCH_FIXTURE/log" \
        || fail "network failure must remain distinguishable from a missing branch"
    else
      expected_calls=1
      expected_repo=https://github.com/LineageOS/android_kernel_oneplus_sm8550.git
      if [[ "$BRANCH_FAILURE" == modules ]]; then
        expected_calls=2
        expected_repo=https://github.com/LineageOS/android_kernel_oneplus_sm8550-modules.git
      fi
      assert_eq "$expected_calls" "$(wc -l < "$BRANCH_FIXTURE/git.log" | tr -d ' ')" "missing branch lookup count"
      grep -Fq "Branch '$branch' was not found in $expected_repo" "$BRANCH_FIXTURE/log" \
        || fail "missing branch diagnostic must name the branch and repository"
      grep -Fq 'Use the recommended branch automatically' "$BRANCH_FIXTURE/log" \
        || fail "missing branch diagnostic must explain automatic selection"
    fi
  done
)

# Exercise the real resolver with offline upstream refs, including a default
# branch migration to 17.0 and an explicit selection of the older 16.0 branch.
mkdir -p "$RESOLVER_FIXTURE_DIR/bin"
cat > "$RESOLVER_FIXTURE_DIR/bin/git" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" != ls-remote ]]; then
  exec "${RESOLVER_REAL_GIT:?}" "$@"
fi
if [[ "$2" == --symref ]]; then
  printf 'ref: refs/heads/17.0\tHEAD\n'
  exit 0
fi
commit=1111111111111111111111111111111111111111
for argument in "$@"; do
  if [[ "$argument" == *-modules.git ]]; then
    commit=2222222222222222222222222222222222222222
  elif [[ "$argument" == https://github.com/LyraVoid/FinaSU.git ]]; then
    echo 'FinaSU must use the reviewed release pin, not resolve a floating branch' >&2
    exit 2
  fi
done
printf '%s\trefs/heads/%s\n' "$commit" "${@: -1}"
EOF
chmod +x "$RESOLVER_FIXTURE_DIR/bin/git"
RESOLVER_REAL_GIT="$(command -v git)"

official_12r_branch=oneplus/sm8550_b_16.0.0_oneplus_12r
: > "$RESOLVER_FIXTURE_DIR/env"
PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
  INPUT_BUILD_PROFILE='SM8550 | OnePlus 12R | OnePlus official' \
  INPUT_BRANCH_MODE='Use the recommended branch automatically' \
  INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Patch/config validation only' \
  INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
  GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
  GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" bash "$RESOLVER_SCRIPT"
for expected_field in PROFILE_ID=sm8550-oneplus12r-official 'DEVICE_NAMES=aston OP5D35L1' \
    SOURCE_LAYOUT=oneplus-official SUPPORTED_ANDROID_VERSIONS=16 CLANG_VERSION=clang-r563880c \
    KERNEL_REPO=https://github.com/OnePlusOSS/android_kernel_oneplus_sm8550.git \
    MODULES_REPO=https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550.git \
    "KERNEL_BRANCH=$official_12r_branch" "MODULES_BRANCH=$official_12r_branch"; do
  grep -Fxq "$expected_field" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "OnePlus 12R official resolver missing $expected_field"
done
if INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 | OnePlus official' \
  INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH="$official_12r_branch" \
  INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Patch/config validation only' \
  INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
  GITHUB_ENV=/dev/null GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null \
    bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" 2>&1; then
  fail 'OnePlus 11 official profile accepted the 12R branch'
fi
grep -Fq 'Select the OnePlus 12R official profile' "$RESOLVER_FIXTURE_DIR/log" \
  || fail 'OnePlus 12R branch rejection did not identify the correct profile'

# Verify FinaSU uses its own resolved commit and leaves patch dependencies empty.
: > "$RESOLVER_FIXTURE_DIR/env"
PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" \
RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)' \
INPUT_BRANCH_MODE=manual \
INPUT_KERNEL_BRANCH=lineage-23.0 \
INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
INPUT_ROOT_SOLUTION='FinaSU (experimental)' \
INPUT_BUILD_MODE='Patch/config validation only' \
GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" \
GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
  bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log"
for expected_field in \
  KSU_TYPE=FinaSU KSU_REPO=https://github.com/LyraVoid/FinaSU.git "KSU_REF=$FINASU_RELEASE" \
  "KSU_COMMIT=$FINASU_COMMIT" \
  SUSFS_COMMIT= NOMOUNT_COMMIT= ZEROMOUNT_COMMIT=; do
  grep -Fxq "$expected_field" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "FinaSU resolver missing $expected_field"
done

for finasu_choice in 'FinaSU + SUSFS (experimental)' 'FinaSU + NoMount (experimental)' \
  'FinaSU + SUSFS + NoMount (experimental)'; do
  for finasu_soc in sm8450 sm8550 sm8650; do
    finasu_profile='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)'
    [[ "$finasu_soc" != sm8450 ]] || finasu_profile='SM8450 | OnePlus 10T / Ace Pro | LineageOS community'
    [[ "$finasu_soc" != sm8650 ]] || finasu_profile='SM8650 | OnePlus 12 | LineageOS (recommended)'
    : > "$RESOLVER_FIXTURE_DIR/env"
    PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" \
    RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
    INPUT_BUILD_PROFILE="$finasu_profile" INPUT_BRANCH_MODE=manual \
    INPUT_KERNEL_BRANCH=lineage-23.0 \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    INPUT_ROOT_SOLUTION="$finasu_choice" INPUT_BUILD_MODE='Patch/config validation only' \
    GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
    GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
      bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log"
    expected_susfs='' expected_nomount=''
    if [[ "$finasu_choice" == *SUSFS* ]]; then
      resolve_susfs_settings "$finasu_soc" lineage-23.0
      expected_susfs="$(finasu_susfs_commit "$SUSFS_REF")"
    fi
    [[ "$finasu_choice" != *NoMount* ]] || expected_nomount="$FINASU_COMMIT"
    grep -Fxq "SUSFS_COMMIT=$expected_susfs" "$RESOLVER_FIXTURE_DIR/env" || fail 'FinaSU SUSFS pin'
    grep -Fxq "NOMOUNT_COMMIT=$expected_nomount" "$RESOLVER_FIXTURE_DIR/env" || fail 'FinaSU NoMount pin'
    grep -Fxq "KSU_COMMIT=$FINASU_COMMIT" "$RESOLVER_FIXTURE_DIR/env" || fail 'FinaSU source pin'
  done
done

for mount_variant in NoMount ZeroMount; do
  expected_driver=56ae6ae415f7ccf7e2ef868a6483c92534e9f951
  expected_susfs="$(susfs_v24_commit gki-android14-5.15)"
  expected_floor=2.4.0
  if [[ "$mount_variant" == ZeroMount ]]; then
    expected_driver=83349468baf83112f7ed327d6f41ed443f443058
    expected_susfs="$(kernelsu_next_zeromount_susfs_commit gki-android14-5.15)"
    expected_floor=2.3.0
  fi
  : > "$RESOLVER_FIXTURE_DIR/env"
  PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
  INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)' \
  INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH=lineage-23.0 \
  INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
  INPUT_ROOT_SOLUTION="KernelSU-Next + SUSFS + $mount_variant (experimental)" \
  INPUT_BUILD_MODE='Patch/config validation only' \
  GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
  GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
    bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log"
  grep -Fxq "KSU_COMMIT=$expected_driver" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "KernelSU-Next $mount_variant driver pin"
  grep -Fxq "SUSFS_COMMIT=$expected_susfs" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "KernelSU-Next $mount_variant SUSFS pin"
  grep -Fxq "SUSFS_MIN_VERSION=$expected_floor" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "KernelSU-Next $mount_variant SUSFS version floor"
done

for crdroid_profile in \
  "SM7550 | OnePlus Nord CE4 | crDroid (recommended for crDroid)" \
  "SM8550 | OnePlus 11 / 12R | crDroid" \
  "SM8650 | OnePlus 12 | crDroid"; do
  resolve_build_profile "$crdroid_profile"
  for resolver_case in automatic-17 manual-17 manual-16 batch-16 batch-17; do
    resolver_mode="I want to select the branch myself"
    resolver_branch=17.0
    expected_android=17
    expected_clang=clang-r584948
    resolver_batch=0
    [[ "$resolver_case" != batch-* ]] || resolver_batch=1
    if [[ "$resolver_case" == automatic-17 ]]; then
      resolver_mode="Use the recommended branch automatically"
      resolver_branch=""
    elif [[ "$resolver_case" == manual-16 || "$resolver_case" == batch-16 ]]; then
      resolver_branch=16.0
      expected_android=16
      expected_clang=clang-r563880c
    fi
    expected_branch="${resolver_branch:-17.0}"
    : > "$RESOLVER_FIXTURE_DIR/env"
    : > "$RESOLVER_FIXTURE_DIR/output"
    : > "$RESOLVER_FIXTURE_DIR/summary"
    PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" \
    RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
    INPUT_BUILD_PROFILE="$crdroid_profile" \
    INPUT_BRANCH_MODE="$resolver_mode" \
    INPUT_KERNEL_BRANCH="$resolver_branch" \
    INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)" \
    INPUT_ROOT_SOLUTION="No root changes" \
    INPUT_ANDROID_BATCH_BUILD="$resolver_batch" \
    INPUT_BUILD_MODE="Patch/config validation only" \
    INPUT_ROM_GKI_MODULE_COMPAT="Strict GKI module checks (default)" \
    GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" \
    GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
    GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
      bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" \
      || fail "$crdroid_profile $resolver_case resolver failed"
    for expected_field in \
      "PROFILE_ID=$PROFILE_ID" \
      "KERNEL_REPO=https://github.com/crdroidandroid/android_kernel_oneplus_${UPSTREAM_SOC}.git" \
      "MODULES_REPO=https://github.com/crdroidandroid/android_kernel_oneplus_${UPSTREAM_SOC}-modules.git" \
      "KERNEL_BRANCH=$expected_branch" "MODULES_BRANCH=$expected_branch" \
      "KERNEL_COMMIT=1111111111111111111111111111111111111111" \
      "MODULES_COMMIT=2222222222222222222222222222222222222222" \
      "CLANG_VERSION=$expected_clang" "SUPPORTED_ANDROID_VERSIONS=$expected_android" \
      "ANDROID_BATCH_BUILD=$resolver_batch" \
      "KERNEL_MAKE_FLAGS=$KERNEL_MAKE_FLAGS"; do
      grep -Fxq "$expected_field" "$RESOLVER_FIXTURE_DIR/env" \
        || fail "$crdroid_profile $resolver_case missing $expected_field"
    done
    grep -Fxq "supported_android_versions=$expected_android" "$RESOLVER_FIXTURE_DIR/output" \
      || fail "$crdroid_profile $resolver_case output Android version"
    grep -Fq "Android package check: $expected_android" "$RESOLVER_FIXTURE_DIR/summary" \
      || fail "$crdroid_profile $resolver_case summary Android version"
    if grep -Eq '::warning::|disabled' "$RESOLVER_FIXTURE_DIR/log"; then
      fail "$crdroid_profile $resolver_case emitted an unexpected warning"
    fi
  done
done

# Verify historical source pins survive even when branch heads have advanced.
pinned_kernel=3333333333333333333333333333333333333333
pinned_modules=4444444444444444444444444444444444444444
for pin_case in valid missing-modules wrong-branch; do
  source_pins="$pinned_kernel $pinned_modules"
  pin_branch=16.0
  case "$pin_case" in
    missing-modules) source_pins="$pinned_kernel" ;;
    wrong-branch) pin_branch=17.0 ;;
  esac
  : > "$RESOLVER_FIXTURE_DIR/env"
  if PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
    INPUT_BUILD_PROFILE='SM8650 | OnePlus 12 | crDroid' \
    INPUT_BRANCH_MODE='I want to select the branch myself' INPUT_KERNEL_BRANCH="$pin_branch" \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Patch/config validation only' \
    INPUT_ROM_GKI_MODULE_COMPAT='Use existing ROM system_dlkm modules (experimental)' \
    INPUT_OP12_A16_SOURCE_COMMITS="$source_pins" \
    GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
    GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
      bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" 2>&1; then
    [[ "$pin_case" == valid ]] || fail "resolver accepted invalid source pins: $pin_case"
    for expected_field in "KERNEL_COMMIT=$pinned_kernel" "MODULES_COMMIT=$pinned_modules" \
      KERNEL_BRANCH=16.0 MODULES_BRANCH=16.0 ROM_GKI_MODULE_COMPAT=1; do
      grep -Fxq "$expected_field" "$RESOLVER_FIXTURE_DIR/env" || fail "source pins missing $expected_field"
    done
  else
    [[ "$pin_case" != valid ]] || fail 'resolver rejected valid OP12 Android 16 source pins'
    [[ ! -s "$RESOLVER_FIXTURE_DIR/env" ]] || fail 'invalid source pins exported a partial profile'
  fi
done

# A batch job must not silently resolve a non-crDroid source to another Android
# version, or accept a forgotten matrix expansion.
for invalid_batch_case in unsupported-profile unexpanded-mode invalid-flag; do
  invalid_profile='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)'
  invalid_mode=manual
  invalid_flag=1
  if [[ "$invalid_batch_case" == unexpanded-mode ]]; then
    invalid_profile='SM8550 | OnePlus 11 / 12R | crDroid'
    invalid_mode='Build Android 16 + 17 (crDroid batch)'
  elif [[ "$invalid_batch_case" == invalid-flag ]]; then
    invalid_flag=2
  fi
  : > "$RESOLVER_FIXTURE_DIR/env"
  if INPUT_BUILD_PROFILE="$invalid_profile" INPUT_BRANCH_MODE="$invalid_mode" \
    INPUT_KERNEL_BRANCH=16.0 INPUT_ANDROID_BATCH_BUILD="$invalid_flag" \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Patch/config validation only' \
    GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
    GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
      bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" 2>&1; then
    fail "resolver accepted invalid Android batch case: $invalid_batch_case"
  fi
  [[ ! -s "$RESOLVER_FIXTURE_DIR/env" ]] || fail 'invalid Android batch exported a partial profile'
done

# SUSFS variants retain tested root revisions while other presets follow main.
for suki_preset in \
  'SukiSU Ultra + KPM (experimental)' \
  'SukiSU Ultra + SUSFS + KPM (experimental)' \
  'SukiSU Ultra + SUSFS + NoMount + KPM (experimental)' \
  'SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)' \
  'ReSukiSU' \
  'ReSukiSU + susfs' \
  'ReSukiSU + SUSFS + NoMount (experimental)' \
  'ReSukiSU + SUSFS + ZeroMount (experimental)'; do
  : > "$RESOLVER_FIXTURE_DIR/env"
  PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" \
  RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
  INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid' \
  INPUT_BRANCH_MODE='Use the recommended branch automatically' \
  INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
  INPUT_ROOT_SOLUTION="$suki_preset" \
  INPUT_BUILD_MODE='Patch/config validation only' \
  GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" \
  GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
  GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
    bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log"
  case "$suki_preset" in
    *ZeroMount*)
      grep -Fxq 'SUSFS_MIN_VERSION=2.3.0' "$RESOLVER_FIXTURE_DIR/env"
      grep -Fxq "SUSFS_COMMIT=$(su_session_compatible_susfs_commit gki-android14-5.15)" "$RESOLVER_FIXTURE_DIR/env"
      ;;
    *SUSFS*|*susfs*)
      grep -Fxq 'SUSFS_MIN_VERSION=2.4.0' "$RESOLVER_FIXTURE_DIR/env"
      grep -Fxq "SUSFS_COMMIT=$(susfs_v24_commit gki-android14-5.15)" "$RESOLVER_FIXTURE_DIR/env"
      ;;
  esac
  case "$suki_preset" in
    ReSukiSU*ZeroMount*) expected_commit=fa8311f632a215b5381ec644627c6198d1e8a13e ;;
    ReSukiSU*SUSFS*|ReSukiSU*susfs*) expected_commit=ed3c98302882e9e47b03e71586962d9dd4d151ec ;;
    ReSukiSU) expected_commit=1111111111111111111111111111111111111111 ;;
    *ZeroMount*) expected_commit=7fbbb1f12e2410b69c8ebf958be84f165b8d0c93 ;;
    *SUSFS*) expected_commit=5a3ec4145059ed2c4f22c70a16a28a616e104c33 ;;
    *) expected_commit=c60f21b9e00e35e898f8d21e0612465b76b9beec ;;
  esac
  grep -Fxq "KSU_COMMIT=$expected_commit" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "$suki_preset did not resolve the expected driver commit"
done

# Exercise the real resolver with deterministic refs, including legacy inputs.
(
  export BAKASU_RESOLVER_FIXTURE="${NOMOUNT_FIXTURE_DIR}/bakasu-resolver"
  mkdir -p "$BAKASU_RESOLVER_FIXTURE"
  git() {
    if [[ "$1" == ls-remote ]]; then
      printf '%s\n' "$*" >> "$BAKASU_RESOLVER_FIXTURE/git.log"
      printf '%s\t%s\n' 1111111111111111111111111111111111111111 refs/heads/main
    else
      command git "$@"
    fi
  }
  export -f git
  bakasu_profiles=(
    "SM8450 | OnePlus 10T / Ace Pro | LineageOS community"
    "SM8550 | OnePlus 11 / 12R | LineageOS (recommended)"
    "SM8550 | OnePlus 11 / 12R | LineageOS (recommended)"
    "SM8650 | OnePlus 12 | LineageOS (recommended)"
  )
  bakasu_branches=(lineage-20 lineage-20 lineage-23.0 lineage-23.0)
  bakasu_susfs_refs=(gki-android13-5.10 gki-android13-5.15 gki-android14-5.15 gki-android14-6.1)
  for target in "${!bakasu_profiles[@]}"; do
    for root_name in BakaSU ReSukiSU; do
      for suffix in "" " + SUSFS" " + SUSFS + NoMount (experimental)" " + SUSFS + ZeroMount (experimental)"; do
        [[ "$root_name$suffix" != "ReSukiSU + SUSFS" ]] || suffix=" + susfs"
        resolve_root_solution "$root_name$suffix"
        : > "$BAKASU_RESOLVER_FIXTURE/git.log"
        : > "$BAKASU_RESOLVER_FIXTURE/env"
        INPUT_BUILD_PROFILE="${bakasu_profiles[$target]}" \
          INPUT_BRANCH_MODE="manual" \
          INPUT_KERNEL_BRANCH="${bakasu_branches[$target]}" \
          INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)" \
          INPUT_ROOT_SOLUTION="$root_name$suffix" \
          INPUT_BUILD_MODE="Patch/config validation only" \
          GITHUB_ENV="$BAKASU_RESOLVER_FIXTURE/env" \
          GITHUB_OUTPUT="$BAKASU_RESOLVER_FIXTURE/output" \
          GITHUB_STEP_SUMMARY="$BAKASU_RESOLVER_FIXTURE/summary" \
          bash "$RESOLVER_SCRIPT" > "$BAKASU_RESOLVER_FIXTURE/log"
        grep -Fxq "KSU_TYPE=$KSU_TYPE" "$BAKASU_RESOLVER_FIXTURE/env" \
          || fail "resolver did not normalize $root_name$suffix"
        grep -Fxq 'KSU_REPO=https://github.com/Baka-SU/BakaSU.git' "$BAKASU_RESOLVER_FIXTURE/env" \
          || fail "resolver did not use the canonical BakaSU repository"
        if [[ "$KSU_TYPE" == *susfs* ]]; then
          susfs_ref="${bakasu_susfs_refs[$target]}"
          if [[ "$KSU_TYPE" == *zeromount ]]; then
            expected_version=2.3.0
            expected_commit=fa8311f632a215b5381ec644627c6198d1e8a13e
            expected_susfs="$(su_session_compatible_susfs_commit "$susfs_ref")"
          else
            expected_version=2.4.0
            expected_commit=ed3c98302882e9e47b03e71586962d9dd4d151ec
            expected_susfs="$(susfs_v24_commit "$susfs_ref")"
          fi
          grep -Fxq "SUSFS_MIN_VERSION=$expected_version" "$BAKASU_RESOLVER_FIXTURE/env"
          grep -Fxq "KSU_COMMIT=$expected_commit" "$BAKASU_RESOLVER_FIXTURE/env"
          grep -Fxq "SUSFS_REF=$susfs_ref" "$BAKASU_RESOLVER_FIXTURE/env"
          grep -Fxq "SUSFS_COMMIT=$expected_susfs" "$BAKASU_RESOLVER_FIXTURE/env"
          if grep -Fq 'https://gitlab.com/simonpunk/susfs4ksu.git' "$BAKASU_RESOLVER_FIXTURE/git.log"; then
            fail "pinned BakaSU SUSFS presets must not resolve the latest SUSFS branch"
          fi
          if grep -Fq 'https://github.com/Baka-SU/BakaSU.git' "$BAKASU_RESOLVER_FIXTURE/git.log"; then
            fail "pinned BakaSU SUSFS presets must not resolve a moving branch"
          fi
        else
          grep -Fxq 'KSU_COMMIT=1111111111111111111111111111111111111111' "$BAKASU_RESOLVER_FIXTURE/env" \
            || fail "resolver did not resolve the BakaSU commit"
          grep -Fxq 'ls-remote --exit-code https://github.com/Baka-SU/BakaSU.git refs/heads/main' \
            "$BAKASU_RESOLVER_FIXTURE/git.log" \
            || fail "resolver did not look up the BakaSU main branch"
        fi
        if grep -Fq 'github.com/ReSukiSU/' "$BAKASU_RESOLVER_FIXTURE/git.log"; then
          fail "resolver still contacts the old ReSukiSU repository"
        fi
      done
    done
  done
)

# Reproduce the final-link failure with real objects: private SELinux helpers
# cannot satisfy external hooks, and the old driver has no preinit entrypoints.
(
  hook_fixture="${NOMOUNT_FIXTURE_DIR}/susfs-hook-linkage"
  mkdir -p "$hook_fixture/toolchain" "$hook_fixture/out/fs" \
    "$hook_fixture/out/security/selinux/ss" "$hook_fixture/out/drivers/kernelsu"
  cd "$hook_fixture"
  CLANG_ROOT="$hook_fixture/toolchain"
  KSU_DRIVER_DIR=drivers
  ln -s "$(command -v nm)" "$CLANG_ROOT/llvm-nm"
  hook_cc=(cc)
  if [[ "$(uname -s)" == Darwin ]]; then
    # Match the kernel's ELF symbol names; Mach-O prefixes C symbols with '_',
    # which would let the missing-hook negative test pass without checking them.
    hook_cc+=(--target=aarch64-linux-gnu)
  fi
  cat > provider.c <<'EOF'
void ksu_handle_execveat(void) {}
void ksu_handle_selinux_setprocattr(void) {}
__attribute__((used)) static void my_write_context(void) {}
__attribute__((used)) static void my_write_access(void) {}
EOF
  "${hook_cc[@]}" -c provider.c -o out/drivers/kernelsu/provider.o
  printf '%s\n' 'void susfs_init(void) {}' > susfs.c
  "${hook_cc[@]}" -c susfs.c -o out/fs/susfs.o
  printf '%s\n' 'extern void ksu_handle_execveat(void);' \
    'void exec_hook(void) { ksu_handle_execveat(); }' > caller.c
  "${hook_cc[@]}" -c caller.c -o out/fs/exec.o
  printf '%s\n' 'void local_selinux_hook(void) {}' > caller.c
  "${hook_cc[@]}" -c caller.c -o out/security/selinux/hooks.o
  printf '%s\n' 'extern void susfs_security_context_to_sid(void);' \
    'void selinuxfs_hook(void) { susfs_security_context_to_sid(); }' > caller.c
  "${hook_cc[@]}" -c caller.c -o out/security/selinux/selinuxfs.o
  printf '%s\n' 'void susfs_security_context_to_sid(void) {}' > services.c
  "${hook_cc[@]}" -c services.c -o out/security/selinux/ss/services.o
  verify_susfs_hook_linkage >/dev/null \
    || fail "SUSFS hook linkage rejected a definition from SELinux services.o"
  cat > caller.c <<'EOF'
extern void ksu_preinit_handle_post_execveat(void), ksu_setup_preinit_file(void);
extern void my_setprocattr(void), my_write_context(void), my_write_access(void);
void incompatible_hooks(void) {
  ksu_preinit_handle_post_execveat(); ksu_setup_preinit_file();
  my_setprocattr(); my_write_context(); my_write_access();
}
EOF
  "${hook_cc[@]}" -c caller.c -o out/fs/exec.o
  if verify_susfs_hook_linkage > missing.log 2>&1; then
    fail "SUSFS hook validation accepted the five unresolved symbols from run 39396003516"
  fi
  for missing_hook in ksu_preinit_handle_post_execveat ksu_setup_preinit_file \
    my_setprocattr my_write_context my_write_access; do
    grep -Fxq "$missing_hook" missing.log || fail "missing hook was not reported: $missing_hook"
  done
  cat > provider.c <<'EOF'
void ksu_preinit_handle_post_execveat(void) {}
void ksu_setup_preinit_file(void) {}
void my_setprocattr(void) {}
void my_write_context(void) {}
void my_write_access(void) {}
EOF
  "${hook_cc[@]}" -c provider.c -o out/drivers/kernelsu/provider.o
  verify_susfs_hook_linkage >/dev/null \
    || fail "SUSFS hook validation rejected global definitions of the required hooks"
)

mkdir -p "$ZEROMOUNT_FIXTURE_DIR/fs"
cat > "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" <<'EOF'
static int vfs_statx(int dfd, const char __user *filename, int flags,
		     struct kstat *stat, u32 request_mask)
{
	int error;
#ifdef CONFIG_KSU_SUSFS
#ifdef CONFIG_ZEROMOUNT
	if (filename)
		return zeromount_stat_hook(dfd, filename, stat, request_mask, flags);
#endif

	struct filename *fname = NULL;
#endif
	return error;
}
EOF
repair_zeromount_stat_declaration "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" >/dev/null
ZEROMOUNT_DECLARATION_LINE="$(grep -nF $'\tstruct filename *fname = NULL;' "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" | cut -d: -f1)"
ZEROMOUNT_HOOK_LINE="$(sed -n '/^static int vfs_statx(/,$p' "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" | awk '/^#ifdef CONFIG_ZEROMOUNT$/ && !found++ {print NR}')"
(( ZEROMOUNT_DECLARATION_LINE < ZEROMOUNT_HOOK_LINE )) \
  || fail "ZeroMount compatibility repair did not move the declaration before executable code"
ZEROMOUNT_REPAIRED_HASH="$(sha256sum "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" | cut -d' ' -f1)"
repair_zeromount_stat_declaration "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" >/dev/null
assert_eq \
  "$ZEROMOUNT_REPAIRED_HASH" \
  "$(sha256sum "$ZEROMOUNT_FIXTURE_DIR/fs/stat.c" | cut -d' ' -f1)" \
  "ZeroMount declaration repair idempotence"
cat > "$ZEROMOUNT_FIXTURE_DIR/fs/stat-6.1.c" <<'EOF'
static int vfs_statx(int dfd, struct filename *filename, int flags,
		     struct kstat *stat, u32 request_mask)
{
	int error;
#ifdef CONFIG_ZEROMOUNT
	if (filename)
		return zeromount_stat_hook(dfd, filename, stat, request_mask, flags);
#endif
	return error;
}
EOF
ZEROMOUNT_61_HASH="$(sha256sum "$ZEROMOUNT_FIXTURE_DIR/fs/stat-6.1.c" | cut -d' ' -f1)"
repair_zeromount_stat_declaration "$ZEROMOUNT_FIXTURE_DIR/fs/stat-6.1.c" >/dev/null
assert_eq \
  "$ZEROMOUNT_61_HASH" \
  "$(sha256sum "$ZEROMOUNT_FIXTURE_DIR/fs/stat-6.1.c" | cut -d' ' -f1)" \
  "ZeroMount 6.1 declaration-free compatibility"

mkdir -p "$SUSFS_VENDOR_FIXTURE_DIR/fs" "$SUSFS_VENDOR_FIXTURE_DIR/mm"
cat > "$SUSFS_VENDOR_FIXTURE_DIR/fs/namespace.c" <<'EOF'
#include <linux/mnt_idmapping.h>

#include "pnode.h"
#include "internal.h"

/* Maximum number of mounts in a mount namespace */
EOF
cat > "$SUSFS_VENDOR_FIXTURE_DIR/fs/super.c" <<'EOF'
#include <linux/fs_context.h>
#include <uapi/linux/mount.h>
#include "internal.h"

static int thaw_super_locked(struct super_block *sb);
EOF
cat > "$SUSFS_VENDOR_FIXTURE_DIR/fs/namespace.c.rej" <<'EOF'
+#include <linux/susfs_def.h>
+extern struct static_key_true susfs_is_sdcard_android_data_not_decrypted;
EOF
cat > "$SUSFS_VENDOR_FIXTURE_DIR/fs/super.c.rej" <<'EOF'
+#include <linux/susfs_def.h>
+extern bool susfs_is_current_ksu_domain(void);
EOF
cat > "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c" <<'EOF'
#include <linux/vmalloc.h>
#include <linux/swap_slots.h>
#include <trace/hooks/mm.h>
EOF
cp "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c" "$SUSFS_VENDOR_FIXTURE_DIR/memory-original.c"
cat > "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c.rej" <<'EOF'
--- mm/memory.c
+++ mm/memory.c
@@ -77,2 +77,5 @@
 #include <linux/vmalloc.h>
+#ifdef CONFIG_KSU_SUSFS_SUS_MAP
+#include <linux/susfs_def.h>
+#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP
 #include <trace/hooks/mm.h>
EOF
cp "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c.rej" "$SUSFS_VENDOR_FIXTURE_DIR/memory-include.patch"
(
  cd "$SUSFS_VENDOR_FIXTURE_DIR"
  resolve_known_susfs_rejects >/dev/null
)
test ! -e "$SUSFS_VENDOR_FIXTURE_DIR/fs/namespace.c.rej" \
  || fail "SM8650 SUSFS recovery left the namespace reject in place"
test ! -e "$SUSFS_VENDOR_FIXTURE_DIR/fs/super.c.rej" \
  || fail "SM8650 SUSFS recovery left the superblock reject in place"
grep -Fq '#include <linux/susfs_def.h>' "$SUSFS_VENDOR_FIXTURE_DIR/fs/super.c" \
  || fail "SM8650 SUSFS recovery did not add the superblock header"
grep -Fq 'extern bool susfs_is_current_ksu_domain(void);' "$SUSFS_VENDOR_FIXTURE_DIR/fs/super.c" \
  || fail "SM8650 SUSFS recovery did not add the superblock domain declaration"
test ! -e "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c.rej" \
  || fail "SM8550 SUSFS recovery left the memory.c include reject in place"
diff -u - "$SUSFS_VENDOR_FIXTURE_DIR/mm/memory.c" <<'EOF'
#include <linux/vmalloc.h>
#ifdef CONFIG_KSU_SUSFS_SUS_MAP
#include <linux/susfs_def.h>
#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP
#include <linux/swap_slots.h>
#include <trace/hooks/mm.h>
EOF
(
  cd "$SUSFS_VENDOR_FIXTURE_DIR"
  cp memory-original.c mm/memory.c
  cp memory-include.patch mm/memory.c.rej
  cat >> mm/memory.c.rej <<'EOF'
@@ -7248 +7251 @@
-		break;
+		continue;
EOF
  if resolve_known_susfs_rejects || [[ ! -f mm/memory.c.rej ]]; then
    fail "SM8550 SUSFS recovery discarded an unrelated memory.c reject"
  fi
  cmp memory-original.c mm/memory.c
)

(
  mkdir -p "$SUSFS_VENDOR_FIXTURE_DIR/stat/fs"
  cd "$SUSFS_VENDOR_FIXTURE_DIR/stat"
  stat_reject="$SCRIPT_DIR/fixtures/crdroid-stat-susfs-reject.patch"
  # Recreate both sides of the real reject with the crDroid error check intact.
  for side in source expected; do
    sign=-
    [[ "$side" != expected ]] || sign=+
    awk -v sign="$sign" 'NR > 3 && ($0 ~ /^ / || substr($0, 1, 1) == sign) {
      print substr($0, 2)
      if ($0 ~ /^ \terror = vfs_getattr\(/) print "\tif (error)\n\t\tgoto out_path;"
    }' "$stat_reject" > "stat-$side.c"
    printf 'out_path:\n\tpath_put(&path);\n' >> "stat-$side.c"
  done
  cp stat-source.c fs/stat.c
  cp "$stat_reject" fs/stat.c.rej
  resolve_known_susfs_rejects >/dev/null
  cmp stat-expected.c fs/stat.c
  test ! -e fs/stat.c.rej || fail 'crDroid stat recovery left a reject'

  cp stat-source.c fs/stat.c
  sed 's/goto bypass_orig_flow/goto out/' "$stat_reject" > fs/stat.c.rej
  if resolve_known_susfs_rejects || [[ ! -f fs/stat.c.rej ]]; then
    fail 'crDroid stat recovery accepted a different SUSFS hunk'
  fi
  cmp stat-source.c fs/stat.c
  cp "$stat_reject" fs/stat.c.rej
  sed 's/goto out_path/goto out/' stat-source.c > fs/stat.c
  cp fs/stat.c stat-unknown.c
  if resolve_known_susfs_rejects 2>/dev/null || [[ ! -f fs/stat.c.rej ]]; then
    fail 'crDroid stat recovery accepted different vendor error handling'
  fi
  cmp stat-unknown.c fs/stat.c
)

# Link the generated SELinux compatibility object with all combinations of
# native symbols. Source inspection alone misses duplicate definitions at LTO.
for native_symbols in neither fake running both; do
  selinux_fixture="$SUSFS_VENDOR_FIXTURE_DIR/selinux-$native_symbols"
  mkdir -p "$selinux_fixture/include/linux" "$selinux_fixture/compat"
  printf '%s\n' '#define __read_mostly' '#define __maybe_static' > "$selinux_fixture/include/linux/cache.h"
  echo '#include <stdbool.h>' > "$selinux_fixture/include/linux/types.h"
  echo 'struct selinux_state { int initialized; };' > "$selinux_fixture/include/security.h"
  cat > "$selinux_fixture/native.c" <<'EOF'
#include <linux/cache.h>
#include <linux/types.h>
#include "security.h"
EOF
  if [[ "$native_symbols" == fake || "$native_symbols" == both ]]; then
    echo '__maybe_static struct selinux_state fake_state;' >> "$selinux_fixture/native.c"
  fi
  if [[ "$native_symbols" == running || "$native_symbols" == both ]]; then
    echo 'bool ksu_selinux_hide_running __read_mostly = false;' >> "$selinux_fixture/native.c"
  fi
  # Patch backups and stale generated files must not count as native symbols.
  printf '%s\n' 'struct selinux_state fake_state;' 'bool ksu_selinux_hide_running;' \
    > "$selinux_fixture/native.c.orig"
  cp "$selinux_fixture/native.c.orig" "$selinux_fixture/compat/susfs_selinux_hide_compat.c"
  echo 'kernelsu-objs += compat/susfs_selinux_hide_compat.o' > "$selinux_fixture/Kbuild"
  patch_susfs_selinux_hide_compat "$selinux_fixture" >/dev/null
  patch_susfs_selinux_hide_compat "$selinux_fixture" >/dev/null
  cc -DCONFIG_KSU_SUSFS -fno-common -I "$selinux_fixture/include" \
    -c "$selinux_fixture/native.c" -o "$selinux_fixture/native.o"
  if [[ "$native_symbols" == both ]]; then
    test ! -f "$selinux_fixture/compat/susfs_selinux_hide_compat.c" \
      || fail "native SELinux symbols left a stale compatibility object"
    test ! -s "$selinux_fixture/Kbuild" \
      || fail "native SELinux symbols left stale Kbuild wiring"
  else
    assert_eq 1 "$(grep -c 'kernelsu-objs += compat/susfs_selinux_hide_compat.o' "$selinux_fixture/Kbuild")" \
      "SELinux compatibility Kbuild idempotence ($native_symbols)"
    cc -DCONFIG_KSU_SUSFS -fno-common -I "$selinux_fixture/include" \
      -c "$selinux_fixture/compat/susfs_selinux_hide_compat.c" -o "$selinux_fixture/compat.o"
    cc -r "$selinux_fixture/native.o" "$selinux_fixture/compat.o" -o "$selinux_fixture/linked.o" \
      || fail "SELinux compatibility duplicates native symbols ($native_symbols)"
  fi
done

ANYKERNEL_TEMPLATE_FIXTURE="$(mktemp)"
printf '%s\n' placeholder > "$ANYKERNEL_TEMPLATE_FIXTURE"
chmod 755 "$ANYKERNEL_TEMPLATE_FIXTURE"
install_anykernel_template "$ANYKERNEL_TEMPLATE" "$ANYKERNEL_TEMPLATE_FIXTURE"
grep -Fxq 'BLOCK=boot;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not target boot by partition name"
grep -Fxq 'IS_SLOT_DEVICE=1;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not enable A/B slot detection"
grep -Fxq 'SLOT_SELECT=active;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not pin flashing to the active slot"
grep -Fxq 'PATCH_VBMETA_FLAG=0;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not preserve the boot vbmeta flag"
grep -Fxq 'NO_MAGISK_CHECK=1;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not skip unnecessary Magisk ramdisk handling"
grep -Fxq 'NO_VBMETA_PARTITION_PATCH=1;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not protect the standalone vbmeta partition"
grep -Fq 'Active-slot boot target verification failed' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not verify the resolved active-slot boot target"
grep -Fxq 'split_boot;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not support ramdiskless boot images"
grep -Fxq 'flash_boot;' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not preserve a ramdiskless boot layout"
if grep -Eq '^[[:space:]]*(dump_boot|write_boot);' "$ANYKERNEL_TEMPLATE_FIXTURE"; then
  fail "AnyKernel device template still requires a boot ramdisk"
fi
grep -Fq 'Stage 1/3: dumping and splitting boot image' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not report the dump stage"
grep -Fq 'Stage 3/3: rebuilding and flashing boot image' "$ANYKERNEL_TEMPLATE_FIXTURE" \
  || fail "AnyKernel device template does not report the flash stage"
if grep -Eq 'omap_hsmmc|maguro|toro|tuna' "$ANYKERNEL_TEMPLATE_FIXTURE"; then
  fail "AnyKernel device template retained an upstream example-device setting"
fi

mkdir -p "$ANYKERNEL_SLOT_FIXTURE_DIR/tools"
cp "$ANYKERNEL_TEMPLATE_FIXTURE" "$ANYKERNEL_SLOT_FIXTURE_DIR/anykernel.sh"
cat > "$ANYKERNEL_SLOT_FIXTURE_DIR/tools/ak3-core.sh" <<'EOF'
ui_print() { :; }
abort() {
  printf '%s\n' "$*"
  exit 97
}
SLOT="${TEST_RESOLVED_SLOT:?}"
BLOCK="${TEST_RESOLVED_BLOCK:?}"
split_boot() { printf '%s\n' split >> "$TEST_TRACE"; }
flash_boot() { printf '%s\n' flash >> "$TEST_TRACE"; }
EOF
SLOT_TRACE="$ANYKERNEL_SLOT_FIXTURE_DIR/trace"
(
  cd "$ANYKERNEL_SLOT_FIXTURE_DIR"
  TEST_RESOLVED_SLOT=_a \
    TEST_RESOLVED_BLOCK=/dev/block/by-name/boot_a \
    TEST_TRACE="$SLOT_TRACE" \
    sh anykernel.sh
)
assert_eq $'split\nflash' "$(cat "$SLOT_TRACE")" \
  "AnyKernel verified active-slot flash path"
rm -f "$SLOT_TRACE"
if (
  cd "$ANYKERNEL_SLOT_FIXTURE_DIR"
  TEST_RESOLVED_SLOT=_a \
    TEST_RESOLVED_BLOCK=/dev/block/by-name/boot_b \
    TEST_TRACE="$SLOT_TRACE" \
    sh anykernel.sh >/dev/null 2>&1
); then
  fail "AnyKernel accepted an inactive-slot boot target"
fi
test ! -e "$SLOT_TRACE" \
  || fail "AnyKernel started modifying boot before rejecting an inactive-slot target"
rm -f "$ANYKERNEL_TEMPLATE_FIXTURE"

printf '%s\n' \
  '[ "$AKHOME" ] || export AKHOME=$POSTINSTALL/tmp/anykernel;' \
  'printf "%s\n" "$AKHOME"' \
  > "$APP_STAGING_FIXTURE"
chmod 755 "$APP_STAGING_FIXTURE"
patch_anykernel_app_flash_staging "$APP_STAGING_FIXTURE"
sh -n "$APP_STAGING_FIXTURE" \
  || fail "AnyKernel app-flasher staging produced invalid shell syntax"
APP_PRIVATE_AKHOME="$(
  AKHOME=/data/user/0/com.sukisu.ultra/files/tmp/anykernel \
    POSTINSTALL=/data/user/0/com.sukisu.ultra/files \
    sh "$APP_STAGING_FIXTURE"
)"
[[ "$APP_PRIVATE_AKHOME" == /data/local/tmp/anykernel-* ]] \
  || fail "AnyKernel did not replace an app-private AKHOME: $APP_PRIVATE_AKHOME"
APP_PRIVATE_POSTINSTALL="$(
  AKHOME='' \
    POSTINSTALL=/data/user/0/com.sukisu.ultra/files \
    sh "$APP_STAGING_FIXTURE"
)"
[[ "$APP_PRIVATE_POSTINSTALL" == /data/local/tmp/anykernel-* ]] \
  || fail "AnyKernel did not replace an app-private POSTINSTALL: $APP_PRIVATE_POSTINSTALL"
RECOVERY_AKHOME="$(AKHOME='' POSTINSTALL=/postinstall sh "$APP_STAGING_FIXTURE")"
assert_eq "/postinstall/tmp/anykernel" "$RECOVERY_AKHOME" \
  "AnyKernel recovery staging path"
APP_STAGING_HASH="$(sha256sum "$APP_STAGING_FIXTURE" | cut -d' ' -f1)"
patch_anykernel_app_flash_staging "$APP_STAGING_FIXTURE"
assert_eq "$APP_STAGING_HASH" \
  "$(sha256sum "$APP_STAGING_FIXTURE" | cut -d' ' -f1)" \
  "AnyKernel app-flasher staging idempotence"

(
  cd "$EXTRACT_CERT_FIXTURE_DIR"
  if detect_extract_cert_source >/dev/null; then
    fail "certificate source detection accepted a missing source"
  fi
  mkdir -p scripts certs
  touch scripts/extract-cert.c
  assert_eq scripts/extract-cert.c "$(detect_extract_cert_source)" "5.15 certificate source layout"
  touch certs/extract-cert.c
  assert_eq certs/extract-cert.c "$(detect_extract_cert_source)" "6.1 certificate source layout"
)

cat > "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c" <<'EOF'
#include <openssl/engine.h>
#ifdef USE_PKCS11_ENGINE
static const char *key_pass;
#endif
int main(void)
{
#ifndef OPENSSL_IS_BORINGSSL
#ifdef USE_PKCS11_ENGINE
	key_pass = getenv("KBUILD_SIGN_PIN");
#endif
	if (key_pass)
		ENGINE_ctrl_cmd_string(e, "PIN", key_pass, 0);
}
EOF
repair_extract_cert_key_pass_guard "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c" >/dev/null
if grep -Fq '#ifdef USE_PKCS11_ENGINE' "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c"; then
  fail "extract-cert compatibility repair left the broken key_pass guards in place"
fi
assert_eq "1" "$(grep -Fc 'static const char *key_pass;' "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c")" \
  "extract-cert key_pass declaration"
assert_eq "1" "$(grep -Fc 'key_pass = getenv("KBUILD_SIGN_PIN");' "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c")" \
  "extract-cert key_pass assignment"
EXTRACT_CERT_REPAIRED_HASH="$(sha256sum "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c" | cut -d' ' -f1)"
repair_extract_cert_key_pass_guard "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c" >/dev/null
assert_eq "$EXTRACT_CERT_REPAIRED_HASH" \
  "$(sha256sum "$EXTRACT_CERT_FIXTURE_DIR/extract-cert.c" | cut -d' ' -f1)" \
  "extract-cert repair idempotence"

cat > "$EXTRACT_CERT_FIXTURE_DIR/provider-extract-cert.c" <<'EOF'
#define USE_PKCS11_PROVIDER
#ifndef OPENSSL_IS_BORINGSSL
#ifdef USE_PKCS11_ENGINE
static const char *key_pass;
#endif
#ifdef USE_PKCS11_ENGINE
	key_pass = getenv("KBUILD_SIGN_PIN");
#endif
ENGINE_ctrl_cmd_string(e, "PIN", key_pass, 0);
EOF
EXTRACT_CERT_PROVIDER_HASH="$(sha256sum "$EXTRACT_CERT_FIXTURE_DIR/provider-extract-cert.c" | cut -d' ' -f1)"
repair_extract_cert_key_pass_guard "$EXTRACT_CERT_FIXTURE_DIR/provider-extract-cert.c" >/dev/null
assert_eq "$EXTRACT_CERT_PROVIDER_HASH" \
  "$(sha256sum "$EXTRACT_CERT_FIXTURE_DIR/provider-extract-cert.c" | cut -d' ' -f1)" \
  "provider-aware extract-cert source preservation"

mkdir -p \
  "$KPM_VERIFY_FIXTURE/out/drivers/kernelsu/infra" \
  "$KPM_VERIFY_FIXTURE/toolchain"
: > "$KPM_VERIFY_FIXTURE/out/drivers/kernelsu/infra/symbol_resolver.o"
printf '%s\n' '0000000000001000 T sukisu_handle_kpm' > "$KPM_VERIFY_FIXTURE/out/System.map"
cat > "$KPM_VERIFY_FIXTURE/toolchain/llvm-nm" <<'EOF'
#!/usr/bin/env bash
case "${*: -1}" in
  */infra/symbol_resolver.o)
    printf '%s\n' '0000000000000000 T find_kernel_symbol_exact'
    ;;
  out/vmlinux)
    printf '%s\n' \
      '0000000000001000 r __ksymtab__raw_spin_lock' \
      '0000000000001004 r __ksymtab__raw_spin_unlock' \
      '0000000000001008 r __ksymtab_kasan_flag_enabled'
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$KPM_VERIFY_FIXTURE/toolchain/llvm-nm"
(
  cd "$KPM_VERIFY_FIXTURE"
  KSU_TYPE=SukiSU-Ultra-with-susfs-zeromount-KPM
  export KSU_DRIVER_DIR=drivers
  export CLANG_ROOT="$KPM_VERIFY_FIXTURE/toolchain"
  export KERNEL_BRANCH=test-branch
  export KERNEL_COMMIT=test-kernel
  export KSU_COMMIT=test-sukisu
  verify_kpm_binary_presence >/dev/null
  grep -Fq 'T find_kernel_symbol_exact' kpm-proof.txt \
    || fail "KPM proof does not record the leaf resolver definition"
)

(
  finasu_config="$RESOLVER_FIXTURE_DIR/finasu.config"
  printf '%s\n' CONFIG_KSU=m CONFIG_KPROBES=n CONFIG_EXT4_FS=m \
    CONFIG_KALLSYMS_ALL=n CONFIG_KSU_SUSFS=y CONFIG_KSU_HOOK_SUSFS_INLINE=y \
    CONFIG_HEADERS_INSTALL=n CONFIG_KSU_DEBUG=y CONFIG_KSU_DISABLE_MANAGER=y CONFIG_KSU_DISABLE_POLICY=y > "$finasu_config"
  KSU_TYPE=FinaSU
  apply_variant_configs "$finasu_config"
  for key in CONFIG_KSU CONFIG_KPROBES CONFIG_EXT4_FS CONFIG_KALLSYMS CONFIG_KALLSYMS_ALL CONFIG_KSU_DYNAMIC_MANAGER CONFIG_HEADERS_INSTALL CONFIG_KSU_HOOK_TRACEPOINT; do
    require_config_enabled "$finasu_config" "$key"
  done
  for key in CONFIG_KSU_SUSFS CONFIG_KSU_HOOK_SUSFS_INLINE CONFIG_KSU_DEBUG CONFIG_KSU_DISABLE_MANAGER CONFIG_KSU_DISABLE_POLICY; do
    grep -Fxq "# $key is not set" "$finasu_config" || fail "FinaSU must disable $key"
  done
  config_hash="$(sha256sum "$finasu_config" | cut -d' ' -f1)"
  apply_variant_configs "$finasu_config"
  assert_eq "$config_hash" "$(sha256sum "$finasu_config" | cut -d' ' -f1)" "FinaSU config idempotence"
)

for KSU_TYPE in FinaSU-with-susfs FinaSU-with-nomount FinaSU-with-susfs-nomount; do
  finasu_config="$RESOLVER_FIXTURE_DIR/$KSU_TYPE.config"
  : > "$finasu_config"
  apply_variant_configs "$finasu_config"
  require_config_enabled "$finasu_config" CONFIG_KSU
  require_config_enabled "$finasu_config" CONFIG_KSU_DYNAMIC_MANAGER
  require_config_enabled "$finasu_config" CONFIG_HEADERS_INSTALL
  if [[ "$KSU_TYPE" == *susfs* ]]; then
    for key in CONFIG_KSU_SUSFS CONFIG_KSU_SUSFS_SUS_MAP CONFIG_KSU_SUSFS_OPEN_REDIRECT CONFIG_KSU_HOOK_SUSFS_INLINE CONFIG_THREAD_INFO_IN_TASK; do
      require_config_enabled "$finasu_config" "$key"
    done
    require_config_disabled "$finasu_config" CONFIG_KSU_HOOK_TRACEPOINT
  else
    require_config_enabled "$finasu_config" CONFIG_KSU_HOOK_TRACEPOINT
    require_config_disabled "$finasu_config" CONFIG_KSU_SUSFS
  fi
  if [[ "$KSU_TYPE" == *nomount* ]]; then
    require_config_enabled "$finasu_config" CONFIG_NOMOUNT
    require_config_enabled "$finasu_config" CONFIG_KEYS
  fi
done

KSU_TYPE="SukiSU-Ultra-with-susfs-nomount-KPM"
apply_variant_configs "$KPM_CONFIG_FIXTURE"
grep -q '^CONFIG_KPM=y$' "$KPM_CONFIG_FIXTURE" || fail "KPM config"
grep -q '^CONFIG_KALLSYMS=y$' "$KPM_CONFIG_FIXTURE" || fail "KPM kallsyms config"
grep -q '^CONFIG_KALLSYMS_ALL=y$' "$KPM_CONFIG_FIXTURE" || fail "KPM kallsyms-all config"
grep -q '^CONFIG_KSU_SUSFS=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset SUSFS config"
grep -q '^CONFIG_KSU_SUSFS_SUS_MAP=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset SUSFS map config"
grep -q '^CONFIG_KSU_SUSFS_OPEN_REDIRECT=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset SUSFS redirect config"
grep -q '^CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset SUSFS symbol hiding config"
grep -q '^CONFIG_KEYS=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset NoMount key config"
grep -q '^CONFIG_NOMOUNT=y$' "$KPM_CONFIG_FIXTURE" || fail "combined preset NoMount config"

KSU_TYPE="KernelSU-Next-with-susfs-nomount"
apply_variant_configs "$KSUN_NOMOUNT_CONFIG_FIXTURE"
grep -q '^CONFIG_KSU_SUSFS=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount SUSFS config"
grep -q '^# CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS is not set$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next symbol hiding must stay disabled"
grep -q '^CONFIG_KEYS=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount key config"
grep -q '^CONFIG_NOMOUNT=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount config"
if grep -q '^CONFIG_ZEROMOUNT=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE"; then
  fail "KernelSU-Next NoMount preset must not enable ZeroMount"
fi

KSU_TYPE="SukiSU-Ultra-with-susfs-zeromount-KPM"
apply_variant_configs "$ZEROMOUNT_CONFIG_FIXTURE"
grep -q '^CONFIG_ZEROMOUNT=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "combined preset ZeroMount config"
grep -q '^CONFIG_KSU_SUSFS=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset SUSFS config"
grep -q '^CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset SUSFS symbol hiding config"
grep -q '^CONFIG_KPM=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset KPM config"
if grep -q '^CONFIG_NOMOUNT=y$' "$ZEROMOUNT_CONFIG_FIXTURE"; then
  fail "ZeroMount preset must not enable NoMount"
fi

cat > "$MODULE_CONFIG_FIXTURE" <<'EOF'
CONFIG_MODULES=y
# CONFIG_MODULE_UNLOAD is not set
# CONFIG_MODVERSIONS is not set
# CONFIG_MODULE_FORCE_LOAD is not set
CONFIG_ARCH_INLINE_SPIN_LOCK=y
CONFIG_ARCH_INLINE_SPIN_UNLOCK=y
CONFIG_INLINE_SPIN_LOCK=y
# CONFIG_UNINLINE_SPIN_UNLOCK is not set
CONFIG_TRIM_UNUSED_KSYMS=y
# CONFIG_KASAN is not set
CONFIG_KASAN_GENERIC=y
CONFIG_KASAN_SW_TAGS=y
# CONFIG_KASAN_HW_TAGS is not set
EOF
MODULE_CONFIG_HASH="$(sha256sum "$MODULE_CONFIG_FIXTURE" | cut -d' ' -f1)"
MODULE_ABI_PATTERN='^(CONFIG|# CONFIG)_(MODULES|MODULE_UNLOAD|MODVERSIONS|MODULE_FORCE_LOAD|ARCH_INLINE_SPIN_LOCK|ARCH_INLINE_SPIN_UNLOCK|INLINE_SPIN_LOCK|UNINLINE_SPIN_UNLOCK|TRIM_UNUSED_KSYMS|KASAN|KASAN_GENERIC|KASAN_SW_TAGS|KASAN_HW_TAGS)'
MODULE_ABI_SNAPSHOT="$(grep -E "$MODULE_ABI_PATTERN" "$MODULE_CONFIG_FIXTURE")"
KSU_TYPE="None"
apply_variant_configs "$MODULE_CONFIG_FIXTURE"
assert_eq "$MODULE_CONFIG_HASH" \
  "$(sha256sum "$MODULE_CONFIG_FIXTURE" | cut -d' ' -f1)" \
  "no-root preset must preserve vendor ABI-sensitive configs byte for byte"
KSU_TYPE="SukiSU-Ultra-with-susfs-nomount-KPM"
apply_variant_configs "$MODULE_CONFIG_FIXTURE"
assert_eq "$MODULE_ABI_SNAPSHOT" \
  "$(grep -E "$MODULE_ABI_PATTERN" "$MODULE_CONFIG_FIXTURE")" \
  "root presets must preserve vendor ABI-sensitive configs"
printf '%s\n' 'CONFIG_MODULE_SIG=y' '# CONFIG_MODULE_SIG_FORCE is not set' \
  'CONFIG_MODULE_SIG_PROTECT=y' >> "$MODULE_CONFIG_FIXTURE"
ROM_GKI_MODULE_COMPAT=0
MODULE_CONFIG_HASH="$(sha256sum "$MODULE_CONFIG_FIXTURE" | cut -d' ' -f1)"
apply_rom_gki_module_compat_config "$MODULE_CONFIG_FIXTURE"
assert_eq "$MODULE_CONFIG_HASH" \
  "$(sha256sum "$MODULE_CONFIG_FIXTURE" | cut -d' ' -f1)" \
  "strict mode must preserve GKI protection"
ROM_GKI_MODULE_COMPAT=1
apply_rom_gki_module_compat_config "$MODULE_CONFIG_FIXTURE"
grep -Fqx '# CONFIG_MODULE_SIG_PROTECT is not set' "$MODULE_CONFIG_FIXTURE" \
  || fail "ROM compatibility mode did not disable GKI module protection"
grep -Fqx 'CONFIG_MODULE_SIG=y' "$MODULE_CONFIG_FIXTURE" \
  || fail "ROM compatibility mode disabled module signature verification"
grep -Fqx '# CONFIG_MODULE_SIG_FORCE is not set' "$MODULE_CONFIG_FIXTURE" \
  || fail "ROM compatibility mode changed required module signatures"
ROM_GKI_MODULE_COMPAT=0
grep -Fq 'write_kernel_scmversion "$KERNEL_COMMIT"' "$COMPILE_SCRIPT" \
  || fail "full builds do not pin the ROM-compatible kernel release suffix"
if grep -Fq 'touch .scmversion' "$COMPILE_SCRIPT"; then
  fail "full builds still erase the kernel source identity from vermagic"
fi
write_kernel_scmversion \
  0123456789abcdef0123456789abcdef01234567 \
  "$SCMVERSION_FIXTURE"
assert_eq '-g0123456789ab' "$(cat "$SCMVERSION_FIXTURE")" \
  "kernel source identity suffix"
verify_kernel_release_identity \
  '5.15.211-g0123456789ab' \
  0123456789abcdef0123456789abcdef01234567
if verify_kernel_release_identity \
  '5.15.211' \
  0123456789abcdef0123456789abcdef01234567 >/dev/null 2>&1; then
  fail "kernel release verification accepted a missing source identity"
fi

printf '%s\n' \
  'kernel.string=placeholder' \
  'do.devicecheck=0' \
  'device.name1=' \
  'device.name2=' \
  'device.name3=' \
  'device.name4=' \
  'device.name5=' \
  'device.name6=' \
  'device.name7=' \
  'supported.versions=' > "$ANYKERNEL_FIXTURE"
chmod 755 "$ANYKERNEL_FIXTURE"
configure_anykernel_properties "$ANYKERNEL_FIXTURE" "Test Kernel" "salami OP591BL1 OP594DL1 aston OP5D35L1 astonc OP5CF9L1" "16"
assert_eq "755" "$(stat -c '%a' "$ANYKERNEL_FIXTURE")" "AnyKernel script permissions"
grep -q '^kernel.string=Test Kernel$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel string"
grep -q '^do.devicecheck=1$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel device check"
grep -q '^device.name1=salami$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel salami mapping"
grep -q '^device.name2=OP591BL1$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel stock ID mapping"
grep -q '^device.name4=aston$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel aston mapping"
grep -q '^device.name5=OP5D35L1$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel 12R stock ID mapping"
grep -q '^device.name6=astonc$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel Ace 3 codename mapping"
grep -q '^device.name7=OP5CF9L1$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel Ace 3 stock ID mapping"
grep -q '^supported.versions=16$' "$ANYKERNEL_FIXTURE" || fail "AnyKernel Android mapping"

git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" init -q
git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" config user.name fixture
git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" config user.email fixture@example.invalid
printf '%s\n' 'kernel.string=upstream' > "$ANYKERNEL_CACHE_FIXTURE_DIR/anykernel.sh"
git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" add anykernel.sh
git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" commit -qm fixture
printf '%s\n' 'kernel.string=modified-by-prior-matrix-job' > "$ANYKERNEL_CACHE_FIXTURE_DIR/anykernel.sh"
printf '%s\n' stale > "$ANYKERNEL_CACHE_FIXTURE_DIR/Image"
sanitize_cached_anykernel_checkout "$ANYKERNEL_CACHE_FIXTURE_DIR"
grep -q '^kernel.string=upstream$' "$ANYKERNEL_CACHE_FIXTURE_DIR/anykernel.sh" \
  || fail "cached AnyKernel sanitation did not restore tracked files"
test ! -e "$ANYKERNEL_CACHE_FIXTURE_DIR/Image" \
  || fail "cached AnyKernel sanitation did not remove generated files"
test -z "$(git -C "$ANYKERNEL_CACHE_FIXTURE_DIR" status --porcelain)" \
  || fail "cached AnyKernel sanitation left a dirty checkout"

mkdir -p \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/META-INF/com/google/android" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/out/arch/arm64/boot" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8650/out/arch/arm64/boot" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/SukiSU-Nova/userspace/ksud/bin/aarch64" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin"
printf '%s\n' \
  'kernel.string=placeholder' \
  'do.devicecheck=0' \
  'device.name1=' \
  'device.name2=' \
  'device.name3=' \
  'device.name4=' \
  'device.name5=' \
  'device.name6=' \
  'device.name7=' \
  'supported.versions=' \
  > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/anykernel.sh"
printf '%s\n' \
  '[ "$AKHOME" ] || export AKHOME=$POSTINSTALL/tmp/anykernel;' \
  'ui_print " " "AnyKernel3 by osm0sis @ xda-developers" " ";' \
  '  if [ ! "$match" ]; then' \
  '    abort " " "Unsupported device. Aborting...";' \
  '  fi;' \
  'setup_bb;' \
  'if [ $? != 0 ]; then exit 1; fi;' \
  'OLD_PATH="$PATH";' \
  > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/META-INF/com/google/android/update-binary"
cat "$SCRIPT_DIR/fixtures/anykernel-slot/update-binary" >> "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/META-INF/com/google/android/update-binary"
cp "$SCRIPT_DIR/fixtures/anykernel-slot/ak3-core.sh" "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/ak3-core.sh"
printf '%s\n' upstream-arm-busybox > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/busybox"
printf '%s\n' upstream-arm-magiskboot > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/magiskboot"
for optional_tool in fec httools_static lptools_static magiskpolicy snapshotupdater_static; do
  printf '%s\n' upstream-arm-optional > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/$optional_tool"
done
chmod 755 \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/anykernel.sh" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/META-INF/com/google/android/update-binary" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/busybox" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source/tools/magiskboot"
git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" init -q
git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" config user.name fixture
git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" config user.email fixture@example.invalid
git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" add .
git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" commit -qm fixture
ANYKERNEL_PACKAGE_COMMIT="$(git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" rev-parse HEAD)"
git clone -q "$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3"
printf '%s\n' 'kernel.string=dirty-cache' > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh"
printf '%s\n' stale > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/Image"
printf '%s\n' image > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/out/arch/arm64/boot/Image"
printf '%s\n' image > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8650/out/arch/arm64/boot/Image"
(
  # Packaging must require proof for the exact Image and Nova payload.
  KSU_TYPE=SukiSU-Ultra-with-susfs-nomount-KPM
  BUILT_KPM_PAYLOAD_SHA256="$(printf 'payload' | sha256sum | awk '{print $1}')"
  . "$SCRIPT_DIR/../lib/kpm-image.sh"
  {
    echo patched=true
    echo "patch_version=$KPM_PATCH_VERSION"
    echo "tools_sha256=$KPM_TOOLS_SHA256"
    echo "payload_sha256=$KPM_PAYLOAD_SHA256"
    echo "payload_commit=$KPM_PAYLOAD_COMMIT"
    echo "image_sha256=$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/out/arch/arm64/boot/Image" | awk '{print $1}')"
  } > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/kpm-image-proof.txt"
)
sukisu_busybox_fixture="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550/SukiSU-Nova/userspace/ksud/bin/aarch64/busybox"
printf '%s\n' sukisu-arm64-busybox > "$sukisu_busybox_fixture"
printf '%s\n' magisk-arm64-magiskboot > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libmagiskboot.so"
printf '%s\n' magisk-arm64-busybox > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libbusybox.so"
(
  cd "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk"
  zip -q "$ANYKERNEL_PACKAGE_FIXTURE_DIR/Magisk.apk" lib/arm64-v8a/libmagiskboot.so lib/arm64-v8a/libbusybox.so
)
cat > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin/jq" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '{}'
EOF
cat > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin/readelf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '  Class:                             ELF64'
printf '%s\n' '  Machine:                           AArch64'
EOF
chmod +x \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin/jq" \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin/readelf" \
  "$sukisu_busybox_fixture"

package_timestamp=20260101_000000
kpm_zip="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/test-profile_SukiSU-Ultra-with-susfs-nomount-KPM_111111111111_${package_timestamp}.zip"
for busybox_source in sukisu magisk; do
  if [[ "$busybox_source" == magisk ]]; then
    rm "$sukisu_busybox_fixture"
  fi
  (
    cd "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work"
    PATH="$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin:$PATH" \
    SOC=sm8550 \
    PROFILE_ID=test-profile \
    TARGET_NAME='Test target' \
    DEVICE_CODENAMES='salami aston' \
    DEVICE_NAMES='salami aston' \
    SUPPORTED_ANDROID_VERSIONS=16 \
    SOURCE_NAME=test \
    KERNEL_BRANCH=test \
    MODULES_BRANCH=test \
    KERNEL_COMMIT=1111111111111111111111111111111111111111 \
    MODULES_COMMIT=2222222222222222222222222222222222222222 \
    CLANG_VERSION=test-clang \
    KSU_TYPE=SukiSU-Ultra-with-susfs-nomount-KPM \
    BUILT_KPM_PAYLOAD_SHA256="$(printf 'payload' | sha256sum | awk '{print $1}')" \
    KSU_REPO=https://github.com/SukiSU-Nova/SukiSU-Nova.git \
    KSU_COMMIT=3333333333333333333333333333333333333333 \
    SUSFS_REF=test \
    SUSFS_COMMIT=4444444444444444444444444444444444444444 \
    SUSFS_VERSION=2.3.0 \
    BUILD_TIMESTAMP="$package_timestamp" \
    GITHUB_WORKSPACE="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work" \
    GITHUB_ENV="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-env" \
    GITHUB_OUTPUT="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-output" \
    MAGISK_APK_PATH="$ANYKERNEL_PACKAGE_FIXTURE_DIR/Magisk.apk" \
    MAGISK_APK_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/Magisk.apk" | cut -d' ' -f1)" \
    MAGISKBOOT_ARM64_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libmagiskboot.so" | cut -d' ' -f1)" \
    MAGISK_BUSYBOX_ARM64_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libbusybox.so" | cut -d' ' -f1)" \
    ANYKERNEL_REPO="$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" \
    ANYKERNEL_COMMIT="$ANYKERNEL_PACKAGE_COMMIT" \
    bash "$ANYKERNEL_PACKAGE_SCRIPT" >/dev/null
  )
  test -s "$kpm_zip" \
    || fail "AnyKernel packaging did not produce the flashable archive"
  test -s "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/SHA256SUMS" \
    || fail "AnyKernel packaging did not produce checksums"
  grep -Fxq 'ui_print " " "Kernel developer: AzusaMyo @ xda-developers" " ";' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not show the requested kernel developer"
  grep -Fxq 'split_boot;' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh" \
    || fail "AnyKernel package does not split ramdiskless boot images"
  grep -Fxq 'flash_boot;' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh" \
    || fail "AnyKernel package does not flash ramdiskless boot images"
  grep -Fxq 'SLOT_SELECT=active;' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh" \
    || fail "AnyKernel package does not force active-slot flashing"
  grep -Fq 'Active-slot boot target verification failed' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh" \
    || fail "AnyKernel package does not verify the resolved active-slot boot target"
  if grep -Eq '^[[:space:]]*(dump_boot|write_boot);' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh"; then
    fail "AnyKernel package still attempts to unpack a boot ramdisk"
  fi
  assert_eq "${busybox_source}-arm64-busybox" \
    "$(unzip -p "$kpm_zip" tools/busybox)" \
    "KPM AnyKernel arm64 BusyBox replacement"
  assert_eq "755" \
    "$(stat -c '%a' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/busybox")" \
    "KPM AnyKernel arm64 BusyBox permissions"
  assert_eq "magisk-arm64-magiskboot" \
    "$(cat "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/magiskboot")" \
    "KPM AnyKernel arm64 MagiskBoot replacement"
  assert_eq "755" \
    "$(stat -c '%a' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/magiskboot")" \
    "KPM AnyKernel arm64 MagiskBoot permissions"
  for optional_tool in fec httools_static lptools_static magiskpolicy snapshotupdater_static; do
    test ! -e "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/$optional_tool" \
      || fail "KPM AnyKernel retained incompatible optional tool: $optional_tool"
  done
  grep -Fq 'export AKHOME=/data/local/tmp/anykernel-$$;' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not stage app-triggered flashes in executable temporary storage"
  grep -Fq 'AnyKernel work directory: $AKHOME' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not report its effective staging directory"
  grep -Fq 'Bundled BusyBox ABI: arm64' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not report its arm64 BusyBox"
  grep -Fq 'Bundled MagiskBoot ABI: arm64' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not report its arm64 MagiskBoot"
  grep -Fq 'Removing incompatible app-injected mkbootfs' \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not remove the manager's ARM32 mkbootfs"
  sh -n "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel preflight diagnostics produced invalid shell syntax"
  PREFLIGHT_UPDATER_HASH="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" | cut -d' ' -f1)"
  patch_anykernel_app_flash_staging \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary"
  add_anykernel_preflight_diagnostics \
    "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" arm64 true
  assert_eq "$PREFLIGHT_UPDATER_HASH" \
    "$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" | cut -d' ' -f1)" \
    "AnyKernel preflight diagnostics idempotence"
done

(
  cd "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work"
  PATH="$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin:$PATH" \
  SOC=sm8650 \
  PROFILE_ID=sm8650-oneplus12-lineage \
  TARGET_NAME='OnePlus 12' \
  DEVICE_CODENAMES=waffle \
  DEVICE_NAMES='waffle OP5929L1 OP595DL1' \
  SUPPORTED_ANDROID_VERSIONS=17 \
  SOURCE_NAME=crDroid \
  KERNEL_BRANCH=17.0 \
  MODULES_BRANCH=17.0 \
  KERNEL_COMMIT=1111111111111111111111111111111111111111 \
  MODULES_COMMIT=2222222222222222222222222222222222222222 \
  CLANG_VERSION=test-clang \
  KSU_TYPE=KernelSU-Next-with-susfs \
  ROM_GKI_MODULE_COMPAT=1 \
  BUILD_TIMESTAMP=20260101_000002 \
  GITHUB_WORKSPACE="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work" \
  GITHUB_ENV="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-env" \
  GITHUB_OUTPUT="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-output" \
  MAGISK_APK_PATH="$ANYKERNEL_PACKAGE_FIXTURE_DIR/Magisk.apk" \
  MAGISK_APK_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/Magisk.apk" | cut -d' ' -f1)" \
  MAGISKBOOT_ARM64_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libmagiskboot.so" | cut -d' ' -f1)" \
  MAGISK_BUSYBOX_ARM64_SHA256="$(sha256sum "$ANYKERNEL_PACKAGE_FIXTURE_DIR/magisk-apk/lib/arm64-v8a/libbusybox.so" | cut -d' ' -f1)" \
  ANYKERNEL_REPO="$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" \
  ANYKERNEL_COMMIT="$ANYKERNEL_PACKAGE_COMMIT" \
  bash "$ANYKERNEL_PACKAGE_SCRIPT" >/dev/null
)
test -s "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/sm8650-oneplus12-lineage_KernelSU-Next-with-susfs_111111111111_20260101_000002_rom-gki-compat.zip" \
  || fail "OnePlus 12 package with arm64 tools was not produced"
grep -Fxq 'supported.versions=17' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/anykernel.sh" \
  || fail "crDroid 13 OnePlus 12 package does not enforce Android 17"
assert_eq "magisk-arm64-magiskboot" \
  "$(cat "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/magiskboot")" \
  "OnePlus 12 MagiskBoot replacement"
assert_eq "magisk-arm64-busybox" \
  "$(cat "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/tools/busybox")" \
  "OnePlus 12 BusyBox replacement"
grep -Fq 'Bundled MagiskBoot ABI: arm64' \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
  || fail "OnePlus 12 package does not report arm64 MagiskBoot"
grep -Fq 'Removing incompatible app-injected mkbootfs' \
  "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/META-INF/com/google/android/update-binary" \
  || fail "OnePlus 12 package does not remove an injected 32-bit mkbootfs"

# Exercise real FinaSU packaging (including jq, ZIP and checksums) against the
# local AnyKernel fixture, with an embedded ARM64 runner and release identity.
python3 - "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/sm8550" "$FINASU_MANAGER_CERT_SHA256" <<'PY'
from pathlib import Path
import struct
import sys
root = Path(sys.argv[1])
preinit = root / 'out/drivers/kernelsu/preinit'
preinit.mkdir(parents=True)
runner = bytearray(64)
runner[:6] = b'\x7fELF\x02\x01'
struct.pack_into('<HHIQ', runner, 16, 2, 183, 1, 0x400000)
(preinit / 'runner.elf').write_bytes(runner)
(preinit / 'blob.o').write_bytes(b'blob' + runner)
(root / 'out/arch/arm64/boot/Image').write_bytes(b'\0' + sys.argv[2].encode() + b'\0' + runner)
PY
for finasu_package_type in FinaSU FinaSU-with-susfs FinaSU-with-nomount FinaSU-with-susfs-nomount; do
for finasu_package_target in single17 batch16 batch17; do
  package_android=17 package_batch=0 package_suffix=''
  if [[ "$finasu_package_target" == batch* ]]; then
    package_android="${finasu_package_target#batch}"
    package_batch=1
    package_suffix="_A${package_android}"
  fi
  finasu_backend=tracepoint
  finasu_nomount_ref=''
  [[ "$finasu_package_type" != *susfs* ]] || finasu_backend=susfs-inline
  [[ "$finasu_package_type" != *nomount* ]] || finasu_nomount_ref="$FINASU_RELEASE:userspace/nomount"
  (
    cd "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work"
    SOC=sm8550 \
    PROFILE_ID=test-profile \
    TARGET_NAME='Test target' \
    DEVICE_CODENAMES=salami \
    DEVICE_NAMES=salami \
    SUPPORTED_ANDROID_VERSIONS="$package_android" \
    ANDROID_BATCH_BUILD="$package_batch" \
    SOURCE_NAME=test \
    KERNEL_BRANCH=17.0 \
    MODULES_BRANCH=17.0 \
    KERNEL_COMMIT=1111111111111111111111111111111111111111 \
    MODULES_COMMIT=2222222222222222222222222222222222222222 \
    CLANG_VERSION=test-clang \
    KSU_TYPE="$finasu_package_type" \
    KSU_REPO=https://github.com/LyraVoid/FinaSU.git \
    KSU_REF="$FINASU_RELEASE" \
    KSU_COMMIT="$FINASU_COMMIT" \
    NOMOUNT_REPO=https://github.com/LyraVoid/FinaSU.git \
    NOMOUNT_REF="$finasu_nomount_ref" \
    BUILD_TIMESTAMP=20260101_000003 \
    GITHUB_WORKSPACE="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work" \
    GITHUB_ENV="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-env" \
    GITHUB_OUTPUT="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/github-output" \
    ANYKERNEL_REPO="$ANYKERNEL_PACKAGE_FIXTURE_DIR/source" \
    ANYKERNEL_COMMIT="$ANYKERNEL_PACKAGE_COMMIT" \
    bash "$ANYKERNEL_PACKAGE_SCRIPT" >/dev/null
    cd release-assets
    sha256sum --check SHA256SUMS >/dev/null
    jq -e --arg release "$FINASU_RELEASE" --arg apk_hash "$FINASU_MANAGER_APK_SHA256" \
      --arg commit "$FINASU_COMMIT" --arg backend "$finasu_backend" --arg type "$finasu_package_type" \
      --arg nomount_ref "$finasu_nomount_ref" --arg android "$package_android" \
      --argjson batch "$([[ "$package_batch" == 1 ]] && echo true || echo false)" \
      '.manager_reference_release == $release and .manager_apk_sha256 == $apk_hash and
       .kernelsu_commit == $commit and (.finasu_compat_patch_sha256 | length) == 64 and
       .finasu_hook_backend == $backend and .root_solution == $type and .nomount_ref == $nomount_ref and
       .supported_android_versions == $android and .android_batch_build == $batch' \
      build-info.json >/dev/null || fail 'FinaSU package has incorrect release provenance'
    unzip -p "test-profile_${finasu_package_type}_111111111111_20260101_000003${package_suffix}.zip" build-info.json \
      | cmp - build-info.json || fail 'FinaSU ZIP provenance differs from external build-info'
    grep -Fq "$FINASU_MANAGER_URL" release-notes.md || fail 'FinaSU release notes omit the paired manager'
    grep -Fxq "supported.versions=$package_android" ../AnyKernel3/anykernel.sh || fail 'Android ZIP version gate'
  )
done
done

for i in "${!profiles[@]}"; do
  resolve_build_profile "${profiles[$i]}"
  package_android=16
  if [[ "$KERNEL_SOURCE" == crdroidandroid ]]; then
    infer_android_versions 17.0
    package_android="$SUPPORTED_ANDROID_VERSIONS"
  fi
  configure_anykernel_properties \
    "$ANYKERNEL_FIXTURE" \
    "${PROFILE_ID} test kernel" \
    "$DEVICE_NAMES" \
    "$package_android"
  grep -Fxq "supported.versions=$package_android" "$ANYKERNEL_FIXTURE" \
    || fail "${profiles[$i]} did not enforce Android $package_android"
  for device_name in $DEVICE_NAMES; do
    grep -q "^device.name[1-7]=${device_name}$" "$ANYKERNEL_FIXTURE" \
      || fail "${profiles[$i]} did not inject device ID: $device_name"
  done
done

printf '%s\n' \
  '  if [ ! "$match" ]; then' \
  '    abort " " "Unsupported device. Aborting...";' \
  '  fi;' > "$UPDATE_BINARY_FIXTURE"
chmod 755 "$UPDATE_BINARY_FIXTURE"
add_anykernel_devicecheck_diagnostics "$UPDATE_BINARY_FIXTURE"
assert_eq "755" "$(stat -c '%a' "$UPDATE_BINARY_FIXTURE")" "update-binary permissions"
grep -Fq 'ro.product.device=$device' "$UPDATE_BINARY_FIXTURE" \
  || fail "AnyKernel device diagnostics"

printf '%s\n' 'menu "one"' endmenu 'menu "two"' endmenu > "$NOMOUNT_FIXTURE_DIR/Kconfig"
insert_line_before_last_match \
  "$NOMOUNT_FIXTURE_DIR/Kconfig" \
  endmenu \
  'source "fs/nomount/Kconfig"'
assert_eq "4" "$(grep -nF 'source "fs/nomount/Kconfig"' "$NOMOUNT_FIXTURE_DIR/Kconfig" | cut -d: -f1)" \
  "NoMount Kconfig insertion"

# Exercise NoMount's literal and composed versions through the real installer,
# including shallow history and both kernel source layouts.
NOMOUNT_SOURCE_FIXTURE="$NOMOUNT_FIXTURE_DIR/source"
mkdir -p "$NOMOUNT_SOURCE_FIXTURE/kernel/src"
printf '%s\n' '#define NOMOUNT_VERSION "20"' > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/nomount.h"
assert_eq "20" "$(detect_nomount_version "$NOMOUNT_SOURCE_FIXTURE/kernel/src")" \
  "legacy NoMount literal version"
printf '%s\n' 'obj-$(CONFIG_NOMOUNT) += nomount.o' > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/Makefile"
printf '%s\n' 'config NOMOUNT' > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/Kconfig"
printf '%s\n' 'void nomount_init(void) {}' > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/nomount.c"
git -C "$NOMOUNT_SOURCE_FIXTURE" init -q
git -C "$NOMOUNT_SOURCE_FIXTURE" config user.name fixture
git -C "$NOMOUNT_SOURCE_FIXTURE" config user.email fixture@example.invalid
git -C "$NOMOUNT_SOURCE_FIXTURE" add .
git -C "$NOMOUNT_SOURCE_FIXTURE" commit -qm legacy
NOMOUNT_LEGACY_COMMIT="$(git -C "$NOMOUNT_SOURCE_FIXTURE" rev-parse HEAD)"
cat > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/nomount.h" <<'EOF'
#define NOMOUNT_BASE_VERSION "21"
#ifdef NOMOUNT_COMMIT_COUNT
    #define NOMOUNT_VERSION NOMOUNT_BASE_VERSION "-" NOMOUNT_COMMIT_COUNT
#else
    #define NOMOUNT_VERSION NOMOUNT_BASE_VERSION
#endif
EOF
cat > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/Makefile" <<'EOF'
NM_REAL_PATH := $(shell readlink -f $(src))
NOMOUNT_COMMITS := $(shell git -C $(NM_REAL_PATH) rev-list --count HEAD 2>/dev/null)
ifneq ($(NOMOUNT_COMMITS),)
ccflags-y += -DNOMOUNT_COMMIT_COUNT=\"$(NOMOUNT_COMMITS)\"
endif
obj-$(CONFIG_NOMOUNT) += nomount.o
EOF
git -C "$NOMOUNT_SOURCE_FIXTURE" add .
git -C "$NOMOUNT_SOURCE_FIXTURE" commit -qm composed
NOMOUNT_COMPOSED_COMMIT="$(git -C "$NOMOUNT_SOURCE_FIXTURE" rev-parse HEAD)"
assert_eq "21-2" "$(detect_nomount_version "$NOMOUNT_SOURCE_FIXTURE/kernel/src")" \
  "NoMount version includes the source history count"
for nomount_layout in fs common/fs; do
  for nomount_revision in legacy composed; do
    nomount_work="$NOMOUNT_FIXTURE_DIR/$nomount_layout-$nomount_revision"
    mkdir -p "$nomount_work/$nomount_layout"
    : > "$nomount_work/$nomount_layout/Makefile"
    printf '%s\n' 'menu "Filesystems"' endmenu > "$nomount_work/$nomount_layout/Kconfig"
    nomount_commit="$NOMOUNT_COMPOSED_COMMIT"
    expected_nomount_version=21-1
    if [[ "$nomount_revision" == legacy ]]; then
      nomount_commit="$NOMOUNT_LEGACY_COMMIT"
      expected_nomount_version=20
    fi
    (
      cd "$nomount_work"
      export GITHUB_ENV="$nomount_work/github-env"
      install_nomount "$NOMOUNT_SOURCE_FIXTURE" master "$nomount_commit" >/dev/null
      assert_eq "$expected_nomount_version" "$NOMOUNT_VERSION" \
        "$nomount_layout $nomount_revision integrated version"
      verify_nomount_source_integration
      grep -Fxq "nomount_version=$expected_nomount_version" nomount-source-proof.txt \
        || fail "NoMount proof does not report the compiled version"
      if (NOMOUNT_VERSION=unexpected; verify_nomount_source_integration) >/dev/null 2>&1; then
        fail "NoMount verification accepted a mismatched version"
      fi
    )
  done
done
cat > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/nomount.h" <<'EOF'
#define NOMOUNT_BASE_VERSION "23"
#ifdef NOMOUNT_COMMIT_COUNT
    #define NOMOUNT_VERSION ""NOMOUNT_BASE_VERSION" ("NOMOUNT_COMMIT_COUNT")"
#else
    #define NOMOUNT_VERSION NOMOUNT_BASE_VERSION
#endif
EOF
assert_eq "23" "$(detect_nomount_version "$NOMOUNT_SOURCE_FIXTURE/kernel/src")" \
  "vendored NoMount reports the base protocol version"
git -C "$NOMOUNT_SOURCE_FIXTURE" remote add origin https://github.com/maxsteeel/nomount.git
assert_eq "23 (2)" "$(detect_nomount_version "$NOMOUNT_SOURCE_FIXTURE/kernel/src")" \
  "standalone NoMount reports the compiled version with the commit count"
printf '%s\n' '#define NOMOUNT_VERSION UNKNOWN_VERSION_EXPRESSION' \
  > "$NOMOUNT_SOURCE_FIXTURE/kernel/src/nomount.h"
if detect_nomount_version "$NOMOUNT_SOURCE_FIXTURE/kernel/src" >/dev/null 2>&1; then
  fail "unknown NoMount version expressions must fail closed"
fi

echo "PASS: profiles, source compatibility, KPM, SUSFS floor, NoMount/ZeroMount integration, and AnyKernel protection"
