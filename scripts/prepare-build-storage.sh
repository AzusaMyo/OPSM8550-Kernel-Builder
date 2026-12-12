#!/usr/bin/env bash
# Reserve disk for kernel objects and add swap before linking on CI.
set -euo pipefail

config="${1:?Expected the generated kernel .config}"
swap_dir="${RUNNER_TEMP:-/tmp}"
swapfile="$swap_dir/kernel-build-swapfile"
build_reserve_gib=12
test -r "$config"
# Aim for 48 GiB combined capacity for Full LTO and 24 GiB otherwise.
capacity=24
if grep -Fxq 'CONFIG_LTO_CLANG_FULL=y' "$config"; then
  capacity=48
fi
memory="$(LC_ALL=C free -b)"
ram_gib="$(awk '/^Mem:/ {print int($2/1073741824)}' <<< "$memory")"
existing="$(awk '/^Swap:/ {print int($2/1073741824)}' <<< "$memory")"
: "${ram_gib:?}" "${existing:?}"
target_swap_gib=$((capacity - ram_gib - existing))
if (( target_swap_gib < 0 )); then target_swap_gib=0; fi
if (( target_swap_gib > 32 )); then target_swap_gib=32; fi
minimum_swap_gib=$((8 - existing))
if (( minimum_swap_gib < 0 )); then minimum_swap_gib=0; fi
if (( minimum_swap_gib > target_swap_gib )); then minimum_swap_gib=$target_swap_gib; fi

free_gib() {
  df -B1 --output=avail "$swap_dir" | awk 'NR == 2 {print int($1 / 1073741824)}'
}

active_swaps="$(swapon --show=NAME --noheadings)"
available_gib="$(free_gib)"
if grep -Fxq "$swapfile" <<< "$active_swaps"; then
  target_swap_gib=0
fi
required_gib=$((build_reserve_gib + target_swap_gib))
echo "[storage] RAM ${ram_gib} GiB, existing swap ${existing} GiB, requesting ${target_swap_gib} GiB more."

if [[ "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  for sdk in /usr/local/lib/android /usr/share/dotnet /opt/ghc; do
    (( available_gib < required_gib )) || break
    [[ -d "$sdk" ]] || continue
    echo "[storage] Removing $sdk (${available_gib} GiB available, aiming for ${required_gib} GiB)."
    sudo rm -rf "$sdk"
    available_gib="$(free_gib)"
  done
fi

if (( target_swap_gib == 0 )); then
  if (( available_gib < build_reserve_gib )); then
    echo '::error::Insufficient disk space for kernel objects.'
    exit 1
  fi
else
  swap_gib=$((available_gib - build_reserve_gib))
  if (( swap_gib > target_swap_gib )); then
    swap_gib="$target_swap_gib"
  fi
  if (( swap_gib < minimum_swap_gib )); then
    echo '::error::Insufficient disk space for kernel objects and swap.'
    exit 1
  fi
  if (( swap_gib < target_swap_gib )); then
    echo "::warning::Only ${swap_gib} GiB of additional swap fits alongside the build reserve."
  fi
  if (( swap_gib > 0 )); then
    sudo fallocate -l "${swap_gib}G" "$swapfile"
    sudo chmod 600 "$swapfile"
    sudo mkswap "$swapfile"
    sudo swapon "$swapfile"
  fi
fi

sudo sysctl vm.swappiness=60
df -h "$swap_dir"
free -h
swapon --show
