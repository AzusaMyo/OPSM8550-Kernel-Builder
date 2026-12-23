#!/usr/bin/env bash
set -euo pipefail
deps=(
  bc
  bison
  build-essential
  ccache
  curl
  dwarves
  flex
  git
  jq
  libdw-dev
  libelf-dev
  libssl-dev
  python3
  patch
  unzip
  rsync
)
if [[ "$BUILD_MODE" == 'Patch/config validation only' ]]; then
  deps+=(clang lld llvm)
else
  deps+=(cpio lz4 zip)
  if [[ "${ENABLE_KPM:-0}" == 1 && "${KPM_ABI_VERSION:-}" == 2 ]]; then
    deps+=(gcc-aarch64-linux-gnu)
  fi
fi
bash "$(dirname "$0")/install-dependencies.sh" "${deps[@]}"
