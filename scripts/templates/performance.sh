#!/system/bin/sh
# Optional, one boot only. The AnyKernel installer never executes this file.
set -u
cpu='@cpu_uclamp@'
swap='@swappiness@'
compressor='@zram@'
scheduler='@io_scheduler@'
mode=${1:-preview}
case "$mode" in
  preview) ;;
  apply)
    if [ "$(id -u)" != 0 ]; then
      echo "Root is required for apply." >&2
      exit 1
    fi ;;
  *) echo "Usage: sh performance.sh [preview|apply]" >&2; exit 2 ;;
esac

status=0
skip() {
  echo "Skipped $1" >&2
  status=1
}

set_node() {
  node=$1
  target=$2
  if ! before=$(cat "$node" 2>/dev/null); then
    skip "$node (unavailable)"
    return
  fi
  case "$node" in
    */scheduler|*/comp_algorithm)
      case " $before " in
        *" [$target] "*) echo "$node already uses $target"; return ;;
        *" $target "*) ;;
        *) skip "$node ($target unavailable)"; return ;;
      esac ;;
  esac
  echo "$node  $before -> $target"
  if [ "$mode" = apply ]; then
    if [ -w "$node" ] && printf '%s\n' "$target" > "$node" && after=$(cat "$node"); then
      echo "Read back $after"
      case "$after" in
        "$target"|"$target.00"|*"[$target]"*) ;;
        *) skip "$node (requested value did not persist)" ;;
      esac
    else
      skip "$node (write or read-back failed)"
    fi
  fi
}

if [ -n "$cpu" ]; then
  clamp=/dev/cpuctl/top-app/cpu.uclamp.min
  [ -e "$clamp" ] || clamp=/sys/fs/cgroup/top-app/cpu.uclamp.min
  set_node "$clamp" "$cpu"
fi
if [ -n "$swap" ]; then
  if grep -q '/zram[0-9]' /proc/swaps; then
    set_node /proc/sys/vm/swappiness "$swap"
  else
    skip "swappiness (no active ZRAM swap)"
  fi
fi
if [ -n "$compressor" ]; then
  zram=/sys/block/zram0
  if [ "$(cat "$zram/disksize" 2>/dev/null)" = 0 ]; then
    set_node "$zram/comp_algorithm" "$compressor"
  elif grep -Fq "[$compressor]" "$zram/comp_algorithm" 2>/dev/null; then
    echo "ZRAM already uses $compressor"
  else
    skip "ZRAM requires an uninitialized device. Active swap is never reset."
  fi
fi
if [ -n "$scheduler" ]; then
  # Follow the userdata partition to its physical queue, never all block devices.
  userdata=$(readlink -f /dev/block/by-name/userdata 2>/dev/null)
  part=/sys/class/block/${userdata##*/}
  if [ -n "$userdata" ] && [ -f "$part/partition" ]; then
    disk=$(dirname "$(readlink -f "$part")")
    set_node "$disk/queue/scheduler" "$scheduler"
  else
    skip "I/O scheduler (cannot identify userdata disk)"
  fi
fi
exit "$status"
