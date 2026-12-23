#!/usr/bin/env bash
# Advisory only. Integration tests still exercise the checked-in revisions.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/pins.sh
. "$SCRIPT_DIR/lib/pins.sh"
# shellcheck source=lib/finasu-release.sh
. "$SCRIPT_DIR/lib/finasu-release.sh"
# shellcheck source=lib/root-source.sh
. "$SCRIPT_DIR/lib/root-source.sh"

check_github_release() {
  local label="$1" repo="$2" pinned="$3" head status
  head="$(timeout 20 gh api "repos/$repo/releases/latest" --jq .tag_name)" || return 1
  [[ "$head" =~ ^v?[0-9]+(\.[0-9]+)+$ ]] || return 1
  if [[ "${head#v}" == "${pinned#v}" ]]; then status=current; else status="review release"; fi
  echo "| $label | $pinned | [$head](https://github.com/$repo/releases/tag/$head) | $status |"
}

check_github_commit() {
  local label="$1" repo="$2" ref="$3" pinned="$4" head comparison status ahead behind url uapi
  head="$(timeout 20 gh api "repos/$repo/commits/$ref" --jq .sha)" || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  url="https://github.com/$repo/compare/$pinned...$head"
  status=current
  if [[ "$head" != "$pinned" ]]; then
    comparison="$(timeout 20 gh api "repos/$repo/compare/$pinned...$head?per_page=1" \
      --jq '[.status,.ahead_by,.behind_by] | @tsv')" || return 1
    read -r status ahead behind <<< "$comparison"
    [[ "$ahead" =~ ^[0-9]+$ && "$behind" =~ ^[0-9]+$ ]] || return 1
    case "$status" in
      ahead) status="update available (+$ahead)" ;;
      diverged|behind) status="$status (+$ahead / -$behind), review manually" ;;
      *) return 1 ;;
    esac
    if [[ "$label" == BakaSU-with-susfs || "$label" == KernelSU-Next-with-susfs ]]; then
      uapi="$(timeout 20 gh api "repos/$repo/contents/uapi/supercall.h?ref=$head" \
        -H 'Accept: application/vnd.github.raw+json' 2>/dev/null |
        sed -nE 's/^.*KERNEL_SU_UAPI_VERSION( =)? ([0-9]+);?$/\2/p')" || uapi=""
      if [[ "$uapi" =~ ^[0-9]+$ && "$uapi" != 6 ]]; then
        status+=", UAPI $uapi (expected 6)"
      elif [[ "$uapi" != 6 ]]; then
        status+=", UAPI unverified"
      fi
    fi
  fi
  echo "| $label | ${pinned:0:12} | [${head:0:12}]($url) | $status |"
}

check_revision() {
  local type="$1" repo
  root_source "$type"
  repo="${KSU_REPO#https://github.com/}"
  repo="${repo%.git}"
  if [[ "$KSU_REF" == v[0-9]* ]]; then
    check_github_release "$type" "$repo" "$KSU_REF"
    return
  fi
  check_github_commit "$type" "$repo" "$KSU_REF" "$KSU_COMMIT"
}

echo '### Root dependency updates'
echo
echo '| Preset | Pinned | Upstream | Status |'
echo '| --- | --- | --- | --- |'
for type in FinaSU SukiSU-Ultra-with-KPM BakaSU-with-susfs KernelSU-Next-with-susfs SukiSU-Ultra-with-susfs-KPM; do
  check_revision "$type" || echo "| $type | $KSU_REF (${KSU_COMMIT:0:12}) | unavailable | lookup failed |"
done

echo
echo '### Shared tooling and patch updates'
echo
echo '| Dependency | Pinned | Upstream | Status |'
echo '| --- | --- | --- | --- |'
kpm_repo="${KPM_PIN_REPO#https://github.com/}"
kpm_repo="${kpm_repo%.git}"
anykernel_repo="${ANYKERNEL_PIN_REPO#https://github.com/}"
anykernel_repo="${anykernel_repo%.git}"
zeromount_repo="${ZEROMOUNT_PIN_REPO#https://github.com/}"
zeromount_repo="${zeromount_repo%.git}"

check_github_release "Magisk" "topjohnwu/Magisk" "v${MAGISK_PIN_VERSION}" \
  || echo "| Magisk | v${MAGISK_PIN_VERSION} | unavailable | lookup failed |"
check_github_release "KernelPatch" "$kpm_repo" "${KPM_ABI2_TOOLS_RELEASE}" \
  || echo "| KernelPatch | ${KPM_ABI2_TOOLS_RELEASE} | unavailable | lookup failed |"

validate_workflow="${SCRIPT_DIR}/../.github/workflows/validate.yml"
if [[ -f "$validate_workflow" ]]; then
  actionlint_version="$(sed -nE 's/^[[:space:]]*ACTIONLINT_VERSION:[[:space:]]*"([^"]+)"[[:space:]]*$/\1/p' "$validate_workflow" | head -n 1)"
  if [[ -n "$actionlint_version" ]]; then
    check_github_release "actionlint" "rhysd/actionlint" "v${actionlint_version}" \
      || echo "| actionlint | v${actionlint_version} | unavailable | lookup failed |"
  fi
fi

check_github_commit "KernelPatch (ABI 2)" "$kpm_repo" "main" "$KPM_ABI2_PAYLOAD_COMMIT" \
  || echo "| KernelPatch (ABI 2) | ${KPM_ABI2_PAYLOAD_COMMIT:0:12} | unavailable | lookup failed |"
check_github_commit "AnyKernel3" "$anykernel_repo" "master" "$ANYKERNEL_PIN_COMMIT" \
  || echo "| AnyKernel3 | ${ANYKERNEL_PIN_COMMIT:0:12} | unavailable | lookup failed |"
check_github_commit "ZeroMount" "$zeromount_repo" "main" "$ZEROMOUNT_PIN_COMMIT" \
  || echo "| ZeroMount | ${ZEROMOUNT_PIN_COMMIT:0:12} | unavailable | lookup failed |"

susfs_heads="$(GIT_TERMINAL_PROMPT=0 timeout 20 git ls-remote --heads "$SUSFS_PIN_REPO" 2>/dev/null)" || susfs_heads=""
while IFS= read -r susfs_ref; do
  pinned="${SUSFS_V24_COMMITS[$susfs_ref]}"
  head="$(awk -v ref="refs/heads/${susfs_ref}" '$2 == ref {print $1; exit}' <<< "$susfs_heads")"
  if [[ "$head" =~ ^[0-9a-f]{40}$ ]]; then
    if [[ "$head" == "$pinned" ]]; then status=current; else status="update available (review manually)"; fi
    echo "| SUSFS ($susfs_ref) | \`${pinned:0:12}\` | \`${head:0:12}\` | $status |"
  else
    echo "| SUSFS ($susfs_ref) | ${pinned:0:12} | unavailable | lookup failed |"
  fi
done < <(printf '%s\n' "${!SUSFS_V24_COMMITS[@]}" | sort)
