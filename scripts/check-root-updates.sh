#!/usr/bin/env bash
# Advisory only. Integration tests still exercise the checked-in revisions.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/finasu-release.sh
. "$SCRIPT_DIR/lib/finasu-release.sh"
# shellcheck source=lib/root-source.sh
. "$SCRIPT_DIR/lib/root-source.sh"

check_revision() {
  local type="$1" repo head comparison status ahead behind url
  root_source "$type"
  repo="${KSU_REPO#https://github.com/}"
  repo="${repo%.git}"
  if [[ "$KSU_REF" == v[0-9]* ]]; then
    head="$(timeout 20 gh api "repos/$repo/releases/latest" --jq .tag_name)" || return 1
    [[ "$head" =~ ^v[0-9]+(\.[0-9]+)+$ ]] || return 1
    if [[ "$head" == "$KSU_REF" ]]; then status=current; else status="review release"; fi
    echo "| $type | $KSU_REF | [$head](https://github.com/$repo/releases/tag/$head) | $status |"
    return
  fi
  head="$(timeout 20 gh api "repos/$repo/commits/$KSU_REF" --jq .sha)" || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  url="https://github.com/$repo/compare/$KSU_COMMIT...$head"
  status=current
  if [[ "$head" != "$KSU_COMMIT" ]]; then
    comparison="$(timeout 20 gh api "repos/$repo/compare/$KSU_COMMIT...$head?per_page=1" \
      --jq '[.status,.ahead_by,.behind_by] | @tsv')" || return 1
    read -r status ahead behind <<< "$comparison"
    [[ "$ahead" =~ ^[0-9]+$ && "$behind" =~ ^[0-9]+$ ]] || return 1
    case "$status" in
      ahead) status="update available (+$ahead)" ;;
      diverged|behind) status="$status (+$ahead / -$behind), review manually" ;;
      *) return 1 ;;
    esac
  fi
  echo "| $type | ${KSU_COMMIT:0:12} | [${head:0:12}]($url) | $status |"
}

echo '### Root dependency updates'
echo
echo '| Preset | Pinned | Upstream | Status |'
echo '| --- | --- | --- | --- |'
for type in FinaSU SukiSU-Ultra-with-KPM BakaSU-with-susfs KernelSU-Next-with-susfs SukiSU-Ultra-with-susfs-KPM; do
  check_revision "$type" || echo "| $type | $KSU_REF (${KSU_COMMIT:0:12}) | unavailable | lookup failed |"
done
