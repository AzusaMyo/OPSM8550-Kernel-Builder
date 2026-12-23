#!/usr/bin/env bash
# Resource samples for full builds and an EXIT summary for every build mode.
# Full LTO can spend minutes on vmlinux.o before the first LD line.
measure_kernel_link() {
  awk -v stamp="$1" '
    !seen && /^[[:space:]]*(LTO|LD)[[:space:]]+([^[:space:]]*\/)?vmlinux([.]o)?[[:space:]]*$/ {
      print systime() > stamp
      close(stamp)
      seen=1
    }
    { print; fflush() }
  '
}

start_resource_monitor() {
  (
    sleep_pid=""
    trap '[[ -z "${sleep_pid:-}" ]] || kill "$sleep_pid" 2>/dev/null || true; exit 0' TERM INT
    while true; do
      {
        echo "==== BUILD RESOURCES $(date -u +'%Y-%m-%d %H:%M:%S UTC') ===="
        LC_ALL=C free -m | awk -v disk="$(df -BM --output=avail . | awk 'NR==2 {print $1+0}')" \
          '/^Mem:/ {ram=$3} /^Swap:/ {print "sample",ram,$3,disk}'
        free -h
        df -h .
        ps -C ld.lld -o pid,rss,vsz,pcpu,etime,comm || true
      } >> build-resources.log
      sleep 30 &
      sleep_pid=$!
      wait "$sleep_pid" || break
      sleep_pid=""
    done
  ) &
  BUILD_RESOURCE_MONITOR_PID=$!
}

stop_resource_monitor() {
  if [[ -n "${BUILD_RESOURCE_MONITOR_PID:-}" ]]; then
    kill "$BUILD_RESOURCE_MONITOR_PID" 2>/dev/null || true
    wait "$BUILD_RESOURCE_MONITOR_PID" 2>/dev/null || true
    BUILD_RESOURCE_MONITOR_PID=""
  fi
}

publish_performance_summary() {
  local status="$?"
  local finished_at
  local elapsed

  trap - EXIT
  stop_resource_monitor
  finished_at="$(date +%s)"
  elapsed=$((finished_at - BUILD_STARTED_AT))

  {
    echo "### Build performance"
    echo "- Result: $([[ "$status" -eq 0 ]] && echo success || echo failure)"
    echo "- Last phase: $BUILD_PHASE"
    echo "- Config/patch time: ${CONFIG_SECONDS}s"
    echo "- Compile time: ${COMPILE_SECONDS}s"
    echo "- Script total: ${elapsed}s"
    if [[ -s build-resources.log ]]; then
      awk '/^sample / {
        if ($2 > ram) ram=$2
        if ($3 > swap) swap=$3
        if (!n++ || $4 < disk) disk=$4
      } END {if(n) printf "- Sampled peak RAM %.1f GiB, peak swap %.1f GiB, minimum free disk %.1f GiB\n",ram/1024,swap/1024,disk/1024}' build-resources.log
    fi
    if command -v ccache >/dev/null 2>&1; then
      if [[ -n "${CACHE_RESTORE_KIND:-}" && "$BUILD_MODE" != 'Patch/config validation only' ]]; then
        echo "- ccache restore: $CACHE_RESTORE_KIND"
        echo "- ccache compression level: $CCACHE_COMPRESSLEVEL, size limit: $CCACHE_MAXSIZE"
      fi
      ccache --print-stats | summarize_ccache || true
      echo
      echo '```text'
      ccache --show-stats || true
      echo '```'
    fi
  } >> "$GITHUB_STEP_SUMMARY"

  exit "$status"
}
