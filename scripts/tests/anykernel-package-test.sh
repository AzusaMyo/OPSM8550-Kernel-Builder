#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=test-helpers.sh
. "${SCRIPT_DIR}/test-helpers.sh"
# shellcheck source=../lib/profile-data.sh
. "${SCRIPT_DIR}/../lib/profile-data.sh"
# shellcheck source=../lib/finasu-release.sh
. "${SCRIPT_DIR}/../lib/finasu-release.sh"
# shellcheck source=../lib/anykernel-helpers.sh
. "${SCRIPT_DIR}/../lib/anykernel-helpers.sh"

ANYKERNEL_PACKAGE_SCRIPT="${SCRIPT_DIR}/../make-anykernel-zip.sh"
ANYKERNEL_TEMPLATE="${SCRIPT_DIR}/../templates/anykernel.sh"
sh -n "$ANYKERNEL_TEMPLATE" || fail "AnyKernel device template has invalid shell syntax"

grep -Fq 'sanitize_cached_anykernel_checkout AnyKernel3' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must sanitize a restored checkout"
grep -Fq 'install_anykernel_template "$ANYKERNEL_TEMPLATE" "$ANYKERNEL_SCRIPT"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must install the device-specific flash template"
grep -Fq 'patch_anykernel_app_flash_staging "$ANYKERNEL_UPDATE_BINARY"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must move app-triggered flashes out of app-private data"
grep -Fq 'install_anykernel_arm64_magiskboot \' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "KPM packaging must replace AnyKernel's legacy ARM MagiskBoot"
grep -Fq 'prepare_anykernel_arm64_toolset "${ANYKERNEL_STAGE}/tools"' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "KPM packaging must reject remaining non-AArch64 runtime tools"
grep -Fq 'add_anykernel_preflight_diagnostics \' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must report the device and BusyBox ABIs"
grep -Fq 'git checkout -q --force --detach FETCH_HEAD' "$ANYKERNEL_PACKAGE_SCRIPT" \
  || fail "AnyKernel packaging must force the pinned detached checkout"

FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

ANYKERNEL_FIXTURE="$FIXTURE_DIR/anykernel.sh"
UPDATE_BINARY_FIXTURE="$FIXTURE_DIR/update-binary"
APP_STAGING_FIXTURE="$FIXTURE_DIR/app-staging.sh"
ANYKERNEL_CACHE_FIXTURE_DIR="$FIXTURE_DIR/cache-check"
ANYKERNEL_PACKAGE_FIXTURE_DIR="$FIXTURE_DIR/package"
ANYKERNEL_SLOT_FIXTURE_DIR="$FIXTURE_DIR/slot"
mkdir -p "$ANYKERNEL_CACHE_FIXTURE_DIR" "$ANYKERNEL_PACKAGE_FIXTURE_DIR" "$ANYKERNEL_SLOT_FIXTURE_DIR"

ANYKERNEL_TEMPLATE_FIXTURE="$FIXTURE_DIR/template-anykernel.sh"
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
test_slot_target() (
  cd "$ANYKERNEL_SLOT_FIXTURE_DIR"
  TEST_RESOLVED_SLOT="$1" TEST_RESOLVED_BLOCK="/dev/block/by-name/$2" \
    TEST_TRACE="$SLOT_TRACE" sh anykernel.sh
)
for slot in _a _b; do
  test_slot_target "$slot" "boot$slot"
  assert_eq $'split\nflash' "$(cat "$SLOT_TRACE")" "verified active-slot flash path"
  rm -f "$SLOT_TRACE"
  for block in boot_a boot_b "init_boot$slot" "vendor_boot$slot" "otherboot$slot" boot; do
    [[ "$block" != "boot$slot" ]] || continue
    status=0
    test_slot_target "$slot" "$block" >/dev/null 2>&1 || status=$?
    assert_eq 97 "$status" "reject $block on $slot"
    test ! -e "$SLOT_TRACE" || fail "AnyKernel touched $block before rejection"
  done
done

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
  'do_devicecheck;' 'do_versioncheck;' \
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
cat > "$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin/readelf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '  Class:                             ELF64'
printf '%s\n' '  Machine:                           AArch64'
EOF
chmod +x \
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
    KERNEL_BRANCH=16.0 \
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
  # Cached AnyKernel3 checkout must remain clean (no Image or modified files).
  test ! -e "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3/Image" \
    || fail "AnyKernel packaging polluted the cached AnyKernel3 checkout with Image"
  test -z "$(git -C "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/AnyKernel3" status --porcelain)" \
    || fail "AnyKernel packaging left dirty tracked files in AnyKernel3 cache"

  unpack_dir="$FIXTURE_DIR/unpack-$busybox_source"
  mkdir -p "$unpack_dir"
  unzip -q "$kpm_zip" -d "$unpack_dir"
  grep -Fxq 'ui_print " " "Kernel developer: AzusaMyo @ xda-developers" " ";' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not show the requested kernel developer"
  grep -Fxq 'split_boot;' "$unpack_dir/anykernel.sh" \
    || fail "AnyKernel package does not split ramdiskless boot images"
  grep -Fxq 'flash_boot;' "$unpack_dir/anykernel.sh" \
    || fail "AnyKernel package does not flash ramdiskless boot images"
  grep -Fxq 'SLOT_SELECT=active;' "$unpack_dir/anykernel.sh" \
    || fail "AnyKernel package does not force active-slot flashing"
  grep -Fq 'Active-slot boot target verification failed' "$unpack_dir/anykernel.sh" \
    || fail "AnyKernel package does not verify the resolved active-slot boot target"
  if grep -Eq '^[[:space:]]*(dump_boot|write_boot);' "$unpack_dir/anykernel.sh"; then
    fail "AnyKernel package still attempts to unpack a boot ramdisk"
  fi
  assert_eq "${busybox_source}-arm64-busybox" \
    "$(cat "$unpack_dir/tools/busybox")" \
    "KPM AnyKernel arm64 BusyBox replacement"
  assert_eq "755" \
    "$(stat -c '%a' "$unpack_dir/tools/busybox")" \
    "KPM AnyKernel arm64 BusyBox permissions"
  assert_eq "magisk-arm64-magiskboot" \
    "$(cat "$unpack_dir/tools/magiskboot")" \
    "KPM AnyKernel arm64 MagiskBoot replacement"
  assert_eq "755" \
    "$(stat -c '%a' "$unpack_dir/tools/magiskboot")" \
    "KPM AnyKernel arm64 MagiskBoot permissions"
  for optional_tool in fec httools_static lptools_static magiskpolicy snapshotupdater_static; do
    test ! -e "$unpack_dir/tools/$optional_tool" \
      || fail "KPM AnyKernel retained incompatible optional tool: $optional_tool"
  done
  grep -Fq 'export AKHOME=/data/local/tmp/anykernel-$$;' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not stage app-triggered flashes in executable temporary storage"
  grep -Fq 'AnyKernel work directory: $AKHOME' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel package does not report its effective staging directory"
  grep -Fq 'Bundled BusyBox ABI: arm64' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not report its arm64 BusyBox"
  grep -Fq 'Bundled MagiskBoot ABI: arm64' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not report its arm64 MagiskBoot"
  grep -Fq 'Removing incompatible app-injected mkbootfs' \
    "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "KPM AnyKernel package does not remove the manager's ARM32 mkbootfs"
  sh -n "$unpack_dir/META-INF/com/google/android/update-binary" \
    || fail "AnyKernel preflight diagnostics produced invalid shell syntax"
  PREFLIGHT_UPDATER_HASH="$(sha256sum "$unpack_dir/META-INF/com/google/android/update-binary" | cut -d' ' -f1)"
  patch_anykernel_app_flash_staging "$unpack_dir/META-INF/com/google/android/update-binary"
  add_anykernel_preflight_diagnostics "$unpack_dir/META-INF/com/google/android/update-binary" arm64 true
  assert_eq "$PREFLIGHT_UPDATER_HASH" \
    "$(sha256sum "$unpack_dir/META-INF/com/google/android/update-binary" | cut -d' ' -f1)" \
    "AnyKernel preflight diagnostics idempotence"
done

# Cache-hit AnyKernel3 packaging must succeed offline without calling git fetch.
(
  cd "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work"
  export PERFORMANCE_PLAN
  PERFORMANCE_PLAN="$(INPUT_PERFORMANCE_PROFILE="D - Balanced" python3 "$SCRIPT_DIR/../kernel_tuning.py" plan)"
  printf '%s\n' CONFIG_LRU_GEN=y CONFIG_LRU_GEN_ENABLED=y CONFIG_RCU_LAZY=y \
    '# CONFIG_RCU_LAZY_DEFAULT_OFF is not set' > sm8650/out/.config
  PATH="$ANYKERNEL_PACKAGE_FIXTURE_DIR/bin:$PATH" \
  SOC=sm8650 \
  PROFILE_ID=sm8650-oneplus12-crdroid \
  TARGET_NAME='OnePlus 12' \
  ROM_RELEASE=crDroid-13.2-20261222-waffle \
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
  ANYKERNEL_REPO="$ANYKERNEL_PACKAGE_FIXTURE_DIR/nonexistent-upstream" \
  ANYKERNEL_COMMIT="$ANYKERNEL_PACKAGE_COMMIT" \
  bash "$ANYKERNEL_PACKAGE_SCRIPT" >/dev/null
)
jq -e '.rom_release == "crDroid-13.2-20261222-waffle"' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/build-info.json" >/dev/null \
  || fail "Missing ROM release in build metadata"
grep -Fq 'ROM release: crDroid-13.2-20261222-waffle' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/release-notes.md" \
  || fail "Missing ROM release in release notes"
tuning_tag="$(jq -er '.performance.tag | select(startswith("Balanced-"))' "$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/build-info.json")"
op12_zip="$ANYKERNEL_PACKAGE_FIXTURE_DIR/work/release-assets/sm8650-oneplus12-crdroid_KernelSU-Next-with-susfs_111111111111_20260101_000002_crDroid-13.2-20261222-waffle_rom-gki-compat_${tuning_tag}.zip"
test -s "$op12_zip" \
  || fail "OnePlus 12 package with cached AnyKernel3 checkout was not produced"
op12_unpack="$FIXTURE_DIR/unpack-op12"
mkdir -p "$op12_unpack"
unzip -q "$op12_zip" -d "$op12_unpack"
grep -Fxq "cpu='3'" "$op12_unpack/performance.sh" || fail "missing Balanced CPU setting"
grep -Fxq "swap='100'" "$op12_unpack/performance.sh" || fail "missing Balanced swap setting"
grep -Fxq 'supported.versions=17' "$op12_unpack/anykernel.sh" \
  || fail "crDroid 13 OnePlus 12 package does not enforce Android 17"
assert_eq "magisk-arm64-magiskboot" \
  "$(cat "$op12_unpack/tools/magiskboot")" \
  "OnePlus 12 MagiskBoot replacement"
assert_eq "magisk-arm64-busybox" \
  "$(cat "$op12_unpack/tools/busybox")" \
  "OnePlus 12 BusyBox replacement"
grep -Fq 'Bundled MagiskBoot ABI: arm64' \
  "$op12_unpack/META-INF/com/google/android/update-binary" \
  || fail "OnePlus 12 package does not report arm64 MagiskBoot"
grep -Fq 'Removing incompatible app-injected mkbootfs' \
  "$op12_unpack/META-INF/com/google/android/update-binary" \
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
    KERNEL_BRANCH="$package_android.0" \
    MODULES_BRANCH="$package_android.0" \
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
    zip_file="test-profile_${finasu_package_type}_111111111111_20260101_000003${package_suffix}.zip"
    unzip -p "$zip_file" build-info.json | cmp - build-info.json || fail 'FinaSU ZIP provenance differs from external build-info'
    grep -Fq "$FINASU_MANAGER_URL" release-notes.md || fail 'FinaSU release notes omit the paired manager'
    grep -Fxq "supported.versions=$package_android" < <(unzip -p "$zip_file" anykernel.sh) || fail 'Android ZIP version gate'
  )
done
done

profiles=()
mapfile -t profiles < <(list_build_profiles)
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

echo "PASS: AnyKernel template, slot verification, clean staging, offline cache reuse, and provenance packaging"
