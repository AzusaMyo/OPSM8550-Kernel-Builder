#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=test-helpers.sh
. "${SCRIPT_DIR}/test-helpers.sh"
# shellcheck source=../lib/kernel-helpers.sh
. "${SCRIPT_DIR}/../lib/kernel-helpers.sh"
# shellcheck source=../lib/verify.sh
. "${SCRIPT_DIR}/../lib/verify.sh"

COMPILE_SCRIPT="${SCRIPT_DIR}/../compile-kernel.sh"
WORKFLOW_FILE="${SCRIPT_DIR}/../../.github/workflows/build.yml"
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

grep -Fq 'SukiSU KPM symbol resolver is not linked into kernelsu.o.' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM source verification does not check symbol resolver linkage"
(
  # shellcheck source=../lib/profile-data.sh
  . "$SCRIPT_DIR/../lib/profile-data.sh"
  # shellcheck source=../lib/smoke-targets.sh
  . "$SCRIPT_DIR/../lib/smoke-targets.sh"
  KSU_DRIVER_DIR=drivers
  NOMOUNT_FS_DIR=fs
  while IFS= read -r choice; do
    resolve_root_solution "$choice"
    select_smoke_targets
    if [[ "$ROOT_FLAVOR" == none ]]; then
      assert_eq 0 "${#SMOKE_TARGETS[@]}" "no root smoke targets"
      continue
    fi
    assert_eq 1 "$(printf '%s\n' "${SMOKE_TARGETS[@]}" | grep -Fxc drivers/kernelsu/)" "$choice driver count"
    for flag in SUSFS NOMOUNT ZEROMOUNT; do
      case "$flag" in
        SUSFS) target=fs/susfs.o ;;
        NOMOUNT) target=fs/nomount/nomount.o ;;
        ZEROMOUNT) target=fs/zeromount.o ;;
      esac
      enabled="ENABLE_$flag"
      assert_eq "${!enabled}" "$(printf '%s\n' "${SMOKE_TARGETS[@]}" | grep -Fxc "$target" || true)" "$choice $target"
    done
  done < <(sed -n '/^      root_solution:/,/^      build_mode:/s/^          - //p' "$WORKFLOW_FILE" | grep -v '(batch)')
)
grep -Fq 'out/${KSU_DRIVER_DIR}/kernelsu/infra/symbol_resolver.o' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not inspect the compiled symbol resolver object"
grep -Fq 'local llvm_nm="${CLANG_ROOT:?}/llvm-nm"' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not use the active LTO-aware LLVM symbol tool"
grep -Fq 'compiled symbol_resolver.o does not define find_kernel_symbol_exact' "${SCRIPT_DIR}/../lib/verify.sh" \
  || fail "KPM binary verification does not require a defined symbol resolver"
grep -Fq 'CONFIG_KPM CONFIG_KALLSYMS CONFIG_KALLSYMS_ALL' "${SCRIPT_DIR}/../lib/kernel-helpers.sh" \
  || fail "KPM preset is missing required config values"

# Verify SUSFS hook linkage detection with real compiled objects.
(
  hook_fixture="${FIXTURE_DIR}/susfs-hook-linkage"
  mkdir -p "$hook_fixture/toolchain" "$hook_fixture/out/fs" \
    "$hook_fixture/out/security/selinux/ss" "$hook_fixture/out/drivers/kernelsu"
  cd "$hook_fixture"
  CLANG_ROOT="$hook_fixture/toolchain"
  KSU_DRIVER_DIR=drivers
  KSU_TYPE=KernelSU-Next-with-susfs
  ln -s "$(command -v nm)" "$CLANG_ROOT/llvm-nm"
  hook_cc=(cc)
  if [[ "$(uname -s)" == Darwin ]]; then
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
    fail "SUSFS hook validation accepted the five unresolved symbols"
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

# Certificate host-tool repair
(
  cert_dir="$FIXTURE_DIR/extract-cert"
  mkdir -p "$cert_dir/scripts" "$cert_dir/certs"
  cd "$cert_dir"
  if detect_extract_cert_source >/dev/null; then
    fail "certificate source detection accepted a missing source"
  fi
  touch scripts/extract-cert.c
  assert_eq scripts/extract-cert.c "$(detect_extract_cert_source)" "5.15 certificate source layout"
  touch certs/extract-cert.c
  assert_eq certs/extract-cert.c "$(detect_extract_cert_source)" "6.1 certificate source layout"
)

cat > "$FIXTURE_DIR/extract-cert.c" <<'EOF'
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
repair_extract_cert_key_pass_guard "$FIXTURE_DIR/extract-cert.c" >/dev/null
if grep -Fq '#ifdef USE_PKCS11_ENGINE' "$FIXTURE_DIR/extract-cert.c"; then
  fail "extract-cert compatibility repair left the broken key_pass guards in place"
fi
assert_eq "1" "$(grep -Fc 'static const char *key_pass;' "$FIXTURE_DIR/extract-cert.c")" \
  "extract-cert key_pass declaration"
assert_eq "1" "$(grep -Fc 'key_pass = getenv("KBUILD_SIGN_PIN");' "$FIXTURE_DIR/extract-cert.c")" \
  "extract-cert key_pass assignment"
EXTRACT_CERT_REPAIRED_HASH="$(sha256sum "$FIXTURE_DIR/extract-cert.c" | cut -d' ' -f1)"
repair_extract_cert_key_pass_guard "$FIXTURE_DIR/extract-cert.c" >/dev/null
assert_eq "$EXTRACT_CERT_REPAIRED_HASH" \
  "$(sha256sum "$FIXTURE_DIR/extract-cert.c" | cut -d' ' -f1)" \
  "extract-cert repair idempotence"

cat > "$FIXTURE_DIR/provider-extract-cert.c" <<'EOF'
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
EXTRACT_CERT_PROVIDER_HASH="$(sha256sum "$FIXTURE_DIR/provider-extract-cert.c" | cut -d' ' -f1)"
repair_extract_cert_key_pass_guard "$FIXTURE_DIR/provider-extract-cert.c" >/dev/null
assert_eq "$EXTRACT_CERT_PROVIDER_HASH" \
  "$(sha256sum "$FIXTURE_DIR/provider-extract-cert.c" | cut -d' ' -f1)" \
  "provider-aware extract-cert source preservation"

# Verify KPM, SUSFS, NoMount, and ZeroMount binary checks use llvm-nm when CLANG_ROOT is set.
mkdir -p \
  "$FIXTURE_DIR/bin-verify/out/drivers/kernelsu/infra" \
  "$FIXTURE_DIR/bin-verify/out/fs/nomount" \
  "$FIXTURE_DIR/bin-verify/toolchain"
: > "$FIXTURE_DIR/bin-verify/out/drivers/kernelsu/infra/symbol_resolver.o"
: > "$FIXTURE_DIR/bin-verify/out/fs/susfs.o"
: > "$FIXTURE_DIR/bin-verify/out/fs/zeromount.o"
: > "$FIXTURE_DIR/bin-verify/out/fs/nomount/nomount.o"
printf '%s\n' '0000000000001000 T sukisu_handle_kpm' > "$FIXTURE_DIR/bin-verify/out/System.map"
cat > "$FIXTURE_DIR/bin-verify/toolchain/llvm-nm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NM_TRACE"
case "${*: -1}" in
  */infra/symbol_resolver.o)
    printf '%s\n' '0000000000000000 T find_kernel_symbol_exact'
    ;;
  */fs/susfs.o)
    printf '%s\n' '0000000000000000 T susfs_init'
    ;;
  */fs/zeromount.o)
    printf '%s\n' '0000000000000000 T zeromount_init'
    ;;
  */fs/nomount/nomount.o)
    printf '%s\n' '0000000000000000 T nomount_init'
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
chmod +x "$FIXTURE_DIR/bin-verify/toolchain/llvm-nm"
(
  cd "$FIXTURE_DIR/bin-verify"
  KSU_TYPE=SukiSU-Ultra-with-susfs-zeromount-KPM
  export KSU_DRIVER_DIR=drivers
  export CLANG_ROOT="$FIXTURE_DIR/bin-verify/toolchain"
  export KERNEL_BRANCH=test-branch
  export MODULES_BRANCH=test-branch
  export KERNEL_COMMIT=test-kernel
  export MODULES_COMMIT=test-modules
  export KSU_COMMIT=test-sukisu
  export SUSFS_REF=gki-android14-5.15
  export SUSFS_COMMIT=test-susfs
  export SUSFS_VERSION=2.3.0
  export SUSFS_PATCH_FILE=50_add_susfs_in_gki-android14-5.15.patch
  export NOMOUNT_FS_DIR=fs
  export NOMOUNT_REF=master
  export NOMOUNT_COMMIT=test-nomount
  export NOMOUNT_VERSION=23
  export ZEROMOUNT_COMMIT=test-zeromount
  export ZEROMOUNT_GKI_TAG=android14-5.15
  export NM_TRACE="$FIXTURE_DIR/bin-verify/nm.log"
  : > "$NM_TRACE"
  verify_kpm_binary_presence >/dev/null
  grep -Fq 'T find_kernel_symbol_exact' kpm-proof.txt \
    || fail "KPM proof does not record the leaf resolver definition"
  verify_susfs_binary_presence >/dev/null
  grep -Fq 'T susfs_init' susfs-proof.txt \
    || fail "SUSFS proof does not record llvm-nm object symbol"
  verify_zeromount_binary_presence >/dev/null
  grep -Fq 'T zeromount_init' zeromount-proof.txt \
    || fail "ZeroMount proof does not record llvm-nm object symbol"
  verify_nomount_binary_presence >/dev/null
  grep -Fq 'T nomount_init' nomount-proof.txt \
    || fail "NoMount proof does not record llvm-nm object symbol"
  assert_eq "1" "$(grep -c 'out/fs/susfs.o' "$NM_TRACE")" "single llvm-nm pass on susfs.o"
  assert_eq "1" "$(grep -c 'out/fs/zeromount.o' "$NM_TRACE")" "single llvm-nm pass on zeromount.o"
  assert_eq "1" "$(grep -c 'out/fs/nomount/nomount.o' "$NM_TRACE")" "single llvm-nm pass on nomount.o"
)

# Config generation and require_config_disabled (=y and =m)
(
  finasu_config="$FIXTURE_DIR/finasu.config"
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

  tristate_config="$FIXTURE_DIR/tristate.config"
  printf '%s\n' 'CONFIG_SAMPLE_MODULE=m' 'CONFIG_SAMPLE_BUILTIN=y' '# CONFIG_SAMPLE_OFF is not set' > "$tristate_config"
  require_config_disabled "$tristate_config" CONFIG_SAMPLE_OFF
  if (require_config_disabled "$tristate_config" CONFIG_SAMPLE_MODULE) >/dev/null 2>&1; then
    fail "require_config_disabled must reject tristate =m configs"
  fi
  if (require_config_disabled "$tristate_config" CONFIG_SAMPLE_BUILTIN) >/dev/null 2>&1; then
    fail "require_config_disabled must reject =y configs"
  fi
)

for KSU_TYPE in FinaSU-with-susfs FinaSU-with-nomount FinaSU-with-susfs-nomount; do
  finasu_config="$FIXTURE_DIR/$KSU_TYPE.config"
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

KPM_CONFIG_FIXTURE="$FIXTURE_DIR/kpm.config"
: > "$KPM_CONFIG_FIXTURE"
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

KSUN_NOMOUNT_CONFIG_FIXTURE="$FIXTURE_DIR/ksun-nomount.config"
: > "$KSUN_NOMOUNT_CONFIG_FIXTURE"
KSU_TYPE="KernelSU-Next-with-susfs-nomount"
apply_variant_configs "$KSUN_NOMOUNT_CONFIG_FIXTURE"
grep -q '^CONFIG_KSU_SUSFS=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount SUSFS config"
grep -q '^# CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS is not set$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next symbol hiding must stay disabled"
grep -q '^CONFIG_KEYS=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount key config"
grep -q '^CONFIG_NOMOUNT=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE" || fail "KernelSU-Next NoMount config"
if grep -q '^CONFIG_ZEROMOUNT=y$' "$KSUN_NOMOUNT_CONFIG_FIXTURE"; then
  fail "KernelSU-Next NoMount preset must not enable ZeroMount"
fi

ZEROMOUNT_CONFIG_FIXTURE="$FIXTURE_DIR/zeromount.config"
: > "$ZEROMOUNT_CONFIG_FIXTURE"
KSU_TYPE="SukiSU-Ultra-with-susfs-zeromount-KPM"
apply_variant_configs "$ZEROMOUNT_CONFIG_FIXTURE"
grep -q '^CONFIG_ZEROMOUNT=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "combined preset ZeroMount config"
grep -q '^CONFIG_KSU_SUSFS=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset SUSFS config"
grep -q '^CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset SUSFS symbol hiding config"
grep -q '^CONFIG_KPM=y$' "$ZEROMOUNT_CONFIG_FIXTURE" || fail "ZeroMount preset KPM config"
if grep -q '^CONFIG_NOMOUNT=y$' "$ZEROMOUNT_CONFIG_FIXTURE"; then
  fail "ZeroMount preset must not enable NoMount"
fi

MODULE_CONFIG_FIXTURE="$FIXTURE_DIR/module.config"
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
SCMVERSION_FIXTURE="$FIXTURE_DIR/scmversion"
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

echo "PASS: config generation, ABI/module-compat guards, certificate repair, and LTO-aware binary verification"
