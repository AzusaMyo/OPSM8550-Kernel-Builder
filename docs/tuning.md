# Kernel performance presets

[← Back to README](../README.md)

Both workflows offer **Stock** (default), **A - Daily**, **B - Gaming**,
**C - Battery** and **D - Balanced**. For the extra **Performance** preset or
individual overrides, open **Build OnePlus Kernel (Advanced / Debug)**.
Measure the results on your device before choosing a daily build.

## Pick a starting point

To test **MGLRU alone** in Advanced / Debug, leave `performance_profile` on `Stock`,
choose `mglru = Enable` and leave every other option on `Preset`. Use the
same source commits, compiler, ROM, and root selection for your control build.

| performance_profile | MGLRU default | Lazy RCU default | Clang LTO | Manual top-app minimum | Manual swappiness |
| --- | --- | --- | --- | ---: | ---: |
| Stock | Upstream | Upstream | Upstream | — | — |
| A - Daily | On | Upstream | Upstream | 5% | 100 |
| B - Gaming | On | Off | Upstream | 10% | 80 |
| C - Battery | On | On | Upstream | — | — |
| D - Balanced | On | On | Upstream | 3% | 100 |
| Performance | On | Off | Full | 15% | 80 |

Each individual dropdown overrides just one setting. **Preset** inherits
the row above. **Stock** leaves that setting to the upstream kernel or ROM.
An explicit value wins over the preset. You can combine settings with any
root selection, including `No root changes`. The manual columns only apply
when you run the optional script with root. Some presets can produce identical
kernel configurations, especially when the upstream defaults match the row.

## Build settings

| Input | Effect |
| --- | --- |
| `mglru` | Enable or disable the boot default via `LRU_GEN_ENABLED`, keeping `LRU_GEN` available. |
| `rcu_lazy` | Keep `RCU_LAZY` available and set `RCU_LAZY_DEFAULT_OFF` according to the requested boot default. |
| `debug_checks` | Reduce turns off only `DEBUG_PREEMPT` and `DEBUG_ATOMIC_SLEEP`. This can reduce diagnostic coverage. |
| `lto` | Select Full or Thin Clang LTO. Validate toolchain and module compatibility on your branch. |
| `optimization` | Supply `KCFLAGS=-O2` or `KCFLAGS=-O3` to Kbuild. O3 can increase code size or regress some workloads. |
| `tcp_bbr` | Build in TCP BBR and FQ and request BBR as the default TCP congestion control. The ROM may change it after boot. |

Start with `Patch/config validation only`. The builder merges tuning after
the vendor fragments, checks the resulting Kconfig settings after
`olddefconfig` and rechecks them before packaging. If the branch cannot
satisfy a required option, select `Stock` for that field. A validation job
does not prove that a complete kernel will boot or load the ROM's modules.
Keep a restorable boot image and test a full artifact before publishing.

The ZIP and Image names include a tuning label and a short digest for custom
builds. The Actions summary and `build-info.json` show the resolved settings.
Use the diagnostics artifact's `out/.config` to check the actual build. ROM
startup scripts and boot arguments can override kernel defaults. For example,
[SM8550 LineageOS 23.2](https://github.com/LineageOS/android_kernel_oneplus_sm8550/blob/lineage-23.2/kernel/rcu/Kconfig)
documents a dependency on `rcu_nocbs=all` for lazy RCU. This builder leaves the
ROM's boot arguments intact.

```sh
adb shell cat /sys/kernel/mm/lru_gen/enabled
adb shell cat /sys/module/rcutree/parameters/enable_rcu_lazy
adb shell cat /proc/cmdline
adb shell cat /proc/sys/net/ipv4/tcp_congestion_control
```

The low bit of the [MGLRU mask](https://github.com/LineageOS/android_kernel_oneplus_sm8550/blob/lineage-23.2/Documentation/admin-guide/mm/multigen_lru.rst)
controls the main switch. Both `0x0001` and `0x0007` have that bit set.
Some kernels restrict access to these files.

## Optional runtime settings

A ZIP with runtime settings contains `performance.sh`. The installer never
runs it. After verifying the ZIP checksum, extract the script on your computer,
review the file, and preview the changes. These examples use a POSIX shell
with a connected, rooted phone.

```sh
unzip -p your-kernel.zip performance.sh > performance.sh
adb shell -T "su -c 'sh -s -- preview'" < performance.sh
```

Run the following only if the preview matches your intent.

```sh
adb shell -T "su -c 'sh -s -- apply'" < performance.sh
```

- `cpu_uclamp` sets the top-app group's minimum utilization as a percentage.
  Compare it to the current value. A higher floor may increase heat and power draw.
- `swappiness` changes the global reclaim preference when ZRAM swap is active.
  It leaves swap size and allocation intact.
- `zram` selects lz4, zstd or lzo-rle only on an **uninitialized** zram0
  offering that compressor. Most ROMs initialize ZRAM before ADB is available.
  In that case, choose the compressor during ROM initialization. The script
  skips changes to active ZRAM and never disables swap.
- `io_scheduler` requests an available scheduler on the physical disk containing
  userdata. Other partitions on that disk share the queue.

The script reports missing nodes, unsupported values and failed writes. It
continues with the remaining settings and exits nonzero for partial results.
Writes are temporary. Reboot to return to ROM startup settings. For compiled
changes, restore the prior boot image or flash the corresponding Stock build.

## Local builds

Use the uppercase input name with an `INPUT_` prefix. The example below
previews Balanced with the ROM's swappiness and an explicit CPU minimum.

```sh
INPUT_PERFORMANCE_PROFILE='D - Balanced' INPUT_SWAPPINESS=Stock \
  INPUT_CPU_UCLAMP=5 bash scripts/build-local.sh --plan
```

The [preset definitions](../scripts/config/performance.json) list all choices.
