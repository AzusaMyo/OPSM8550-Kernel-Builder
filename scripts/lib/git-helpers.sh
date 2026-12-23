#!/usr/bin/env bash
#
# Retried network helpers for transient upstream failures.
#

git_ls_remote_retry() {
  local attempt
  local output
  local status
  local max_attempts=5

  for ((attempt = 1; attempt <= max_attempts; attempt++)); do
    if output="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$@" 2>&1)"; then
      printf '%s\n' "$output"
      return 0
    else
      status=$?
    fi

    # --exit-code returns 2 when the remote is reachable but no ref matches.
    # Retrying cannot make an invalid manual branch selection succeed.
    [[ "$status" -ne 2 ]] || return 2
    echo "[!] git ls-remote attempt ${attempt}/${max_attempts} failed: $output" >&2
    [[ "$attempt" -eq "$max_attempts" ]] || sleep $((attempt * 2))
  done

  return 1
}

git_resolve_branch_commit() {
  local repo="$1" branch="$2" output status commit
  if output="$(git_ls_remote_retry --exit-code --heads "$repo" "refs/heads/$branch")"; then
    commit="$(awk 'NR == 1 {print $1}' <<< "$output")"
    if [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
      printf '%s\n' "$commit"
      return 0
    fi
    echo "::error::Invalid commit returned for branch '$branch' in $repo" >&2
  else
    status=$?
    if [[ "$status" -eq 2 ]]; then
      echo "::error::Branch '$branch' was not found in $repo" >&2
      echo "::error::Select 'Auto (recommended)', or choose a branch that exists in the selected source. LineageOS uses lineage-* branch names; the shared branch menu also contains branches for other sources." >&2
    else
      echo "::error::Could not query branch '$branch' in $repo; check the upstream connection and repository access." >&2
    fi
  fi
  return 1
}

git_fetch_retry() {
  local repo_dir="$1"
  shift
  local attempt
  local max_attempts=5

  for ((attempt = 1; attempt <= max_attempts; attempt++)); do
    if GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" fetch "$@"; then
      return 0
    fi

    echo "[!] git fetch attempt ${attempt}/${max_attempts} failed in ${repo_dir}." >&2
    [[ "$attempt" -eq "$max_attempts" ]] || sleep $((attempt * 2))
  done

  return 1
}

git_checkout_pinned_commit() {
  local repo="$1"
  local commit="$2"
  local dest="$3"
  local label="${4:-repository}"

  if [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]]; then
    echo "::error::Invalid pinned commit for ${label}: ${commit}" >&2
    return 1
  fi

  rm -rf "$dest"
  mkdir -p "$(dirname "$dest")"
  git init -q "$dest"
  git -C "$dest" remote add origin "$repo"
  git_fetch_retry "$dest" --depth=1 --no-tags origin "$commit" || {
    echo "::error::Failed to fetch ${label} commit '${commit}': ${repo}" >&2
    return 1
  }
  git -C "$dest" checkout -q --detach FETCH_HEAD
  if [[ "$(git -C "$dest" rev-parse HEAD)" != "$commit" ]]; then
    echo "::error::${label} checkout does not match resolved commit '${commit}'." >&2
    return 1
  fi
}

# A valid object in a shared repository can belong to a different phone or ROM.
verify_branch_commit() {
  local repo="$1" branch="$2" commit="$3" head slug
  head="$(git_resolve_branch_commit "$repo" "$branch")" || return 1
  [[ "$commit" != "$head" ]] || return 0
  slug="${repo#https://github.com/}"
  slug="${slug%.git}"
  if [[ "$repo" != https://github.com/* || ! "$slug" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] ||
     ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 \
       "https://api.github.com/repos/$slug/compare/$commit...$head?per_page=1" |
       jq -e --arg commit "$commit" '.status == "ahead" and .merge_base_commit.sha == $commit' >/dev/null; then
    echo "::error::Cannot verify $commit on $repo ($branch). Check the source pair and branch."
    return 1
  fi
}
