#!/usr/bin/env bash
# Keep one weekly baseline, but let a poor fallback warm the next build.
set -euo pipefail

if [[ "${RESTORED_KEY##*-sources-}" == "${CCACHE_KEY##*-sources-}" ]]; then
  echo "Reusing the existing snapshot for unchanged inputs."
  exit 0
fi

if [[ "$RESTORED_KEY" == "$CCACHE_WEEK"* ]]; then
  threshold="${REFRESH_BELOW:-60}"
  if [[ ! "$threshold" =~ ^([0-9]|[1-9][0-9]|100)$ ]]; then
    echo "::warning::Invalid KERNEL_CCACHE_REFRESH_BELOW. Using 60."
    threshold=60
  fi
  if ! ccache --print-stats | awk -v cutoff="$threshold" '
    $1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" { hits += $2 }
    $1 == "cache_miss" { misses = $2 }
    END { total = hits + misses; exit !(total >= 100 && 100 * hits < cutoff * total) }'; then
    exit 0
  fi
  echo "- Refreshing this week's ccache after a hit rate below $threshold%." >> "$GITHUB_STEP_SUMMARY"
fi
if [[ -d .ccache && -n "$(find .ccache -type f -name '*R' -print -quit)" ]]; then
  echo "ready=true" >> "$GITHUB_OUTPUT"
fi
