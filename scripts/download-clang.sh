#!/usr/bin/env bash
#
# Validate restored tools before reuse. Only replace a cache after a complete download.
#
set -euo pipefail

: "${CLANG_VERSION:?CLANG_VERSION must be set}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/pins.sh
. "${SCRIPT_DIR}/lib/pins.sh"

URL="${CLANG_PIN_URLS[$CLANG_VERSION]:-}"
if [[ -z "$URL" ]]; then
  echo "::error::Unsupported clang version: $CLANG_VERSION"
  exit 1
fi

TARGET_DIR="toolchains/${CLANG_VERSION}"
mkdir -p toolchains

validate_clang() {
  local root="$1" tool banner revision
  for tool in clang clang++ llvm-nm ld.lld llvm-ar llvm-objcopy llvm-objdump llvm-readelf llvm-strip; do
    test -x "$root/bin/$tool" || return 1
  done
  banner="$("$root/bin/clang" --version)" || return 1
  "$root/bin/llvm-nm" --version >/dev/null || return 1
  "$root/bin/ld.lld" --version >/dev/null || return 1
  revision="${CLANG_VERSION#clang-}"
  if ! grep -Fxq "based on $revision" "$root/AndroidVersion.txt" ||
     [[ "$banner" != *"clang version "* ]] ||
     [[ "$banner" =~ based[[:space:]]on[[:space:]](r[0-9]+[a-z0-9]*) && "${BASH_REMATCH[1]}" != "$revision" ]]; then
    echo "::warning::Clang metadata or executable does not match $CLANG_VERSION."
    return 1
  fi
  head -n 1 <<< "$banner"
}

if [[ -d "$TARGET_DIR" ]]; then
  if validate_clang "$TARGET_DIR"; then
    echo "[clang] Reusing validated $CLANG_VERSION."
    exit 0
  fi
  echo "::warning::Invalid cached $CLANG_VERSION, downloading a replacement."
fi

STAGING_DIR="$(mktemp -d "toolchains/.${CLANG_VERSION}.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
TMP_TAR="$STAGING_DIR/clang.tar.gz"

# Gitiles can return HTTP 200 with a truncated archive. Curl's transport
# retries cannot detect that, so retry the complete download/validation cycle.
for attempt in 1 2 3 4 5; do
  rm -f "$TMP_TAR"
  rm -rf "$STAGING_DIR/extracted"
  mkdir "$STAGING_DIR/extracted"
  echo "[clang] Download attempt $attempt/5: $CLANG_VERSION"
  if curl --connect-timeout 30 --max-time 600 -fL "$URL" -o "$TMP_TAR" &&
     tar -xzf "$TMP_TAR" -C "$STAGING_DIR/extracted" &&
     validate_clang "$STAGING_DIR/extracted"; then
    rm -rf "$TARGET_DIR"
    mv "$STAGING_DIR/extracted" "$TARGET_DIR"
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
      echo "clang_downloaded=true" >> "$GITHUB_OUTPUT"
    fi
    exit 0
  fi
  echo "::warning::AOSP Clang download or archive validation failed (attempt $attempt/5)."
  if [[ "$attempt" != 5 ]]; then
    sleep 3
  fi
done
echo "::error::Could not obtain a complete, usable AOSP Clang archive after 5 attempts."
exit 1
