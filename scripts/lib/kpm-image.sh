#!/usr/bin/env bash
# CONFIG_KPM supplies hook stubs; KernelPatch must populate the final Image.

_KPM_IMAGE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.sh
. "${_KPM_IMAGE_LIB_DIR}/pins.sh"
if ! declare -F git_checkout_pinned_commit >/dev/null 2>&1; then
  # shellcheck source=git-helpers.sh
  . "${_KPM_IMAGE_LIB_DIR}/git-helpers.sh"
fi
if ! declare -F parse_ksu_capabilities >/dev/null 2>&1; then
  # shellcheck source=profile-data.sh
  . "${_KPM_IMAGE_LIB_DIR}/profile-data.sh"
fi

parse_ksu_capabilities "${KSU_TYPE:-None}" 2>/dev/null || true

KPM_PATCH_VERSION="$KPM_LEGACY_PATCH_VERSION"
KPM_TOOLS_RELEASE="$KPM_LEGACY_TOOLS_RELEASE"
KPM_TOOLS_SHA256="$KPM_LEGACY_TOOLS_SHA256"
KPM_PAYLOAD_COMMIT="$KPM_LEGACY_PAYLOAD_COMMIT"
KPM_PAYLOAD_SHA256="$KPM_LEGACY_PAYLOAD_SHA256"
if [[ "${ENABLE_KPM:-0}" == 1 && "${ENABLE_ZEROMOUNT:-0}" != 1 ]]; then
  # Nova requires bridge ABI 2. The published 0.14.0 payload still uses ABI 1.
  KPM_PATCH_VERSION="$KPM_ABI2_PATCH_VERSION"
  KPM_TOOLS_RELEASE="$KPM_ABI2_TOOLS_RELEASE"
  KPM_TOOLS_SHA256="$KPM_ABI2_TOOLS_SHA256"
  KPM_PAYLOAD_COMMIT="$KPM_ABI2_PAYLOAD_COMMIT"
  KPM_PAYLOAD_SHA256="${BUILT_KPM_PAYLOAD_SHA256:-$KPM_ABI2_PAYLOAD_SHA256}"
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
  local repo="$KPM_PIN_REPO"
  local base="$repo/releases/download/$KPM_TOOLS_RELEASE"
  local cached_tools cached_kpimg cached_sha_file cached_sha
  image="$(realpath "$image")" || exit 1
  proof="$(realpath -m "$proof")" || exit 1
  stage="$(mktemp -d "$(dirname "$image")/.kpm-patch.XXXXXX")" || exit 1
  trap 'rm -rf "$stage"' EXIT

  cached_tools="${KPM_CACHE_DIR:-}/kptools-${KPM_TOOLS_SHA256}"
  if [[ -n "${KPM_CACHE_DIR:-}" && -f "$cached_tools" ]] &&
     printf '%s  %s\n' "$KPM_TOOLS_SHA256" "$cached_tools" | sha256sum --check --status; then
    cp "$cached_tools" "$stage/kptools-linux"
  else
    curl --retry 5 --retry-delay 3 --retry-all-errors -fLSs "$base/kptools-linux" -o "$stage/kptools-linux" || exit 1
    if ! printf '%s  %s\n' "$KPM_TOOLS_SHA256" "$stage/kptools-linux" | sha256sum --check --status; then
      echo "::error::KPM kptools-linux checksum mismatch."
      exit 1
    fi
    if [[ -n "${KPM_CACHE_DIR:-}" ]]; then
      mkdir -p "$KPM_CACHE_DIR"
      cp "$stage/kptools-linux" "$cached_tools"
    fi
  fi

  if [[ -n "$KPM_PAYLOAD_COMMIT" ]]; then
    cached_kpimg="${KPM_CACHE_DIR:-}/kpimg-src-${KPM_PAYLOAD_COMMIT}"
    cached_sha_file="${cached_kpimg}.sha256"
    cached_sha=""
    if [[ -n "${KPM_CACHE_DIR:-}" && -s "$cached_kpimg" && -s "$cached_sha_file" ]]; then
      cached_sha="$(tr -d '[:space:]' < "$cached_sha_file")"
      if [[ "$cached_sha" =~ ^[0-9a-f]{64}$ ]] &&
         printf '%s  %s\n' "$cached_sha" "$cached_kpimg" | sha256sum --check --status; then
        cp "$cached_kpimg" "$stage/kpimg"
        KPM_PAYLOAD_SHA256="$cached_sha"
      else
        cached_sha=""
      fi
    fi
    if [[ -z "$cached_sha" ]]; then
      git_checkout_pinned_commit "$repo.git" "$KPM_PAYLOAD_COMMIT" "$stage/kernelpatch" "KernelPatch" || exit 1
      grep -Fxq '#define SUKISU_KPM_ABI_VERSION 2' "$stage/kernelpatch/kernel/patch/sukisu/supercall.h"
      # The upstream payload is freestanding. Ubuntu GCC enables PIE and stack
      # protector by default, which introduce dependencies the payload cannot use.
      TZ=UTC SOURCE_DATE_EPOCH="$(git -C "$stage/kernelpatch" show -s --format=%ct HEAD)" \
        make -j"$(nproc)" -C "$stage/kernelpatch/kernel" TARGET_COMPILE=aarch64-linux-gnu- \
        'CC=aarch64-linux-gnu-gcc -fno-stack-protector -fno-pic -fno-pie' kpimg
      cp "$stage/kernelpatch/kernel/kpimg" "$stage/kpimg"
      KPM_PAYLOAD_SHA256="$(sha256sum "$stage/kpimg" | awk '{print $1}')"
      if [[ -n "${KPM_CACHE_DIR:-}" ]]; then
        mkdir -p "$KPM_CACHE_DIR"
        cp "$stage/kpimg" "$cached_kpimg"
        printf '%s\n' "$KPM_PAYLOAD_SHA256" > "$cached_sha_file"
      fi
    fi
  else
    cached_kpimg="${KPM_CACHE_DIR:-}/kpimg-${KPM_PAYLOAD_SHA256}"
    if [[ -n "${KPM_CACHE_DIR:-}" && -f "$cached_kpimg" ]] &&
       printf '%s  %s\n' "$KPM_PAYLOAD_SHA256" "$cached_kpimg" | sha256sum --check --status; then
      cp "$cached_kpimg" "$stage/kpimg"
    else
      curl --retry 5 --retry-delay 3 --retry-all-errors -fLSs "$base/kpimg" -o "$stage/kpimg" || exit 1
      if ! printf '%s  %s\n' "$KPM_PAYLOAD_SHA256" "$stage/kpimg" | sha256sum --check --status; then
        echo "::error::KPM kpimg checksum mismatch."
        exit 1
      fi
      if [[ -n "${KPM_CACHE_DIR:-}" ]]; then
        mkdir -p "$KPM_CACHE_DIR"
        cp "$stage/kpimg" "$cached_kpimg"
      fi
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
