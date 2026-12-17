#!/usr/bin/env bash
# A version label is required even when two Android branches share one commit.
android_build_variant() {
  case "$1" in
    0) ;;
    1)
      case "$2" in
        16|17) printf 'A%s\n' "$2" ;;
        *) echo '::error::Android batch builds require Android version 16 or 17.' >&2; return 1 ;;
      esac
      ;;
    *) echo "::error::Invalid Android batch flag: $1" >&2; return 1 ;;
  esac
}

# ccache --print-stats reports machine-readable counters across ccache 4.x.
summarize_ccache() {
  awk '
    $1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" { hits += $2 }
    $1 == "cache_miss" { misses = $2 }
    $1 == "cache_size_kibibyte" { size = $2; have_size = 1 }
    END {
      total = hits + misses
      if (total) printf "- ccache hit rate: %.1f%% (%d/%d cacheable calls)\n", 100*hits/total, hits, total
      if (have_size) printf "- ccache size: %.1f MiB\n", size/1024
    }'
}
