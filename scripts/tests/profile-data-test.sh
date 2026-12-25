#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=test-helpers.sh
. "${SCRIPT_DIR}/test-helpers.sh"
# shellcheck source=../lib/profile-data.sh
. "${SCRIPT_DIR}/../lib/profile-data.sh"
# shellcheck source=../lib/finasu-release.sh
. "${SCRIPT_DIR}/../lib/finasu-release.sh"
# shellcheck source=../lib/root-source.sh
. "${SCRIPT_DIR}/../lib/root-source.sh"
# shellcheck source=../lib/zeromount-setup.sh
. "${SCRIPT_DIR}/../lib/zeromount-setup.sh"

profiles=()
mapfile -t profiles < <(list_build_profiles)
assert_eq "15" "${#profiles[@]}" "profile count"

WORKFLOW_FILE="${SCRIPT_DIR}/../../.github/workflows/build.yml"
ADVANCED_WORKFLOW="${SCRIPT_DIR}/../../.github/workflows/build-advanced.yml"
LEGACY_QUICK_WORKFLOW="${SCRIPT_DIR}/../../.github/workflows/build-quick.yml"
VALIDATE_WORKFLOW="${SCRIPT_DIR}/../../.github/workflows/validate.yml"
UPSTREAM_HEALTH_WORKFLOW="${SCRIPT_DIR}/../../.github/workflows/upstream-health.yml"
COMPILE_SCRIPT="${SCRIPT_DIR}/../compile-kernel.sh"
ANYKERNEL_PACKAGE_SCRIPT="${SCRIPT_DIR}/../make-anykernel-zip.sh"
RESOLVER_SCRIPT="${SCRIPT_DIR}/../resolve-profile.sh"
GIT_HELPERS_SCRIPT="${SCRIPT_DIR}/../lib/git-helpers.sh"

[[ ! -e "$LEGACY_QUICK_WORKFLOW" ]] \
  || fail "legacy build-quick.yml should be consolidated into build.yml"

# Compare the visible workflow_dispatch choices and defaults without including workflow_call inputs.
dispatch_menu() {
  awk '
    /^  workflow_dispatch:/ { dispatch = 1; next }
    /^[^ ]/ { dispatch = 0 }
    dispatch && /^      [a-z_]+:$/ { field = $1 }
    dispatch && field ~ /^(build_profile|root_solution|root_addons|build_mode):$/ &&
      /^        (default:|  - )/ { print field, $0 }
  ' "$1"
}
dispatch_inputs() {
  awk '
    /^  workflow_dispatch:/ { dispatch = 1; next }
    /^[^ ]/ { dispatch = 0 }
    dispatch && /^      [a-z0-9_]+:$/ { sub(/:$/, "", $1); print $1 }
  ' "$1"
}
dispatch_choices() {
  awk -v target="$2:" '
    /^  workflow_dispatch:/ { dispatch = 1; next }
    /^[^ ]/ { dispatch = 0 }
    dispatch && /^      [a-z0-9_]+:$/ { field = $1; next }
    dispatch && field == target && /^          - / {
      sub(/^          - /, "")
      gsub(/^"|"$/, "")
      print
    }
  ' "$1"
}

diff -u <(dispatch_menu "$WORKFLOW_FILE") <(dispatch_menu "$ADVANCED_WORKFLOW") \
  || fail "main and advanced workflows must keep build_profile, root_solution, root_addons, and build_mode synchronized"
assert_eq $'build_profile\nkernel_branch\nroot_solution\nroot_addons\nbuild_mode\nperformance_profile' \
  "$(dispatch_inputs "$WORKFLOW_FILE")" "main build workflow inputs"
assert_eq $'build_profile\nkernel_branch\nclang_choice\nroot_solution\nroot_addons\nbuild_mode\nrom_gki_module_compat\nshare_sources\nsource_commits\nop12_a16_source_commits\nperformance_profile\nmglru\nrcu_lazy\ndebug_checks\nlto\noptimization\ntcp_bbr\ncpu_uclamp\nswappiness\nzram\nio_scheduler' \
  "$(dispatch_inputs "$ADVANCED_WORKFLOW")" "advanced build workflow inputs"
grep -Fxq '    uses: ./.github/workflows/build.yml' "$ADVANCED_WORKFLOW" \
  || fail "advanced build workflow must use the shared build workflow"

# Every root preset in profiles.json must be reachable via root_solution + root_addons.
reachable_roots=()
mapfile -t ui_root_engines < <(dispatch_choices "$WORKFLOW_FILE" root_solution)
mapfile -t ui_root_addons < <(dispatch_choices "$WORKFLOW_FILE" root_addons)
for engine in "${ui_root_engines[@]}"; do
  [[ "$engine" != Batch* ]] || continue
  for addon in "${ui_root_addons[@]}"; do
    if expanded="$(expand_root_selection "$engine" "$addon" 2>/dev/null)"; then
      mapfile -t expanded_items < <(jq -r '.[]' <<< "$expanded")
      reachable_roots+=("${expanded_items[@]}")
    fi
  done
done
diff -u <(jq -r '.root_solutions[].name' "$PROFILES_JSON" | sort) \
  <(printf '%s\n' "${reachable_roots[@]}" | sort -u) \
  || fail "workflow root_solution + root_addons combinations do not match profiles.json"

# Every branch in the main workflow must exist in the advanced workflow too.
advanced_branches="$(dispatch_choices "$ADVANCED_WORKFLOW" kernel_branch)"
while IFS= read -r main_branch; do
  grep -Fxq "$main_branch" <<< "$advanced_branches" \
    || fail "main workflow branch '$main_branch' missing from advanced workflow"
done < <(dispatch_choices "$WORKFLOW_FILE" kernel_branch)

jq -e '
  .root_solutions |
  (length == (unique_by(.type) | length)) and
  ([.[] | .name, (.alias // empty)] | length == (unique | length)) and
  all(.[]; ([.susfs, .nomount, .zeromount] | all(. == null or type == "boolean")) and
           (.kpm_abi == null or .kpm_abi == 1 or .kpm_abi == 2) and
           (if .zeromount then .susfs and (.nomount | not) else true end))
' "$PROFILES_JSON" >/dev/null || fail "invalid or duplicate root solution"

for profile in "${profiles[@]}"; do
  grep -Fq -- "- ${profile}" "$WORKFLOW_FILE" \
    || fail "workflow is missing profile option: $profile"
  grep -Fq -- "- ${profile}" "$ADVANCED_WORKFLOW" \
    || fail "advanced workflow is missing profile option: $profile"
  grep -Fq -- "- profile: ${profile}" "$UPSTREAM_HEALTH_WORKFLOW" \
    || fail "upstream-health workflow is missing profile: $profile"
done

grep -Fq 'cancel-in-progress: true' "$VALIDATE_WORKFLOW" \
  || fail "validate.yml must cancel superseded runs via concurrency"

kernel_branch_input="$(sed -n '/^      kernel_branch:/,/^      clang_choice:/p' "$ADVANCED_WORKFLOW")"
grep -Fq 'type: choice' <<< "$kernel_branch_input" \
  || fail "advanced kernel branch input must be a choice"
grep -Fq -- '- Auto (recommended)' <<< "$kernel_branch_input" \
  || fail "advanced kernel branch choices must include Auto (recommended)"
grep -Fq -- '- Android 16 + 17 (crDroid batch)' <<< "$kernel_branch_input" \
  || fail "advanced kernel branch choices must include crDroid Android 16 + 17 batch"
grep -Fq -- '- "16.0"' <<< "$kernel_branch_input" \
  || fail "advanced kernel branch choices must include crDroid 16.0"
grep -Fq -- '- "17.0"' <<< "$kernel_branch_input" \
  || fail "advanced kernel branch choices must include crDroid 13 / Android 17"
grep -Fq -- '- clang-r584948 (Android 17 / crDroid 13 era)' "$ADVANCED_WORKFLOW" \
  || fail "advanced workflow must offer the crDroid 13 compiler"
assert_eq \
  "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/b896c53892be0ae507473a9f3dce67907edf4965/clang-r584948.tar.gz" \
  "${CLANG_PIN_URLS[clang-r584948]}" \
  "crDroid 13 compiler download must use the pinned AOSP revision"
grep -Fq '"CC=ccache clang"' "$COMPILE_SCRIPT" \
  || fail "compile script is not passing ccache on the make command line"
grep -Fq 'KBUILD_BUILD_TIMESTAMP=' "$COMPILE_SCRIPT" \
  || fail "compile script is missing deterministic Kbuild metadata"
if grep -Fq 'CCACHE_PREFIX' "$WORKFLOW_FILE"; then
  fail "workflow must not export ccache's reserved CCACHE_PREFIX variable"
fi
grep -Fq 'CCACHE_KEY_PREFIX' "$WORKFLOW_FILE" \
  || fail "workflow is missing the cache-key-only ccache prefix"
grep -Fq 'CCACHE_SHARED_PREFIX' "$WORKFLOW_FILE" \
  || fail "workflow is missing the cross-root ccache fallback prefix"
grep -Fq 'steps.resolve.outputs.clang_pin_hash' "$WORKFLOW_FILE" \
  || fail "workflow Clang cache key must track the resolved URL hash"
grep -Fq 'steps.resolve.outputs.packaging_tools_key' "$WORKFLOW_FILE" \
  || fail "workflow packaging-tools cache key must track packaging pins"
grep -Fq 'deps+=(clang lld llvm)' "$SCRIPT_DIR/../install-build-dependencies.sh" \
  || fail "build.yml must install distribution LLVM only in validation mode"
grep -Fq 'deps+=(gcc-aarch64-linux-gnu)' "$SCRIPT_DIR/../install-build-dependencies.sh" \
  || fail "build.yml must install gcc-aarch64-linux-gnu only for ABI 2 KPM builds"
grep -Fq 'KPM_CACHE_DIR: ${{ github.workspace }}/.packaging-tools' "$WORKFLOW_FILE" \
  || fail "build.yml must pass KPM_CACHE_DIR to compile-kernel.sh"
grep -Eq '^[[:space:]]+lld \\' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "$UPSTREAM_HEALTH_WORKFLOW is missing the LLVM linker"
grep -Eq '^[[:space:]]+llvm \\' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "$UPSTREAM_HEALTH_WORKFLOW is missing the LLVM binutils"
grep -Fq 'MODULES_CLONE_DIR="${UPSTREAM_SOC}-modules"' "$RESOLVER_SCRIPT" \
  || fail "community module checkout must preserve the upstream repository stem"
grep -Fq 'clone_repo "$MODULES_REPO" "$MODULES_BRANCH"' "${SCRIPT_DIR}/../clone-sources.sh" \
  || fail "modules checkout must use its independently resolved branch"
grep -Fq 'MAKE_ARGS+=("${KERNEL_MAKE_FLAG_ARRAY[@]}")' "$COMPILE_SCRIPT" \
  || fail "compile script must pass profile-specific flags to every make invocation"
grep -Fq 'make -j"$(nproc)" "${MAKE_ARGS[@]}" "$EXTRACT_CERT_TARGET"' "$COMPILE_SCRIPT" \
  || fail "validation mode must smoke-compile the kernel certificate host tool"
grep -Fq 'local max_attempts=5' "$GIT_HELPERS_SCRIPT" \
  || fail "git network helpers must tolerate a longer transient outage"
grep -Fq 'GIT_TERMINAL_PROMPT=0 git ls-remote' "$GIT_HELPERS_SCRIPT" \
  || fail "git ref lookup must not wait for credentials in CI"
grep -Fq 'GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" fetch' "$GIT_HELPERS_SCRIPT" \
  || fail "git fetch must not wait for credentials in CI"
assert_eq "https://github.com/osm0sis/AnyKernel3.git" "$ANYKERNEL_PIN_REPO" \
  "pins must use the canonical live AnyKernel3 repository"
assert_eq "41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1" "$ANYKERNEL_PIN_COMMIT" \
  "pins must retain the tested AnyKernel3 revision"
if grep -Fq 'Kernel-SU/AnyKernel3.git' "$RESOLVER_SCRIPT" "$PINS_JSON"; then
  fail "resolver or pins still reference the removed Kernel-SU AnyKernel3 fork"
fi
grep -Fq 'profile: SM8650 | OnePlus 12 | crDroid' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise the crDroid SM8650 certificate compatibility path"
awk '
  /- profile:/ { op12 = /profile: SM8650 \| OnePlus 12 \| crDroid$/ }
  op12 && /SukiSU Nova \+ SUSFS \+ NoMount \+ KPM \(experimental\)/ { found = 1; exit }
  END { exit !found }
' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health must exercise KPM on the crDroid OnePlus 12 source"

expected_socs=(sm7550 sm7550 sm8450 sm8450 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8650 sm8650 sm8650 sm8650)
expected_upstream_socs=(sm8550 sm8550 sm8450 sm8450 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8550 sm8650 sm8650 sm8650 sm8650)
expected_codenames=(benz benz negroni ovaltine salami salami "salami aston astonc" "salami aston astonc" aston "aston astonc" aston waffle waffle waffle waffle)
expected_devices=("benz OP5D3FL1 CPH2613" "benz OP5D3FL1 CPH2613" "negroni OP516EL1 OP516FL1" "ovaltine OP5551L1 OP5552L1" "salami OP591BL1 OP594DL1" "salami OP591BL1 OP594DL1" "salami OP591BL1 OP594DL1 aston OP5D35L1 astonc OP5CF9L1" "salami OP591BL1 OP594DL1 aston OP5D35L1 astonc OP5CF9L1" "aston OP5D35L1" "aston OP5D35L1 astonc OP5CF9L1" "aston OP5D35L1" "waffle OP5929L1 OP595DL1" "waffle OP5929L1 OP595DL1" "waffle OP5929L1 OP595DL1" "waffle OP5929L1 OP595DL1")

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
grep -Fq 'device_kernel_make_flags: ($kernel_make_flags | split(" ") | map(select(length > 0)))' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "build provenance does not record device kernel make flags"
grep -Fq "out/Module.symvers" "$WORKFLOW_FILE" \
  || fail "diagnostics do not retain the kernel module CRC table"
grep -Fq "it does not replace the ROM's system_dlkm or vendor_dlkm modules" "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "release notes do not warn about the retained ROM modules"
grep -Fq "INPUT_ROM_GKI_MODULE_COMPAT: \${{ inputs.rom_gki_module_compat || 'Strict GKI module checks (default)' }}" "$WORKFLOW_FILE" \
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
assert_eq "bakasu:1:0:0:0:" "$ROOT_FLAVOR:$ENABLE_SUSFS:$ENABLE_NOMOUNT:$ENABLE_ZEROMOUNT:$ENABLE_KPM:$KPM_ABI_VERSION" "BakaSU+SUSFS capabilities"
for finasu_choice in 'FinaSU (experimental)' 'FinaSU + SUSFS (experimental)' \
  'FinaSU + NoMount (experimental)' 'FinaSU + SUSFS + NoMount (experimental)'; do
  resolve_root_solution "$finasu_choice"
  assert_eq "finasu" "$ROOT_FLAVOR" "$finasu_choice flavor"
done
for bakasu_suffix in "" " + SUSFS" " + SUSFS + NoMount (experimental)" " + SUSFS + ZeroMount (experimental)"; do
  resolve_root_solution "BakaSU${bakasu_suffix}"
  bakasu_type="$KSU_TYPE"
  legacy_suffix="$bakasu_suffix"
  [[ "$legacy_suffix" != " + SUSFS" ]] || legacy_suffix=" + susfs"
  resolve_root_solution "ReSukiSU${legacy_suffix}"
  assert_eq "$bakasu_type" "$KSU_TYPE" "legacy ReSukiSU${legacy_suffix} mapping"
done
resolve_root_solution "KernelSU-Next + SUSFS"
assert_eq "KernelSU-Next-with-susfs" "$KSU_TYPE" "KernelSU-Next SUSFS root mapping"
resolve_root_solution "KernelSU-Next + SUSFS + NoMount (experimental)"
assert_eq "KernelSU-Next-with-susfs-nomount" "$KSU_TYPE" "KernelSU-Next NoMount root mapping"
resolve_root_solution "KernelSU-Next + SUSFS + ZeroMount (experimental)"
assert_eq "KernelSU-Next-with-susfs-zeromount" "$KSU_TYPE" "KernelSU-Next ZeroMount root mapping"
resolve_root_solution "BakaSU + SUSFS + NoMount (experimental)"
assert_eq "BakaSU-with-susfs-nomount" "$KSU_TYPE" "NoMount root mapping"
for suffix in "KPM" "SUSFS + KPM" "SUSFS + NoMount + KPM"; do
  resolve_root_solution "SukiSU Nova + $suffix (experimental)"
  nova_type="$KSU_TYPE"
  resolve_root_solution "SukiSU Ultra + $suffix (experimental)"
  assert_eq "$nova_type" "$KSU_TYPE" "legacy SukiSU Ultra $suffix mapping"
done
resolve_root_solution "SukiSU Nova + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-KPM" "$KSU_TYPE" "KPM root mapping"
assert_eq "sukisu:0:0:0:1:2" "$ROOT_FLAVOR:$ENABLE_SUSFS:$ENABLE_NOMOUNT:$ENABLE_ZEROMOUNT:$ENABLE_KPM:$KPM_ABI_VERSION" "SukiSU KPM capabilities"
resolve_root_solution "SukiSU Nova + SUSFS + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-KPM" "$KSU_TYPE" "SukiSU SUSFS/KPM root mapping"
resolve_root_solution "SukiSU Nova + SUSFS + NoMount + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-nomount-KPM" "$KSU_TYPE" "SukiSU SUSFS/NoMount/KPM root mapping"
resolve_root_solution "SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)"
assert_eq "SukiSU-Ultra-with-susfs-zeromount-KPM" "$KSU_TYPE" "SukiSU SUSFS/ZeroMount/KPM root mapping"
assert_eq "sukisu:1:0:1:1:1" "$ROOT_FLAVOR:$ENABLE_SUSFS:$ENABLE_NOMOUNT:$ENABLE_ZEROMOUNT:$ENABLE_KPM:$KPM_ABI_VERSION" "SukiSU ZeroMount capabilities"
resolve_root_solution "BakaSU + SUSFS + ZeroMount (experimental)"
assert_eq "BakaSU-with-susfs-zeromount" "$KSU_TYPE" "BakaSU ZeroMount root mapping"
if parse_ksu_capabilities "Unknown-Root-Type" >/dev/null 2>&1; then
  fail "parse_ksu_capabilities must reject unknown root types"
fi

root_source "KernelSU-Next-with-susfs-nomount"
assert_eq "https://github.com/pershoot/KernelSU-Next.git" "$KSU_REPO" "KernelSU-Next NoMount repo"
assert_eq "dev-susfs" "$KSU_REF" "KernelSU-Next NoMount ref"
assert_eq "980cce072b9f62406de0779b30b9632e8e0fcd25" "$KSU_COMMIT" "KernelSU-Next NoMount commit"

grep -Fq -- '- Batch (SukiSU + BakaSU + KernelSU-Next)' "$WORKFLOW_FILE" \
  || fail "workflow is missing the three-variant batch root option"
grep -Fq 'name: Build ${{ matrix.root_solution }}' "$WORKFLOW_FILE" \
  || fail "workflow build job does not use the root-solution matrix"
assert_eq '["SukiSU Nova + KPM (experimental)","BakaSU","KernelSU-Next"]' \
  "$(expand_root_selection 'Batch (SukiSU + BakaSU + KernelSU-Next)' 'None')" \
  "batch None root expansion"
assert_eq '["SukiSU Nova + SUSFS + KPM (experimental)","BakaSU + SUSFS","KernelSU-Next + SUSFS"]' \
  "$(expand_root_selection 'Batch (SukiSU + BakaSU + KernelSU-Next)' 'SUSFS')" \
  "batch SUSFS root expansion"
assert_eq '["SukiSU Nova + SUSFS + NoMount + KPM (experimental)","BakaSU + SUSFS + NoMount (experimental)","KernelSU-Next + SUSFS + NoMount (experimental)"]' \
  "$(expand_root_selection 'Batch (SukiSU + BakaSU + KernelSU-Next)' 'SUSFS + NoMount (experimental)')" \
  "batch SUSFS + NoMount root expansion"
assert_eq '["SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)","BakaSU + SUSFS + ZeroMount (experimental)","KernelSU-Next + SUSFS + ZeroMount (experimental)"]' \
  "$(expand_root_selection 'Batch (SukiSU + BakaSU + KernelSU-Next)' 'SUSFS + ZeroMount (experimental)')" \
  "batch SUSFS + ZeroMount root expansion"
assert_eq '["SukiSU Nova + SUSFS + NoMount + KPM (experimental)","BakaSU + SUSFS + NoMount (experimental)","KernelSU-Next + SUSFS + NoMount (experimental)"]' \
  "$(expand_root_selection 'Build all 3 featured SUSFS variants (batch)' 'None')" \
  "legacy featured SUSFS batch expansion"
assert_eq '["SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)","BakaSU + SUSFS + ZeroMount (experimental)","KernelSU-Next + SUSFS + ZeroMount (experimental)"]' \
  "$(expand_root_selection 'Build all 3 ZeroMount variants (batch)' 'None')" \
  "legacy ZeroMount batch expansion"
for invalid_pair in \
  'No root changes|SUSFS' \
  'No root changes|SUSFS + NoMount (experimental)' \
  'Official KernelSU|SUSFS' \
  'KowSU|SUSFS' \
  'KernelSU-Next|NoMount only (FinaSU experimental)' \
  'BakaSU|NoMount only (FinaSU experimental)' \
  'SukiSU + KPM (experimental)|NoMount only (FinaSU experimental)' \
  'Batch (SukiSU + BakaSU + KernelSU-Next)|NoMount only (FinaSU experimental)' \
  'FinaSU (experimental)|SUSFS + ZeroMount (experimental)' \
  'KernelSU-Next + SUSFS|SUSFS' \
  'Build all 3 featured SUSFS variants (batch)|SUSFS'; do
  IFS='|' read -r bad_engine bad_addon <<< "$invalid_pair"
  if expand_root_selection "$bad_engine" "$bad_addon" >/dev/null 2>&1; then
    fail "expand_root_selection accepted invalid combination: $bad_engine + $bad_addon"
  fi
done
grep -Fq 'ARTIFACT_NAME="kernel-package-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-${KSU_TYPE}${ANDROID_VARIANT:+-${ANDROID_VARIANT}}"' "$SCRIPT_DIR/../set-build-metadata.sh" \
  || fail "workflow package artifact names must be unique across the batch matrix"
grep -Fq 'SukiSU Nova + SUSFS + NoMount + KPM (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing the combined SukiSU SUSFS/NoMount/KPM preset"
grep -Fq 'KernelSU-Next + SUSFS + NoMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing KernelSU-Next NoMount"
grep -Fq 'KernelSU-Next + SUSFS + ZeroMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing KernelSU-Next ZeroMount"
grep -Fq 'BakaSU + SUSFS + ZeroMount (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing BakaSU ZeroMount"
grep -Fq 'SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)' "$UPSTREAM_HEALTH_WORKFLOW" \
  || fail "upstream health is missing SukiSU ZeroMount"
assert_eq "2978dcad87dc7055e2e4596c603313c553a9a4b4" "$ZEROMOUNT_PIN_COMMIT" \
  "ZeroMount patch source is not pinned to the tested commit"
for zeromount_tag in android13-5.10 android13-5.15 android14-5.15 android14-6.1; do
  [[ "$(zeromount_patch_sha256 "$zeromount_tag")" =~ ^[0-9a-f]{64}$ ]] \
    || fail "ZeroMount checksum mapping is missing for $zeromount_tag"
done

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
for ver in clang-r584948 clang-r596125 clang-r416183b1 clang-r450784d clang-r487747c clang-r536225 clang-r547379 clang-r563880c; do
  [[ "$(clang_pin_url_hash "$ver")" =~ ^[0-9a-f]{16}$ ]] || fail "clang_pin_url_hash missing for $ver"
done
[[ "$(packaging_tools_cache_key)" =~ ^[0-9a-f]{16}$ ]] || fail "packaging_tools_cache_key invalid"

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

infer_android_versions oneplus/sm8550_v_15.0.0_oneplus11
assert_eq "15" "$SUPPORTED_ANDROID_VERSIONS" "OnePlus Android 15 detection"
infer_android_versions sixteen-qpr2
assert_eq "16" "$SUPPORTED_ANDROID_VERSIONS" "Android 16 development detection"

while IFS= read -r branch; do
  [[ "$branch" != 'Auto (recommended)' && "$branch" != 'Android 16 + 17 (crDroid batch)' ]] || continue
  infer_android_versions "$branch"
  [[ -n "$SUPPORTED_ANDROID_VERSIONS" ]] || fail "missing Android version for $branch"
done < <(dispatch_choices "$ADVANCED_WORKFLOW" kernel_branch)
for branch in rr-17.0-test rr-17x0 lineage-240 lineage-23wrong 17.invalid android170 android14-6.1 sixteen-old seventeen2 oneplus/sm8550_b_160_oneplus11 main; do
  infer_android_versions "$branch"
  assert_eq "" "$SUPPORTED_ANDROID_VERSIONS" "ambiguous Android branch $branch"
done

RESOLVER_FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$RESOLVER_FIXTURE_DIR"' EXIT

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
      grep -Fq "Select 'Auto (recommended)'" "$BRANCH_FIXTURE/log" \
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

for mode in "Full build (artifact only)" "Full build and publish release" "Patch/config validation only"; do
  status=0
  PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
    INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)' \
    INPUT_BRANCH_MODE=manual INPUT_KERNEL_BRANCH=lineage-240 \
    INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE="$mode" \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    GITHUB_ENV=/dev/null GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null \
    bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" || status=$?
  grep -Fq 'Unknown Android version' "$RESOLVER_FIXTURE_DIR/log" || fail "missing unknown ROM diagnostic"
  if [[ "$mode" == "Patch/config validation only" ]]; then
    assert_eq 0 "$status" "allow unknown branch validation"
  else
    assert_eq 1 "$status" "block unversioned package"
  fi
done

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

# The RR repositories default to Lineage branches, so Auto must use the manifest.
grep -Fxq 'rr-17.0' < <(dispatch_choices "$WORKFLOW_FILE" kernel_branch) \
  || fail 'main workflow must offer the Resurrected Remix branch'
(
  export PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT
  export INPUT_BUILD_PROFILE='SM8650 | OnePlus 12 | Resurrected Remix'
  export INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)'
  export INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Full build (artifact only)'
  export GITHUB_ENV="$RESOLVER_FIXTURE_DIR/rr.env" GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null
  INPUT_KERNEL_BRANCH='Auto (recommended)' bash "$RESOLVER_SCRIPT"
  for field in PROFILE_ID=sm8650-oneplus12-resurrected-remix SOURCE_SLUG=resurrected-remix \
      KERNEL_REPO=https://github.com/jeanrivera/android_kernel_oneplus_sm8650.git \
      MODULES_REPO=https://github.com/jeanrivera/android_kernel_oneplus_sm8650-modules.git \
      KERNEL_BRANCH=rr-17.0 MODULES_BRANCH=rr-17.0 SUPPORTED_ANDROID_VERSIONS=17 \
      CLANG_VERSION=clang-r596125 ROM_GKI_MODULE_COMPAT=0 \
      'KERNEL_MAKE_FLAGS=CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_WAFFLE_DTB=y'; do
    grep -Fxq "$field" "$GITHUB_ENV" || fail "Resurrected Remix resolver missing $field"
  done
  if INPUT_KERNEL_BRANCH=17.0 bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" 2>&1; then
    fail 'Resurrected Remix accepted a crDroid branch'
  fi
  grep -Fq "requires 'rr-17.0' for both source trees" "$RESOLVER_FIXTURE_DIR/log" \
    || fail 'Resurrected Remix branch rejection did not identify the required branch'
)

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
  expected_driver=980cce072b9f62406de0779b30b9632e8e0fcd25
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

for invalid_batch_case in unsupported-profile unexpanded-mode unexpanded-unified-branch invalid-flag; do
  invalid_profile='SM8550 | OnePlus 11 / 12R | LineageOS (recommended)'
  invalid_mode=manual
  invalid_branch=16.0
  invalid_flag=1
  if [[ "$invalid_batch_case" == unexpanded-mode ]]; then
    invalid_profile='SM8550 | OnePlus 11 / 12R | crDroid'
    invalid_mode='Build Android 16 + 17 (crDroid batch)'
  elif [[ "$invalid_batch_case" == unexpanded-unified-branch ]]; then
    invalid_profile='SM8550 | OnePlus 11 / 12R | crDroid'
    invalid_mode=''
    invalid_branch='Android 16 + 17 (crDroid batch)'
    invalid_flag=0
  elif [[ "$invalid_batch_case" == invalid-flag ]]; then
    invalid_flag=2
  fi
  : > "$RESOLVER_FIXTURE_DIR/env"
  if INPUT_BUILD_PROFILE="$invalid_profile" INPUT_BRANCH_MODE="$invalid_mode" \
    INPUT_KERNEL_BRANCH="$invalid_branch" INPUT_ANDROID_BATCH_BUILD="$invalid_flag" \
    INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
    INPUT_ROOT_SOLUTION='No root changes' INPUT_BUILD_MODE='Patch/config validation only' \
    GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
    GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
      bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log" 2>&1; then
    fail "resolver accepted invalid Android batch case: $invalid_batch_case"
  fi
  [[ ! -s "$RESOLVER_FIXTURE_DIR/env" ]] || fail 'invalid Android batch exported a partial profile'
done

# Verify unified INPUT_KERNEL_BRANCH + INPUT_ROOT_ADDONS work directly in resolve-profile.sh.
: > "$RESOLVER_FIXTURE_DIR/env"
PATH="$RESOLVER_FIXTURE_DIR/bin:$PATH" RESOLVER_REAL_GIT="$RESOLVER_REAL_GIT" \
  INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid' \
  INPUT_KERNEL_BRANCH='Auto (recommended)' \
  INPUT_CLANG_CHOICE='Recommended (auto-select based on branch)' \
  INPUT_ROOT_SOLUTION='SukiSU + KPM (experimental)' \
  INPUT_ROOT_ADDONS='SUSFS + NoMount (experimental)' \
  INPUT_BUILD_MODE='Patch/config validation only' \
  GITHUB_ENV="$RESOLVER_FIXTURE_DIR/env" GITHUB_OUTPUT="$RESOLVER_FIXTURE_DIR/output" \
  GITHUB_STEP_SUMMARY="$RESOLVER_FIXTURE_DIR/summary" \
    bash "$RESOLVER_SCRIPT" > "$RESOLVER_FIXTURE_DIR/log"
for expected_field in KERNEL_BRANCH=17.0 CLANG_VERSION=clang-r584948 \
    KSU_TYPE=SukiSU-Ultra-with-susfs-nomount-KPM ENABLE_SUSFS=1 ENABLE_NOMOUNT=1 ENABLE_KPM=1 KPM_ABI_VERSION=2; do
  grep -Fxq "$expected_field" "$RESOLVER_FIXTURE_DIR/env" \
    || fail "unified resolver input missing $expected_field"
done

# SUSFS variants retain tested root revisions while other presets follow main.
for suki_preset in \
  'SukiSU Nova + KPM (experimental)' \
  'SukiSU Nova + SUSFS + KPM (experimental)' \
  'SukiSU Nova + SUSFS + NoMount + KPM (experimental)' \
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
    ReSukiSU*SUSFS*|ReSukiSU*susfs*) expected_commit=963810b7a14406599ced98b8d64107921b01a951 ;;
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
  export BAKASU_RESOLVER_FIXTURE="${RESOLVER_FIXTURE_DIR}/bakasu-resolver"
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
        if [[ "$ENABLE_SUSFS" == 1 ]]; then
          susfs_ref="${bakasu_susfs_refs[$target]}"
          if [[ "$ENABLE_ZEROMOUNT" == 1 ]]; then
            expected_version=2.3.0
            expected_commit=fa8311f632a215b5381ec644627c6198d1e8a13e
            expected_susfs="$(su_session_compatible_susfs_commit "$susfs_ref")"
          else
            expected_version=2.4.0
            expected_commit=963810b7a14406599ced98b8d64107921b01a951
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
          grep -Fxq 'ls-remote --exit-code --heads https://github.com/Baka-SU/BakaSU.git refs/heads/main' \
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

echo "PASS: profiles, root capabilities, Clang/SUSFS/Android mappings, and resolver pins"
