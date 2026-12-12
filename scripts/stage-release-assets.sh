#!/usr/bin/env bash
# Verify and stage every selected package.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_ROOT="${1:-${GITHUB_WORKSPACE:?}/release-packages}"
ASSET_DIR="${2:-${GITHUB_WORKSPACE:?}/release-assets}"
package_list="$(jq -er '.[] | [.variant, .name] | @tsv' <<< "${RELEASE_ARTIFACTS:?}")"

mkdir -p "$(dirname "$ASSET_DIR")"
staging_dir="$(mktemp -d "${ASSET_DIR}.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
: > "$staging_dir/release-notes.md"
shopt -s nullglob

while IFS=$'\t' read -r variant name; do
  package_dir="$PACKAGE_ROOT/$name"
  (
    if ! cd "$package_dir"; then
      echo "::error::Expected package was not downloaded for $variant."
      exit 1
    fi
    zips=(*.zip)
    images=(Image-*)
    if (( ${#zips[@]} != 1 || ${#images[@]} != 1 )); then
      echo "::error::$variant must contain exactly one ZIP and one Image."
      exit 1
    fi
    for file in "${zips[0]}" "${images[0]}" build-info.json release-notes.md SHA256SUMS; do
      test -s "$file" && test -f "$file" && test ! -L "$file" || {
        echo "::error::Missing or invalid $variant asset: $file"
        exit 1
      }
    done
    actual_sums="$(sha256sum -- "${zips[0]}" "${images[0]}" build-info.json)"
    if ! diff -q <(sort <<< "$actual_sums") <(sort SHA256SUMS) >/dev/null; then
      echo "::error::SHA-256 verification failed for $variant."
      exit 1
    fi
  )
  for file in "$package_dir"/*.zip "$package_dir"/Image-*; do
    destination="$staging_dir/${file##*/}"
    if [[ -e "$destination" ]]; then
      echo "::error::Release asset name collision: ${file##*/}"
      exit 1
    fi
    cp "$file" "$destination"
  done
  cp "$package_dir/build-info.json" "$staging_dir/build-info-${variant}.json"
  sed "s/  build-info.json$/  build-info-${variant}.json/" \
    "$package_dir/SHA256SUMS" > "$staging_dir/SHA256SUMS-${variant}"
  {
    echo "## ${variant}"
    echo
    tail -n +3 "$package_dir/release-notes.md"
    echo
  } >> "$staging_dir/release-notes.md"
done <<< "$package_list"
python3 "$SCRIPT_DIR/verify-release.py" "$PACKAGE_ROOT"
if [[ -e "$ASSET_DIR" || -L "$ASSET_DIR" ]]; then
  echo "::error::Release staging path already exists: $ASSET_DIR"
  exit 1
fi
mv "$staging_dir" "$ASSET_DIR"
