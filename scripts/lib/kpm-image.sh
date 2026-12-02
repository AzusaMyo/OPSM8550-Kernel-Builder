#!/usr/bin/env bash
# CONFIG_KPM supplies hook stubs; KernelPatch must populate the final Image.

KPM_PATCH_VERSION=0.13.9
KPM_TOOLS_SHA256=6b5122046848865b1f68c04a45e34bbed81c9b535a42646a3ea423ce38a93aeb
KPM_PAYLOAD_SHA256=396a20777668e85d674a23dd3945815f285332b5358be0bfc97297935e2d130b
KPM_PAYLOAD_COMMIT=""
KPM_TOOLS_RELEASE="$KPM_PATCH_VERSION"
if [[ "${KSU_TYPE:-}" == *KPM && "$KSU_TYPE" != *zeromount* ]]; then
  # Nova requires bridge ABI 2. The published 0.14.0 payload still uses ABI 1.
  KPM_PATCH_VERSION=0.14.0-abi2
  KPM_TOOLS_RELEASE=0.14.0
  KPM_TOOLS_SHA256=a6b912ca964d35427d7fbcd87273abac604970e9746fa0613362be971f07259d
  KPM_PAYLOAD_COMMIT=1c5b608916357ac86a94cc736e235db1fac4a29d
  KPM_PAYLOAD_SHA256="${BUILT_KPM_PAYLOAD_SHA256:-}"
fi

verify_kpm_image_patch() {
  local image="$1" proof="$2" image_sha
  image_sha="$(sha256sum "$image" | awk '{print $1}')" || return 1
  if [[ ! "$KPM_PAYLOAD_SHA256" =~ ^[0-9a-f]{64}$ || ! -s "$proof" ]] ||
     ! grep -Fxq 'patched=true' "$proof" ||
     ! grep -Fxq "patch_version=$KPM_PATCH_VERSION" "$proof" ||
     ! grep -Fxq "tools_sha256=$KPM_TOOLS_SHA256" "$proof" ||
     ! grep -Fxq "payload_sha256=$KPM_PAYLOAD_SHA256" "$proof" ||
     ! grep -Fxq "image_sha256=$image_sha" "$proof"; then
    echo '::error::KPM Image patch proof is missing or does not match the packaged Image.'
    return 1
  fi
  if [[ -n "$KPM_PAYLOAD_COMMIT" ]]; then
    grep -Fxq "payload_commit=$KPM_PAYLOAD_COMMIT" "$proof"
  fi
}

patch_kpm_image() (
  set -euo pipefail
  local image="$1" proof="$2" stage
  local repo="https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch"
  local base="$repo/releases/download/$KPM_TOOLS_RELEASE"
  image="$(realpath "$image")" || exit 1
  proof="$(realpath -m "$proof")" || exit 1
  stage="$(mktemp -d "$(dirname "$image")/.kpm-patch.XXXXXX")" || exit 1
  trap 'rm -rf "$stage"' EXIT
  curl --retry 5 --retry-delay 3 --retry-all-errors -fLSs "$base/kptools-linux" -o "$stage/kptools-linux" || exit 1
  if ! printf '%s  %s\n' "$KPM_TOOLS_SHA256" "$stage/kptools-linux" | sha256sum --check --status; then
    echo "::error::KPM kptools-linux checksum mismatch."
    exit 1
  fi
  if [[ -n "$KPM_PAYLOAD_COMMIT" ]]; then
    git init -q "$stage/kernelpatch"
    git_fetch_retry "$stage/kernelpatch" --depth=1 --no-tags "$repo.git" "$KPM_PAYLOAD_COMMIT"
    git -C "$stage/kernelpatch" checkout -q --detach FETCH_HEAD
    test "$(git -C "$stage/kernelpatch" rev-parse HEAD)" = "$KPM_PAYLOAD_COMMIT"
    grep -Fxq '#define SUKISU_KPM_ABI_VERSION 2' "$stage/kernelpatch/kernel/patch/sukisu/supercall.h"
    # The upstream payload is freestanding. Ubuntu GCC enables PIE and stack
    # protector by default, which introduce dependencies the payload cannot use.
    TZ=UTC SOURCE_DATE_EPOCH="$(git -C "$stage/kernelpatch" show -s --format=%ct HEAD)" \
      make -j"$(nproc)" -C "$stage/kernelpatch/kernel" TARGET_COMPILE=aarch64-linux-gnu- \
      'CC=aarch64-linux-gnu-gcc -fno-stack-protector -fno-pic -fno-pie' kpimg
    cp "$stage/kernelpatch/kernel/kpimg" "$stage/kpimg"
    KPM_PAYLOAD_SHA256="$(sha256sum "$stage/kpimg" | awk '{print $1}')"
  else
    curl --retry 5 --retry-delay 3 --retry-all-errors -fLSs "$base/kpimg" -o "$stage/kpimg" || exit 1
    if ! printf '%s  %s\n' "$KPM_PAYLOAD_SHA256" "$stage/kpimg" | sha256sum --check --status; then
      echo "::error::KPM kpimg checksum mismatch."
      exit 1
    fi
  fi
  chmod 755 "$stage/kptools-linux"
  # Same invocation as upstream patch_linux, with explicit files and status.
  "$stage/kptools-linux" -p -s 123 -i "$image" -k "$stage/kpimg" -o "$stage/Image" > "$stage/patch.log" 2>&1 || {
    cat "$stage/patch.log"
    exit 1
  }
  test -s "$stage/Image" || { echo '::error::KPM patcher did not produce Image.'; exit 1; }
  if cmp -s "$image" "$stage/Image"; then
    echo '::error::KPM patcher did not change Image.'
    exit 1
  fi
  "$stage/kptools-linux" -l -i "$stage/Image" > "$stage/inspect.txt" || exit 1
  if ! grep -Fxq 'patched=true' "$stage/inspect.txt"; then
    echo '::error::KPM patcher output is not a patched kernel Image.'
    exit 1
  fi
  {
    echo "patch_version=$KPM_PATCH_VERSION"
    echo "tools_sha256=$KPM_TOOLS_SHA256"
    echo "payload_sha256=$KPM_PAYLOAD_SHA256"
    [[ -z "$KPM_PAYLOAD_COMMIT" ]] || echo "payload_commit=$KPM_PAYLOAD_COMMIT"
    echo "input_sha256=$(sha256sum "$image" | awk '{print $1}')"
    echo "image_sha256=$(sha256sum "$stage/Image" | awk '{print $1}')"
    cat "$stage/inspect.txt"
  } > "$stage/proof.txt"
  mv "$stage/Image" "$image" || exit 1
  mv "$stage/proof.txt" "$proof" || exit 1
  verify_kpm_image_patch "$image" "$proof" || exit 1
  if [[ -n "$KPM_PAYLOAD_COMMIT" && -n "${GITHUB_ENV:-}" ]]; then
    echo "BUILT_KPM_PAYLOAD_SHA256=$KPM_PAYLOAD_SHA256" >> "$GITHUB_ENV"
  fi
  echo "[+] KPM $KPM_PATCH_VERSION injected and verified in final Image."
)
