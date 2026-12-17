#!/usr/bin/env bash
#
# Download the AOSP Clang toolchain requested in $CLANG_VERSION into
# toolchains/${CLANG_VERSION}. Intended to be skipped when the cache hits.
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
  if curl --retry 2 --retry-delay 3 --retry-all-errors \
       --connect-timeout 30 --max-time 1800 -fL "$URL" -o "$TMP_TAR" &&
     tar -xzf "$TMP_TAR" -C "$STAGING_DIR/extracted" &&
     test -x "$STAGING_DIR/extracted/bin/clang" &&
     test -x "$STAGING_DIR/extracted/bin/llvm-nm" &&
     "$STAGING_DIR/extracted/bin/clang" --version > "$STAGING_DIR/version.txt"; then
    rm -rf "$TARGET_DIR"
    mv "$STAGING_DIR/extracted" "$TARGET_DIR"
    head -n 1 "$STAGING_DIR/version.txt"
    exit 0
  fi
  echo "::warning::AOSP Clang download or archive validation failed (attempt $attempt/5)."
  if [[ "$attempt" != 5 ]]; then
    sleep 3
  fi
done
echo "::error::Could not obtain a complete, usable AOSP Clang archive after 5 attempts."
exit 1
