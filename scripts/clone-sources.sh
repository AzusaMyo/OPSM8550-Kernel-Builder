#!/usr/bin/env bash
#
# Clone the kernel and matching -modules repositories for the resolved profile.
# Both clones run in parallel to cut latency.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/git-helpers.sh
. "${SCRIPT_DIR}/lib/git-helpers.sh"

: "${KERNEL_REPO:?}"
: "${MODULES_REPO:?}"
: "${KERNEL_BRANCH:?}"
: "${MODULES_BRANCH:?}"
: "${KERNEL_COMMIT:?}"
: "${MODULES_COMMIT:?}"
: "${KERNEL_CLONE_DIR:?}"
: "${MODULES_CLONE_DIR:?}"
: "${SOURCE_LAYOUT:?}"
: "${SOC:?}"
: "${GITHUB_WORKSPACE:?}"

clone_repo() {
  local repo="$1"
  local branch="$2"
  local commit="$3"
  local dest="$4"
  local label="$5"
  local local_source="$6"
  local source_git_dir

  echo "[clone] $label -> $repo ($branch at $commit) into $dest"
  mkdir -p "$(dirname "$dest")"
  if [[ -e "$dest" ]]; then
    echo "::error::Refusing to clone $label into existing path: $dest"
    exit 1
  fi

  git init -q "$dest"
  git -C "$dest" remote add origin "$repo"
  if [[ -n "$local_source" ]]; then
    test "$(git -C "$local_source" rev-parse HEAD)" = "$commit" \
      || { echo "::error::Shared $label checkout does not match '$commit'."; exit 1; }
    source_git_dir="$(git -C "$local_source" rev-parse --absolute-git-dir)"
    # Git clone --shared falls back to copying objects from a shallow source.
    # Set up the local alternate explicitly and preserve its history boundary.
    printf '%s\n' "$source_git_dir/objects" > "$dest/.git/objects/info/alternates"
    if [[ -f "$source_git_dir/shallow" ]]; then
      cp "$source_git_dir/shallow" "$dest/.git/shallow"
    fi
  elif [[ -n "${SOURCE_PACK_DIR:-}" && -s "$SOURCE_PACK_DIR/$commit.pack" ]] &&
       git -C "$dest" index-pack --stdin < "$SOURCE_PACK_DIR/$commit.pack" &&
       git -C "$dest" cat-file -e "$commit^{commit}"; then
    # Snapshot packs only include the selected tree and commit.
    printf '%s\n' "$commit" > "$dest/.git/shallow"
    echo "[clone] Reused shared $label pack."
  else
    git_fetch_retry "$dest" --depth=1 --no-tags origin "$commit" \
      || { echo "::error::Failed to fetch $label commit '$commit' for branch '$branch': $repo"; exit 1; }
  fi
  if [[ "${FETCH_SOURCE_OBJECTS_ONLY:-0}" == 1 ]]; then
    git -C "$dest" update-ref --no-deref HEAD "$commit"
  else
    git -C "$dest" checkout -q --detach "$commit"
  fi
  test "$(git -C "$dest" rev-parse HEAD)" = "$commit" \
    || { echo "::error::$label checkout did not match resolved commit '$commit'."; exit 1; }
}

# Kick off modules clone in background; kernel clone in foreground.
clone_repo "$MODULES_REPO" "$MODULES_BRANCH" "$MODULES_COMMIT" "$MODULES_CLONE_DIR" "modules repo" \
  "${LOCAL_SOURCE_ROOT:+$LOCAL_SOURCE_ROOT/$MODULES_CLONE_DIR}" &
MODULES_PID=$!

clone_repo "$KERNEL_REPO" "$KERNEL_BRANCH" "$KERNEL_COMMIT" "$KERNEL_CLONE_DIR" "kernel repo" \
  "${LOCAL_SOURCE_ROOT:+$LOCAL_SOURCE_ROOT/$SOC}"

if ! wait "$MODULES_PID"; then
  echo "::error::Background modules repo clone failed."
  exit 1
fi

if [[ "$SOURCE_LAYOUT" == "oneplus-official" ]]; then
  OFFICIAL_KERNEL_DIR="${MODULES_CLONE_DIR}/kernel_platform/msm-kernel"
  mkdir -p "$(dirname "$OFFICIAL_KERNEL_DIR")"
  rm -rf "$OFFICIAL_KERNEL_DIR"
  mv "$KERNEL_CLONE_DIR" "$OFFICIAL_KERNEL_DIR"
  rm -rf "${SOC}"
  ln -sfn "${GITHUB_WORKSPACE}/${OFFICIAL_KERNEL_DIR}" "${SOC}"
fi
