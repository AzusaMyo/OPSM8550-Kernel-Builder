#!/usr/bin/env bash
# Publish only after every asset has been staged and uploaded to a draft.
set -euo pipefail

: "${GH_REPO:?}"
: "${GITHUB_RUN_ID:?}"
: "${GITHUB_SHA:?}"
: "${RELEASE_NAME:?}"

asset_dir="${1:-${GITHUB_WORKSPACE:?}/release-assets}"
notes_file="$asset_dir/release-notes.md"
release_tag="kernel-build-${GITHUB_RUN_ID}"
tag_ref="refs/tags/$release_tag"

retry() {
  local attempt
  for attempt in 1 2 3; do
    "$@" && return 0
    if (( attempt < 3 )); then
      sleep $((attempt * 5))
    fi
  done
  return 1
}

find_tag_commit() {
  timeout 45 gh api "repos/${GH_REPO}/git/matching-refs/tags/${release_tag}" \
    --jq ".[] | select(.ref == \"$tag_ref\") | .object.sha"
}

tag_commit="$(retry find_tag_commit)"
if [[ -z "$tag_commit" ]]; then
  timeout 45 gh api "repos/${GH_REPO}/git/refs" \
    --method POST -f "ref=$tag_ref" -f "sha=$GITHUB_SHA" >/dev/null || true
  tag_commit="$(retry find_tag_commit)"
fi
if [[ "$tag_commit" != "$GITHUB_SHA" ]]; then
  echo "::error::Release tag $release_tag points to '${tag_commit}', expected $GITHUB_SHA."
  exit 1
fi

ensure_draft() {
  if timeout 45 gh release view "$release_tag" --json isDraft,assets; then
    return 0
  fi
  timeout 90 gh release create "$release_tag" --verify-tag --draft \
    --title "$RELEASE_NAME" --notes-file "$notes_file" >&2 || return
  timeout 45 gh release view "$release_tag" --json isDraft,assets
}

release="$(retry ensure_draft)"
if [[ "$(jq -r '.isDraft' <<< "$release")" == false ]]; then
  echo "[release] $release_tag is already published."
  exit 0
fi

declare -A staged_assets=()
assets=("$asset_dir"/*.zip "$asset_dir"/Image-* "$asset_dir"/build-info-*.json "$asset_dir"/SHA256SUMS-*)
for asset in "${assets[@]}"; do
  test -s "$asset"
  staged_assets["${asset##*/}"]=1
  retry timeout 240 gh release upload "$release_tag" "$asset" --clobber
done

while IFS= read -r previous_asset; do
  if [[ -n "$previous_asset" && -z "${staged_assets[$previous_asset]:-}" ]]; then
    retry timeout 45 gh release delete-asset "$release_tag" "$previous_asset" --yes
  fi
done < <(jq -r '.assets[].name' <<< "$release")

retry timeout 90 gh release edit "$release_tag" --verify-tag --draft=false \
  --title "$RELEASE_NAME" --notes-file "$notes_file"
