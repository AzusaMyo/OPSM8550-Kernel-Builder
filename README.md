# OnePlus Snapdragon Kernel Builder

[![Validate build pipeline](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml)
[![Check upstream health](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml)
[![Latest release](https://img.shields.io/github/v/release/AzusaMyo/OPSM8550-Kernel-Builder?include_prereleases&sort=date)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/releases)
[![License](https://img.shields.io/github/license/AzusaMyo/OPSM8550-Kernel-Builder)](LICENSE)

**English** · [繁體中文](README.zh-TW.md) · [日本語](README.ja.md)

GitHub Actions pipeline that builds GKI kernels for selected OnePlus phones on
Snapdragon 7 Gen 3 (SM7550), 8 Gen 1 (SM8450), 8 Gen 2 (SM8550) and 8 Gen 3
(SM8650), with optional root integrations (KernelSU-Next, BakaSU, SukiSU,
FinaSU and more) and SUSFS / NoMount / ZeroMount add-ons. Kernel sources are
resolved from upstream repositories at build time and pinned to exact commits;
each build produces a device-checked AnyKernel3 ZIP, a raw `Image`, a
provenance manifest and checksums.

> [!NOTE]
> The repository name says SM8550 for historical reasons. The builder now
> covers four SoCs and 15 device/source profiles.

> [!WARNING]
> Flashing a custom kernel can leave your phone unable to boot. A successful
> build does **not** prove that the kernel works with your firmware, region or
> ROM modules. Keep a stock `boot` image you can restore, and read
> [Before flashing](#before-flashing) first. You use this project at your own risk.

## Contents

- [Quick start](#quick-start)
- [Choose a build profile](#choose-a-build-profile)
- [Choose root and add-ons](#choose-root-and-add-ons)
- [Build modes](#build-modes)
- [Before flashing](#before-flashing)
- [Advanced workflow](#advanced-workflow)
- [Local builds](#local-builds)
- [Troubleshooting](#troubleshooting)
- [Limitations](#limitations)
- [Documentation](#documentation)
- [Contributing and reporting issues](#contributing-and-reporting-issues)
- [Credits](#credits)

## Quick start

1. **Fork** this repository and enable workflows in your fork's **Actions** tab.
2. Open **Actions → Build OnePlus Kernel → Run workflow** (`build.yml`).
3. Choose six settings:

| Setting | What to choose |
| --- | --- |
| **Build profile** | The device **and** ROM source you run. On crDroid, pick the crDroid profile. See [Choose a build profile](#choose-a-build-profile). |
| **Kernel branch** | The branch matching your installed ROM, e.g. `16.0` or `17.0` for crDroid. `Auto (recommended)` follows the recommended upstream branch, which may be **newer than your ROM**. `Android 16 + 17 (crDroid batch)` builds both. |
| **Root solution** | `No root changes` keeps the source as-is (some community sources already bundle a root). Otherwise pick an engine or the three-root batch. |
| **Root add-ons** | `None`, or SUSFS / NoMount / ZeroMount for compatible engines. Invalid combinations fail during planning. |
| **Build mode** | For a first try or after an upstream update, run `Patch/config validation only`. Then use `Full build (artifact only)` to get a ZIP. |
| **Performance profile** | *Experimental.* Keep `Stock` (default) for your first build. Later you can try [A - Daily, B - Gaming, C - Battery or D - Balanced](docs/tuning.md). |

4. When the run finishes, download the `kernel-package-*` artifact from the run
   page (kept for 14 days) and go through [Before flashing](#before-flashing).
5. The simplest way to flash is from recovery with `adb sideload`: choose
   **Apply update → Apply from ADB** on the phone, then run
   `adb sideload <kernel-package>.zip` on your computer.
6. Enjoy it!

**Example:** OnePlus 11 or 12R on crDroid 12 (Android 16) →
`SM8550 | OnePlus 11 / 12R | crDroid` + `16.0`. For crDroid 13 (Android 17), use `17.0`.

The main workflow selects the recommended Clang automatically and keeps strict
GKI module checks. Use the [Advanced workflow](#advanced-workflow) only for
legacy branches, compiler overrides, pinned source commits or the extra
performance options below.

### Optional: experimental performance tuning

Once a `Stock` build boots and works on your phone, open
**Build OnePlus Kernel (Advanced / Debug)** (`build-advanced.yml`) to fine-tune
it. Besides the A–D presets, it offers:

| Option | What it does |
| --- | --- |
| `Performance` preset | MGLRU on, lazy RCU off, Full Clang LTO, plus manual 15% top-app minimum and swappiness 80. |
| Build-time overrides | `mglru`, `rcu_lazy`, `debug_checks`, `lto` (Full / Thin), `optimization` (O2 / O3) and `tcp_bbr`. Each one is compiled into the kernel. |
| Manual runtime settings | `cpu_uclamp`, `swappiness`, `zram` and `io_scheduler`. Stored in an optional `performance.sh` inside the ZIP. The installer **never** runs it; you apply it yourself with root. |

Each override defaults to `Preset` (follow the chosen preset). Pick `Stock` to
keep upstream behaviour for that setting, or an explicit value to override it.

> [!TIP]
> Change one setting at a time and run `Patch/config validation only` first.
> Compare against a `Stock` build of the same branch, root and source commits,
> and measure on your device before using it daily. LTO and O3 are the most
> likely to break a build or regress some workloads. See
> [docs/tuning.md](docs/tuning.md) for every option and how to verify it on the
> phone.

## Choose a build profile

Only intentionally configured device/source combinations are offered, so an
incompatible SoC and source cannot be mixed. Match **both** your phone and the
ROM you have installed.

| Device | Your ROM | Workflow profile |
| --- | --- | --- |
| OnePlus Nord CE4 | crDroid | `SM7550 \| OnePlus Nord CE4 \| crDroid (recommended for crDroid)` |
| | Other / development builds | `SM7550 \| OnePlus Nord CE4 \| development` |
| OnePlus 10 Pro | OxygenOS | `SM8450 \| OnePlus 10 Pro \| OnePlus official` |
| OnePlus 10T / Ace Pro | LineageOS | `SM8450 \| OnePlus 10T / Ace Pro \| LineageOS community` |
| OnePlus 11 | OxygenOS | `SM8550 \| OnePlus 11 \| OnePlus official` |
| | LunarisOS | `SM8550 \| OnePlus 11 \| LunarisOS` |
| OnePlus 11 / 12R / Ace 3 | LineageOS | `SM8550 \| OnePlus 11 / 12R \| LineageOS (recommended)` |
| | crDroid | `SM8550 \| OnePlus 11 / 12R \| crDroid` |
| OnePlus 12R | OxygenOS | `SM8550 \| OnePlus 12R \| OnePlus official` |
| | Lunaris-AOSP | `SM8550 \| OnePlus 12R \| Lunaris-AOSP` |
| OnePlus 12R / Ace 3 | Development builds | `SM8550 \| OnePlus 12R \| development` |
| OnePlus 12 | OxygenOS | `SM8650 \| OnePlus 12 \| OnePlus official` |
| | LineageOS | `SM8650 \| OnePlus 12 \| LineageOS (recommended)` |
| | crDroid | `SM8650 \| OnePlus 12 \| crDroid` |
| | Resurrected Remix | `SM8650 \| OnePlus 12 \| Resurrected Remix` |

For Resurrected Remix on OnePlus 12 (Android 17), select **Auto (recommended)** or `rr-17.0`. The OnePlus 11 RR build uses a different kernel and has no matching profile here.

The accepted device IDs of each ZIP, per-source notes and branch rules are in
[docs/devices.md](docs/devices.md).

## Choose root and add-ons

✅ supported · 🧪 experimental · — rejected during planning

| Root solution | `None` | `SUSFS` | `SUSFS + NoMount` | `SUSFS + ZeroMount` | `NoMount only` |
| --- | :-: | :-: | :-: | :-: | :-: |
| `No root changes` | ✅ | — | — | — | — |
| `Official KernelSU` | ✅ | — | — | — | — |
| `KowSU` | ✅ | — | — | — | — |
| `KernelSU-Next` | ✅ | ✅ | 🧪 | 🧪 | — |
| `BakaSU` | ✅ | ✅ | 🧪 | 🧪 | — |
| `SukiSU + KPM (experimental)` | 🧪 | 🧪 | 🧪 | 🧪 | — |
| `FinaSU (experimental)` | 🧪 | 🧪 | 🧪 | — | 🧪 |
| `Batch (SukiSU + BakaSU + KernelSU-Next)` | 🧪 | 🧪 | 🧪 | 🧪 | — |

- **SUSFS** hides root traces from apps. **NoMount** and **ZeroMount** redirect
  VFS paths instead of mounting; they are never combined with each other.
- **Use the matching manager app.** FinaSU builds require the paired FinaSU
  v2.2.2 Manager; update the kernel and Manager together.
- The batch builds three variants (one per engine) with the chosen add-on.

Pinned revisions, manager pairing, UAPI versions and per-engine details are in
[docs/root.md](docs/root.md).

## Build modes

| Mode | Result |
| --- | --- |
| `Patch/config validation only` | Applies patches, verifies the config and compiles the affected drivers. Fast, **no ZIP**. |
| `Full build (artifact only)` | Default. Full build uploaded as a 14-day workflow artifact. |
| `Full build and publish release` | Same verified build, then published as a GitHub Release under an immutable tag. |

Full builds keep the upstream/vendor ABI-sensitive config and pin the kernel
release suffix to the source commit, so vermagic matches the ROM's vendor
modules. Details: [docs/packaging.md](docs/packaging.md).

## Before flashing

1. **Check the build.** Unzip the `kernel-package-*` artifact and check that
   `build-info.json` lists the right device, device IDs, Android version,
   source branch, commits and compiler.
2. **Verify checksums.** In the extracted folder run
   `sha256sum --check SHA256SUMS`. For Release downloads, use the
   `SHA256SUMS-*` file of the same variant.
3. **Keep a way back.** Keep a restorable stock `boot` image for your current
   ROM version.
4. **Flash the ZIP** with a recovery or a kernel flasher. The installer only
   replaces the kernel inside the active slot's `boot` partition, and aborts
   without writing if any check fails:
   - device codename / board ID must match the profile;
   - installed Android release and SDK must match the ZIP;
   - the active `boot_a`/`boot_b` slot must be resolved unambiguously.
5. **If a check fails,** re-check the profile, ROM version and branch. Never
   bypass the device or version checks.

Vendor and system modules still come from your ROM. A successful flash does not
prove they are compatible with the new kernel. See
[docs/packaging.md](docs/packaging.md#installer-safety-checks) for exactly what
the installer checks.

## Advanced workflow

**Build OnePlus Kernel (Advanced / Debug)** (`build-advanced.yml`) runs the same
build, verification and packaging pipeline, plus:

| Option | Use |
| --- | --- |
| Legacy branches | Older Android 12–15 branches not shown in the main workflow. |
| Clang override | Pick a specific AOSP Clang. A mismatch with the recommendation emits a warning. Keep **Recommended** otherwise. |
| `source_commits` | Select one explicit branch. Enter a [listed crDroid release ID](scripts/config/rom-releases.json) such as `crDroid-12.14-20261120-salami`, or two full lowercase SHAs separated by a space (kernel first) for any profile. Leave blank for branch tips. [Matching a ROM](docs/devices.md#reproducing-a-source-pair) |
| `op12_a16_source_commits` | Legacy pin input for OnePlus 12 crDroid `16.0`. Fill in only one of the two commit inputs. |
| `share_sources` | Fetch each branch once for multi-root batches. Compare job times before using it routinely. |
| ROM GKI module compatibility | OnePlus 12 crDroid only. Experimental workaround for the `rfkill.ko` / Wi-Fi issue; weakens module protection. |
| **Performance profile** | Advanced also offers the `Performance` preset and [10 individual overrides](docs/tuning.md). |

See [docs/devices.md](docs/devices.md) for branch rules, source pinning and the
GKI compatibility mode.

## Local builds

Use Bash on an x86-64 Ubuntu 24.04 host with Git, jq, Python 3 and GNU
coreutils, from the repository root:

```bash
bash scripts/build-local.sh --list                     # list profiles
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan                     # resolve inputs and upstream commits
bash scripts/build-local.sh --validate --install-deps  # patch/config validation
bash scripts/build-local.sh --install-deps             # full build
```

- `--install-deps` uses sudo and APT to install missing packages; omit it once
  dependencies are installed.
- The default is a single full build with no root changes and strict GKI
  checks. Set `INPUT_ROOT_SOLUTION`, `INPUT_ROOT_ADDONS`, `INPUT_CLANG_CHOICE`
  or `INPUT_SOURCE_COMMITS` to the corresponding workflow values as needed.
- Each run resolves its own plan in a new directory under `$LOCAL_BUILD_ROOT`
  (default `~/.local/state/oneplus-kernel`). Use explicit source pins for
  repeat builds.
- The script prints the directory containing `plan.json`, `summary.md` and,
  after a successful full build, the verified `release-assets/`.
- Local builds build one variant, never publish, and leave system swap, SDKs
  and kernel settings unchanged. Reserve enough disk, memory and swap first.
- Batch builds and publication stay in Actions.

## Troubleshooting

<details>
<summary><b>Planning fails: branch not found</b></summary>

The branch menu is shared across sources. For example, LineageOS has no
`17.0` or `seventeen` branch. Keep `Auto (recommended)` or pick a branch that
exists for the selected source. The error message includes the source URL.
</details>

<details>
<summary><b>Planning fails: invalid root / add-on combination</b></summary>

Check the [root matrix](#choose-root-and-add-ons). Official KernelSU, KowSU and
`No root changes` take no add-ons; FinaSU does not support ZeroMount; `NoMount
only` is FinaSU-only.
</details>

<details>
<summary><b>The ZIP aborts with a device check error</b></summary>

The ZIP prints the four device values reported to AnyKernel. Make sure you
picked the profile for your phone. If your phone's regional board ID is
genuinely missing, open an issue with that output. Do not disable the check.
</details>

<details>
<summary><b>The ZIP aborts with an Android version / SDK error</b></summary>

The ZIP only accepts the Android version of the branch it was built from.
Rebuild with the branch matching your ROM. In recovery, mount the active
system partition so the installer can read the ROM's `build.prop`.
</details>

<details>
<summary><b>FinaSU Manager says it is not installed</b></summary>

Install the paired FinaSU v2.2.2 Manager listed in [docs/root.md](docs/root.md#finasu)
and update the kernel and Manager together.
</details>

<details>
<summary><b>OnePlus 12 crDroid: Wi-Fi does not work after flashing</b></summary>

`rfkill.ko` from the ROM can be rejected by the new kernel, which stops the
Wi-Fi driver from loading. See
[ROM GKI module compatibility](docs/devices.md#oneplus-12-crdroid-rom-gki-module-compatibility)
for the experimental workaround and its trade-offs.
</details>

<details>
<summary><b>Retrying a release fails because packages do not match the plan</b></summary>

Earlier packages must match the plan and builder commit. If an older package
conflicts with a new plan, rebuild the entire matrix.
</details>

## Limitations

- A successful build does not prove that a kernel is safe for every firmware,
  region, or boot stack of the listed device.
- Community sources are not official OnePlus sources.
- Unknown ROM branches support patch/config validation only. Select a
  recognized branch for a flashable ZIP.
- The pipeline builds the raw GKI `Image`; it does not rebuild every vendor
  module or replace device-specific firmware.
- NoMount and ZeroMount modify VFS behavior and their upstreams label them
  experimental. KPM patches the kernel at runtime; treat all SukiSU presets as
  experimental. Test these presets on a recoverable device before distributing them.
- Runtime performance tuning stays at upstream/vendor defaults. Options such
  as KASAN, LTO mode, scheduler changes and compiler optimization flags need
  device-specific boot, stability, power and benchmark testing before becoming
  defaults.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/devices.md](docs/devices.md) | Device IDs, per-source notes, Android branches, dual-version batch, source pinning, OnePlus 12 GKI compatibility mode |
| [docs/root.md](docs/root.md) | Root presets, manager pairing, pinned revisions, SUSFS / NoMount / ZeroMount details |
| [docs/packaging.md](docs/packaging.md) | Build modes, installer checks, outputs, provenance and release verification |
| [docs/performance.md](docs/performance.md) | ccache, swap, build timing reports and repository variables |
| [docs/maintenance.md](docs/maintenance.md) | Tests, upstream health, dependency review and CI security |
| [scripts/README.md](scripts/README.md) | Script reference and test setup |

## Contributing and reporting issues

- Before opening a pull request, run `bash scripts/tests/offline.sh` and
  `actionlint` (see [docs/maintenance.md](docs/maintenance.md#local-checks)).
- Upstream pins live in [`scripts/config/pins.json`](scripts/config/pins.json)
  and profiles in [`scripts/config/profiles.json`](scripts/config/profiles.json).
- When reporting a build or flashing problem, include the workflow run URL,
  `build-info.json`, and the diagnostics artifact (or the installer output for
  flashing problems).

## Credits

This project only automates building. The kernels, drivers and tools come from
their upstream projects, including OnePlus kernel sources,
[LineageOS](https://lineageos.org/), [crDroid](https://crdroid.net/),
LunarisOS / Lunaris-AOSP maintainers,
[KernelSU](https://github.com/tiann/KernelSU),
[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next),
[BakaSU](https://github.com/Baka-SU/BakaSU),
[SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova),
[FinaSU](https://github.com/LyraVoid/FinaSU),
[KowSU](https://github.com/KOWX712/KernelSU),
[SUSFS](https://gitlab.com/simonpunk/susfs4ksu),
[NoMount](https://github.com/maxsteeel/nomount), ZeroMount (via
[Super-Builders](https://github.com/troy896/Super-Builders)), KernelPatch,
[AnyKernel3](https://github.com/osm0sis/AnyKernel3) and
[Magisk](https://github.com/topjohnwu/Magisk).

Licensed under the [MIT License](LICENSE). Upstream components keep their own licenses.
