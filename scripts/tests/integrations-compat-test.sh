#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=test-helpers.sh
. "${SCRIPT_DIR}/test-helpers.sh"
# shellcheck source=../lib/profile-data.sh
. "${SCRIPT_DIR}/../lib/profile-data.sh"
# shellcheck source=../lib/git-helpers.sh
. "${SCRIPT_DIR}/../lib/git-helpers.sh"
# shellcheck source=../lib/kernel-helpers.sh
. "${SCRIPT_DIR}/../lib/kernel-helpers.sh"
# shellcheck source=../lib/ksu-setup.sh
. "${SCRIPT_DIR}/../lib/ksu-setup.sh"
# shellcheck source=../lib/susfs-apply.sh
. "${SCRIPT_DIR}/../lib/susfs-apply.sh"
# shellcheck source=../lib/nomount-setup.sh
. "${SCRIPT_DIR}/../lib/nomount-setup.sh"
# shellcheck source=../lib/zeromount-setup.sh
. "${SCRIPT_DIR}/../lib/zeromount-setup.sh"
# shellcheck source=../lib/verify.sh
. "${SCRIPT_DIR}/../lib/verify.sh"

SUSFS_APPLY_SCRIPT="${SCRIPT_DIR}/../lib/susfs-apply.sh"
ZEROMOUNT_SETUP_SCRIPT="${SCRIPT_DIR}/../lib/zeromount-setup.sh"
SUKISU_SUSFS_COMPAT_PATCH="${SCRIPT_DIR}/../patches/sukisu-susfs-core-init-compat.patch"
SUKISU_SUSFS_POLICY_COMPAT_PATCH="${SCRIPT_DIR}/../patches/sukisu-susfs-policy-compat.patch"

FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

# Verify install_ksu_variant routes every non-None preset to the expected owner/repo.
(
  expected_routes=(
    "Official-KernelSU|tiann|KernelSU"
    "KernelSU-Next|KernelSU-Next|KernelSU-Next"
    "KernelSU-Next-with-susfs|pershoot|KernelSU-Next"
    "KernelSU-Next-with-susfs-nomount|pershoot|KernelSU-Next"
    "KernelSU-Next-with-susfs-zeromount|pershoot|KernelSU-Next"
    "KowSU|KOWX712|KernelSU"
    "FinaSU|LyraVoid|FinaSU"
    "FinaSU-with-susfs|LyraVoid|FinaSU"
    "FinaSU-with-nomount|LyraVoid|FinaSU"
    "FinaSU-with-susfs-nomount|LyraVoid|FinaSU"
    "SukiSU-Ultra-with-KPM|SukiSU-Nova|SukiSU-Nova"
    "SukiSU-Ultra-with-susfs-KPM|SukiSU-Nova|SukiSU-Nova"
    "SukiSU-Ultra-with-susfs-nomount-KPM|SukiSU-Nova|SukiSU-Nova"
    "SukiSU-Ultra-with-susfs-zeromount-KPM|SukiSU-Nova|SukiSU-Nova"
    "BakaSU|Baka-SU|BakaSU"
    "BakaSU-with-susfs|Baka-SU|BakaSU"
    "BakaSU-with-susfs-nomount|Baka-SU|BakaSU"
    "BakaSU-with-susfs-zeromount|Baka-SU|BakaSU"
  )
  for entry in "${expected_routes[@]}"; do
    IFS='|' read -r ksu_type expected_owner expected_repo <<< "$entry"
    KSU_COMMIT=1111111111111111111111111111111111111111
    setup_kernelsu_repo() {
      assert_eq "$expected_owner" "$1" "$ksu_type owner"
      assert_eq "$expected_repo" "$2" "$ksu_type repo"
      assert_eq "$KSU_COMMIT" "$3" "$ksu_type commit"
    }
    install_ksu_variant "$ksu_type"
  done
  install_ksu_variant "None"
)

# Test git_checkout_pinned_commit happy path and invalid commit rejection
(
  upstream="$FIXTURE_DIR/pinned-upstream"
  dest="$FIXTURE_DIR/pinned-dest"
  git init -q "$upstream"
  git -C "$upstream" config user.name fixture
  git -C "$upstream" config user.email fixture@example.invalid
  echo hello > "$upstream/file.txt"
  git -C "$upstream" add file.txt
  git -C "$upstream" commit -qm initial
  commit="$(git -C "$upstream" rev-parse HEAD)"
  git_checkout_pinned_commit "$upstream" "$commit" "$dest" "test-repo"
  assert_eq "$commit" "$(git -C "$dest" rev-parse HEAD)" "git_checkout_pinned_commit HEAD"
  if git_checkout_pinned_commit "$upstream" "not-a-sha" "$dest" "test-repo" >/dev/null 2>&1; then
    fail "git_checkout_pinned_commit accepted non-SHA commit"
  fi
)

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

version_is_at_least 2.3.0 2.3.0 || fail "SUSFS minimum version equality"
version_is_at_least 2.3.1 2.3.0 || fail "SUSFS newer version acceptance"
if version_is_at_least 2.2.9 2.3.0; then
  fail "SUSFS old version rejection"
fi

# ZeroMount stat declaration compatibility repair
ZEROMOUNT_FIXTURE_DIR="$FIXTURE_DIR/zeromount"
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

# Known SUSFS vendor drift rejects and SELinux symbol hiding compatibility
SUSFS_VENDOR_FIXTURE_DIR="$FIXTURE_DIR/susfs-vendor"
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

# NoMount version detection and source integration
NOMOUNT_FIXTURE_DIR="$FIXTURE_DIR/nomount"
mkdir -p "$NOMOUNT_FIXTURE_DIR"
printf '%s\n' 'menu "one"' endmenu 'menu "two"' endmenu > "$NOMOUNT_FIXTURE_DIR/Kconfig"
insert_line_before_last_match \
  "$NOMOUNT_FIXTURE_DIR/Kconfig" \
  endmenu \
  'source "fs/nomount/Kconfig"'
assert_eq "4" "$(grep -nF 'source "fs/nomount/Kconfig"' "$NOMOUNT_FIXTURE_DIR/Kconfig" | cut -d: -f1)" \
  "NoMount Kconfig insertion"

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

echo "PASS: KSU routing, pinned git checkouts, SUSFS/ZeroMount/SELinux drift recovery, and NoMount integration"
