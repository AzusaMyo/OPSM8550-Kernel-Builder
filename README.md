# OnePlus Snapdragon Kernel Builder

[中文使用指南](README.zh-CN.md)

GitHub Actions pipeline for building selected OnePlus Snapdragon 7 Gen 3(SM7550),
8 Gen 1(SM8450), 8 Gen 2(SM8550), and 8 Gen 3(SM8650) kernels. The repository contains the build
pipeline, validation, packaging, and release automation; kernel sources are
resolved from upstream repositories at build time.

## Quick start

Open **Actions → Build OnePlus Kernel → Run workflow** (`build.yml`) and choose five settings:

1. **Build profile**: select the device and source that match your ROM.
2. **Kernel branch**: keep `Auto (recommended)`, pick `Android 16 + 17 (crDroid batch)`, or choose an active ROM branch directly.
3. **Root solution**: keep `No root changes`, choose a root engine (`KernelSU-Next`, `BakaSU`, `SukiSU + KPM`, `FinaSU`, `Official KernelSU`, `KowSU`), or choose `Batch (SukiSU + BakaSU + KernelSU-Next)`.
4. **Root add-ons**: keep `None`, or add `SUSFS`, `SUSFS + NoMount`, `SUSFS + ZeroMount`, or `NoMount only (FinaSU experimental)` for compatible root engines. Invalid combinations fail fast during planning.
5. **Build mode**: keep `Full build (artifact only)` for a ZIP, or choose another [build mode](#build-modes).

The main workflow selects the recommended Clang automatically, keeps strict GKI
module checks, and uses the current source revisions while exposing all supported,
experimental, and batch root options plus active branches in one form. After an
upstream update, try `Patch/config validation only` before a full build.

Use **Build OnePlus Kernel (Advanced / Debug)** (`build-advanced.yml`) only when
you need legacy branches, a Clang override, a source commit pair, per-run source
sharing or the OnePlus 12 crDroid GKI module option. Both workflows run the same
`build.yml` build, verification, and packaging pipeline.

### Reproduce a source pair

In Advanced, choose one explicit branch and supply `source_commits` as two
full lowercase SHA values separated by a space, kernel first. This works
across all profiles. The planner checks each commit against its branch tip
or verifies ancestry with the GitHub compare API. An inaccessible comparison,
unrelated commit, automatic branch or dual-Android batch fails planning.
The existing `op12_a16_source_commits` option remains available for historical
OnePlus 12 crDroid 16.0 revisions. Leave one of the two inputs empty.
A manual Clang choice that differs from the branch recommendation emits a
warning. These checks cannot establish compatibility with installed ROM modules.

## Supported build profiles

The workflow exposes only device/source combinations that are intentionally
configured. This avoids late failures caused by selecting an incompatible SoC
and source independently.

| SoC | Target device | AnyKernel accepted device IDs | Source preset |
| --- | --- | --- | --- |
| `sm7550` | OnePlus Nord CE4 | `benz`, `OP5D3FL1`, `CPH2613` | Nord CE4 development |
| `sm7550` | OnePlus Nord CE4 | `benz`, `OP5D3FL1`, `CPH2613` | crDroid (recommended for crDroid) |
| `sm8450` | OnePlus 10 Pro | `negroni`, `OP516EL1`, `OP516FL1` | OnePlus official |
| `sm8450` | OnePlus 10T / Ace Pro | `ovaltine`, `OP5551L1`, `OP5552L1` | LineageOS community |
| `sm8550` | OnePlus 11 | `salami`, `OP591BL1`, `OP594DL1` | OnePlus official |
| `sm8550` | OnePlus 11 | `salami`, `OP591BL1`, `OP594DL1` | LunarisOS |
| `sm8550` | OnePlus 12R | `aston`, `OP5D35L1` | OnePlus official |
| `sm8550` | OnePlus 12R | `aston`, `OP5D35L1` | Lunaris-AOSP |
| `sm8550` | OnePlus 11 / 12R / Ace 3 | OnePlus 11 IDs plus `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` | LineageOS |
| `sm8550` | OnePlus 11 / 12R / Ace 3 | OnePlus 11 IDs plus `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` | crDroid |
| `sm8550` | OnePlus 12R / Ace 3 | `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` | OnePlus 12R development |
| `sm8650` | OnePlus 12 | `waffle`, `OP5929L1`, `OP595DL1` | OnePlus official |
| `sm8650` | OnePlus 12 | `waffle`, `OP5929L1`, `OP595DL1` | LineageOS |
| `sm8650` | OnePlus 12 | `waffle`, `OP5929L1`, `OP595DL1` | crDroid |

The OnePlus 10T community source is intentionally labeled `ovaltine`; it is
not presented as a OnePlus 10 Pro source.

The official OnePlus 10 Pro, OnePlus 11, and OnePlus 12 profiles recommend
paired Android 16 sources. The OxygenOS 15 branches remain available in
manual mode for their corresponding ROMs.

For OnePlus 12R on OxygenOS 16, select `SM8550 | OnePlus 12R | OnePlus official`
in **Build OnePlus Kernel**. This profile uses
`oneplus/sm8550_b_16.0.0_oneplus_12r` for both official source trees and
restricts the Android 16 ZIP to the 12R device IDs. Select **No root changes**
for a build from the official sources without a root integration.

The OnePlus 10T / Ace Pro community profile follows the Android 15
`lineage-22.2` default. An explicit root preset replaces its bundled KernelSU
driver and legacy call sites. The community Android 16 tree also requires a
separate `gki-modules` checkout providing its OPlus drivers. The published
`sm8450-modules` branch only provides the Qualcomm modules.

The Nord CE4 source projects store their SM7550/crow device support in
`sm8550`-named kernel and modules repositories and build it with the Kalama
GKI fragments plus the benz-specific `CONFIG_OPLUS_DEVICE_DTBS=y` and
`CONFIG_BENZ_DTB=y` make flags. The profiles keep the real `sm7550` device
identity in release metadata while resolving that upstream naming explicitly.
Use the dedicated crDroid profile on crDroid: it resolves crDroid's own
kernel and modules instead of the unrelated development/Lineage branch, which
is not ABI-compatible with crDroid's first-stage vendor modules.

The OnePlus 12 LineageOS and crDroid profiles also reproduce both device-tree
make assignments, `CONFIG_OPLUS_DEVICE_DTBS=y` from the shared SM8650
BoardConfig and `CONFIG_WAFFLE_DTB=y` from the waffle BoardConfig, on every
make invocation and record them in build provenance. Command-line Kbuild
assignments are not expected to be written back to `.config`; keeping them on
the make command line matches how the ROM builds its kernel and external
modules.

The OnePlus 12 crDroid profile in **Build OnePlus Kernel (Advanced / Debug)** has an
optional **ROM GKI module compatibility** mode for a boot-only custom Image.
A custom Image generates a new module signing
key, while the installed ROM keeps its `system_dlkm` GKI modules. On affected
builds, `rfkill.ko` is rejected with `exports protected symbol rfkill_alloc`,
which prevents the dependent `qca_cld3_kiwi_v2` Wi-Fi driver from loading.
Selecting `Use existing ROM system_dlkm modules (experimental)` disables
`CONFIG_MODULE_SIG_PROTECT` for that build while retaining module signature
parsing and module version checks. It allows modules whose signature cannot be
verified with this Image's newly generated key, so only use it with ROM modules
you trust. This can let the existing ROM modules load, but it reduces GKI
protected-symbol enforcement and does not guarantee
compatibility if module CRCs or firmware differ. The default remains strict.
The chosen mode is recorded in `build-info.json` and in the ZIP filename.
For older OP12 crDroid Android 16 builds, open **Build OnePlus Kernel (Advanced / Debug)**,
choose the OnePlus 12 crDroid profile, and select branch `16.0` in **kernel branch**. Set `op12_a16_source_commits` to
the ROM's full kernel commit and full modules commit, separated by a space
(kernel first). Each checkout uses its pinned commit, and both commits are
recorded in `build-info.json`. An empty input follows the current branch
heads. To test the known `rfkill.ko` failure, select the experimental GKI
mode explicitly and compare against strict checks with the same source pins
and root preset.
All OnePlus 12 ZIPs use verified ARM64 tools. MagiskBoot and non-KPM BusyBox
come from the official Magisk 31.1 APK. Packaging verifies the APK and
extracted binaries by SHA-256 and checks their ELF architecture.

The LunarisOS OnePlus 11 profile follows the kernel source published in the
LunarisOS OTA metadata. Its maintainer kernel uses `lineage-23.2`, while its
matching external modules use the `los` branch; the resolver pins both branches
independently and records both exact commits in the build provenance.

For Lunaris-AOSP 3.13 on OnePlus 12R (`aston`), select
`SM8550 | OnePlus 12R | Lunaris-AOSP` in **Build OnePlus Kernel**.
The profile uses the maintainer's `lunaris-16.2` kernel and modules
branches with AOSP `clang-r563880c`. Select **No root changes** to build the
baseline kernel with the workflow's standard AnyKernel3 package.

Every package accepts both its custom-ROM codename and the device-specific
stock board IDs published by the corresponding device tree. Generic SoC board
names such as `taro`, `kalama`, and `pineapple` are deliberately excluded so a
package cannot pass the check merely because another phone shares its chipset.
The check remains enabled, and a rejected flash prints all four device values
reported to AnyKernel so a genuinely missing regional alias can be diagnosed
safely.

## Build modes

Both workflows offer three modes:

- `Patch/config validation only` clones exact upstream revisions, applies the
  selected KernelSU/KPM/SUSFS/NoMount/ZeroMount integration, verifies the final
  config, and smoke-compiles the certificate host tool. Every explicit root
  preset also compiles its driver, plus any affected KPM, SUSFS, VFS, proc, reboot,
  NoMount, and ZeroMount objects without spending time on a full kernel compile.
- `Full build (artifact only)` builds and uploads a 14-day workflow artifact.
  This is the default and does not create a permanent GitHub Release.
- `Full build and publish release` first reserves an immutable tag at the
  workflow commit, builds the same verified artifact, then a separate
  least-privilege job publishes the release from that tag.

Full builds preserve the upstream/vendor ABI-sensitive configuration instead of
forcing debugging, symbol-export, or spinlock options. The pipeline also pins
the kernel release suffix to the exact source commit (for example,
`-g0d516eb3375f`) and verifies that release in the final `Image` banner. This
keeps the kernel vermagic aligned with the ROM's vendor modules while the
selected root preset changes only its required feature options.

## crDroid 13 (Android 17)

The existing crDroid profiles cover Nord CE4, OnePlus 11 / 12R / Ace 3, and
OnePlus 12 on crDroid 13. Automatic branch selection follows the upstream
default, currently `17.0`, for both the kernel and matching modules. Manual
selection also offers `17.0`; retain `16.0` for crDroid 12 / Android 16.
[crDroid 13 is based on Android 17](https://crdroid.net/blog/2026-09-28-crDroid-13-BETA-source-is-now-pushed/),
so the ROM major version `13` must not be confused with the Android branch
`13.0`.

Android 17 branches select the pinned AOSP `clang-r584948` toolchain to match
[crDroid's compiler default](https://github.com/crdroidandroid/android_build_soong/blob/17.0/cc/config/global.go).
Flashable ZIPs enforce `supported.versions=17`. SUSFS and ZeroMount still use
the devices' GKI kernel families: Android 14 / 5.15 for Nord CE4 and OnePlus
11 / 12R / Ace 3, and Android 14 / 6.1 for OnePlus 12. The ROM Android version
does not change those kernel-base mappings.

The OnePlus 11 / 12R crDroid profile passes the common OPlus DTB flag and both
the Salami and Aston device flags on every make invocation, matching the
upstream device configurations for the shared kernel image.

To build both Android versions in one run, open **Build OnePlus Kernel** (or **Build OnePlus Kernel (Advanced / Debug)**) and select
**`Android 16 + 17 (crDroid batch)`** in the **kernel branch** dropdown.
Use one of the three crDroid profiles (Nord CE4, OnePlus 11 / 12R, or OnePlus
12). The workflow starts separate `16.0` and `17.0` jobs, each resolving its
matching kernel/modules commits. The main workflow automatically selects `clang-r563880c`
for A16 and `clang-r584948` for A17 (in Advanced / Debug mode, keeping Clang on
**Recommended** does the same, while an explicit compiler selection overrides both jobs).

This works with every individual root preset, including FinaSU + SUSFS +
NoMount. Combining it with either three-root batch creates six jobs. Package
and diagnostics artifacts end in `-A16` or `-A17`, ZIP/Image filenames contain
`_A16` or `_A17`, and each ZIP accepts only its own Android version. Release
mode publishes every variant under one tag with separate build manifests and
checksums, even if the two branches point at the same source commit. Other
source families are rejected early because their Android branch names differ.

## Root integrations

Both **Build OnePlus Kernel** and **Build OnePlus Kernel (Advanced / Debug)** split
root configuration into two concise dropdowns: **Root solution** (the root engine or
the 3-variant batch) and **Root add-ons** (`None`, `SUSFS`, `SUSFS + NoMount`,
`SUSFS + ZeroMount`, or `NoMount only (FinaSU experimental)`). Each valid pair expands
to the corresponding canonical preset below; unsupported combinations (such as
`No root changes`, `Official KernelSU`, or `KowSU` with any add-on, `FinaSU` with
`ZeroMount`, or `NoMount only` with a non-FinaSU engine) fail fast during planning.

| Root solution | Root add-ons | Resolved preset | Status |
| --- | --- | --- | --- |
| `No root changes` | `None` | `No root changes` | Baseline |
| `Official KernelSU` | `None` | `Official KernelSU` | Supported |
| `KernelSU-Next` | `None` | `KernelSU-Next` | Supported |
| `KernelSU-Next` | `SUSFS` | `KernelSU-Next + SUSFS` | Supported |
| `KernelSU-Next` | `SUSFS + NoMount (experimental)` | `KernelSU-Next + SUSFS + NoMount (experimental)` | Experimental |
| `KernelSU-Next` | `SUSFS + ZeroMount (experimental)` | `KernelSU-Next + SUSFS + ZeroMount (experimental)` | Experimental |
| `KowSU` | `None` | `KowSU` | Supported |
| `FinaSU (experimental)` | `None` | `FinaSU (experimental)` | Experimental |
| `FinaSU (experimental)` | `SUSFS` | `FinaSU + SUSFS (experimental)` | Experimental |
| `FinaSU (experimental)` | `NoMount only (FinaSU experimental)` | `FinaSU + NoMount (experimental)` | Experimental |
| `FinaSU (experimental)` | `SUSFS + NoMount (experimental)` | `FinaSU + SUSFS + NoMount (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `None` | `SukiSU Nova + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS` | `SukiSU Nova + SUSFS + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS + ZeroMount (experimental)` | `SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS + NoMount (experimental)` | `SukiSU Nova + SUSFS + NoMount + KPM (experimental)` | Experimental |
| `BakaSU` | `None` | `BakaSU` | Supported |
| `BakaSU` | `SUSFS` | `BakaSU + SUSFS` | Supported |
| `BakaSU` | `SUSFS + ZeroMount (experimental)` | `BakaSU + SUSFS + ZeroMount (experimental)` | Experimental |
| `BakaSU` | `SUSFS + NoMount (experimental)` | `BakaSU + SUSFS + NoMount (experimental)` | Experimental |

FinaSU is pinned to [`LyraVoid/FinaSU v2.1.1`](https://github.com/LyraVoid/FinaSU/releases/tag/v2.1.1),
commit `19ab34b16668c09dc62a544b1d6f500712c61807`. Select `FinaSU (experimental)`
in the root dropdown and install the matching official
[`FinaSU_v2.1.1_33448-release.apk`](https://github.com/LyraVoid/FinaSU/releases/download/v2.1.1/FinaSU_v2.1.1_33448-release.apk).
Its SHA-256 is `1a0df85ebddd94c90f4d610975e502913244cb980d0d2eb7d25c27282db29e96`.
Update the kernel and Manager together. Version 2.1.1 restores the upstream
UID policy and fastbootd ioctl numbers. The reported UAPI remains 7.
The source/APK pair is maintained in `scripts/config/pins.json`.

All FinaSU presets enable the driver's KPROBES/EXT4 dependencies,
`CONFIG_KALLSYMS_ALL`, dynamic manager support, installed UAPI headers, and the
selected hook backend. They disable debug logging and require preinit with
`KSU_REQUIRE_PREINIT=1`; smoke builds check the ARM64 runner and blob, and full
builds and packaging also check its bytes in the final Image. A guarded patch
moves netisolate's 2064-byte empty cleanup policy from the kernel stack to
read-only storage, preserving the cleanup order.

The verified v2.1.1 manager certificate (`2d89b50a…5d448458`, 716 bytes,
unchanged since v1.2.1) is supplied in the release signature slot. Both
post-build verification and packaging check that the final Image contains this
certificate hash; `build-info.json` records the manager release, APK URL/digest,
certificate hash, and compatibility patch digest. Release notes link the paired
APK. A build using only the upstream default certificate can boot but reject
FinaSU Manager as not installed.

The base and NoMount-only presets use Tracepoint. SUSFS presets use FinaSU's
Built-In-only **SUSFS Inline** backend and apply the kernel-side SUSFS v2.4.0
patch. FinaSU supplies the driver interface. Each pinned snapshot matches
FinaSU's Kconfig and command dispatcher. These snapshots precede the
`sus_path_uid_filter` command, which FinaSU v2.1.1 does not implement.

| SUSFS target | Pinned commit |
| --- | --- |
| `gki-android13-5.10` | `1bea9e8fb4a64920f068e5da43f9751dfe601199` |
| `gki-android13-5.15` | `fe943d15ec6a1891f7a360bf210589bdffe4e318` |
| `gki-android14-5.15` | `10751e3c83f6e63f886cd2af937fd0a34463824b` |
| `gki-android14-6.1` | `69b8e734920b8f9ed885ab8d112969719698e242` |

The NoMount presets build FinaSU v2.1.1's vendored NoMount v2.4.0 driver
(API **24**) into the kernel with `CONFIG_NOMOUNT=y` and `CONFIG_KEYS=y`.
The four source files are checked against their recorded SHA-256 values. This
keeps the kernel's rule format aligned with the paired Manager/ksud; it does
not follow NoMount `master`. Select **NoMount** in FinaSU Manager's mounting
settings to use it. ksud detects the built-in key API and does not load another
`nomount.ko`; the default automatic mount mode does not activate NoMount.
`build-info.json` records the hook backend and NoMount source repository/ref.

KPM and ZeroMount are not included in these presets. Upstream-health includes
combined SUSFS/NoMount driver object smoke builds on representative SM7550,
SM8450, SM8550 crDroid, and SM8650 sources. Full kernel compilation and device
boot still need validation before these presets can be considered stable.

BakaSU (formerly ReSukiSU) is fetched from
[`Baka-SU/BakaSU`](https://github.com/Baka-SU/BakaSU) at an exact commit (resolved from `main` without SUSFS, or pinned for SUSFS).
Legacy ReSukiSU preset inputs remain accepted and resolve to the matching
BakaSU integration; package names and provenance use `BakaSU`.

Selecting `Batch (SukiSU + BakaSU + KernelSU-Next)` starts a three-entry matrix
combining SukiSU, BakaSU, and KernelSU-Next with the chosen **Root add-ons**
(`None`, `SUSFS`, `SUSFS + NoMount (experimental)`, or `SUSFS + ZeroMount (experimental)`).
For example, pairing it with `SUSFS + NoMount (experimental)` builds SukiSU Nova +
SUSFS + NoMount + KPM, BakaSU + SUSFS + NoMount, and KernelSU-Next + SUSFS + NoMount;
pairing it with `SUSFS + ZeroMount (experimental)` builds SukiSU Ultra + SUSFS +
ZeroMount + KPM, BakaSU + SUSFS + ZeroMount, and KernelSU-Next + SUSFS + ZeroMount.
Each entry keeps its own package and diagnostics artifact; release mode publishes
all three builds under the same immutable release tag.
With `Android 16 + 17 (crDroid batch)`, the same root matrix runs once per Android
version and publishes all six builds under that tag.

The KPM-only preset (`SukiSU + KPM` + `None`) uses [SukiSU Nova v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0). The SUSFS KPM presets without
ZeroMount use Nova's native SUSFS `builtin-new` revision `5a3ec414`. These builds expose manager UAPI 6.
The resolver still accepts single-string preset names and legacy Ultra/ReSukiSU aliases
when `root_addons` is `None`. They keep their existing `SukiSU-Ultra-*` package identifiers.

Nova uses the checksum-pinned KernelPatch 0.14.0 Linux tool with an ABI 2
payload built from KernelPatch source revision `1c5b6089`. The released
0.14.0 payload uses ABI 1. The builder verifies the compiled driver bridge,
records the payload source and SHA-256, and validates the patched Image
before packaging.

BakaSU with SUSFS uses main revision `963810b7` and its native manager UAPI 6.
BakaSU, KernelSU-Next, and Nova native SUSFS presets without ZeroMount use the
December 8 SUSFS v2.4.0 snapshots. FinaSU uses its own reviewed v2.4.0
snapshots to match its command dispatcher.

ZeroMount presets retain the driver and SUSFS v2.3.0 combinations that match
the VFS patches. The BakaSU and SukiSU ZeroMount variants apply the reviewed
manager UAPI 5 and 6 backports respectively. The SukiSU ZeroMount preset keeps the Ultra name
because it pins [the pre-rename driver](https://github.com/SukiSU-Nova/SukiSU-Nova/blob/7fbbb1f12e2410b69c8ebf958be84f165b8d0c93/docs/README.md)
and uses the checksum-pinned KernelPatch 0.13.9 tool and payload.

Patch/config validation uses the runner's distribution Clang, LLD, and LLVM
binutils; full builds use the selected pinned AOSP toolchain.

The three ZeroMount presets fetch the version-matched VFS patch from a pinned
Super-Builders commit, verify a per-GKI SHA-256, and apply it only after SUSFS.
The pipeline verifies the `getname()` and directory-entry hooks, requires
`CONFIG_ZEROMOUNT=y`, and checks the compiled driver. ZeroMount and NoMount are
kept in separate presets because both implement VFS path redirection and are not
safe to stack without device-specific runtime testing.

SUSFS branches are selected from the SoC and Android/kernel branch. The crDroid
Android 17 `vfs_statx()` compatibility fix preserves its `vfs_getattr()` error
path when applying the reviewed 5.15 SUSFS hunk. Known vendor include drift
and the SukiSU UTS-spoof, KPM resolver, kernel-umount,
and allowlist drift are repaired only for explicitly recognized conflicts. The
compatibility checks keep the KPM symbol resolver linked and initialized and
preserve SukiSU's WebView zygote policy after the SUSFS patch. Unknown patch
rejects fail closed and are included in diagnostics.

KernelSU-Next + SUSFS and KernelSU-Next + SUSFS + NoMount pin
`pershoot/KernelSU-Next@dev-susfs` to
`980cce072b9f62406de0779b30b9632e8e0fcd25` with per-KMI SUSFS v2.4.0 snapshots
that include `sus_path_uid_filter`. KernelSU-Next + SUSFS + ZeroMount uses
driver revision `83349468baf83112f7ed327d6f41ed443f443058` and SUSFS v2.3.0
for compatibility with the pinned ZeroMount patch. The regular KernelSU-Next
preset follows `KernelSU-Next/KernelSU-Next@dev`.

SUSFS builds require upstream v2.3.0 or newer and explicitly verify the
`SUS_MAP` and `OPEN_REDIRECT` features in the final config. The standalone
NoMount integration resolves `master`, enables `CONFIG_NOMOUNT=y`, and
checks both source wiring and kernel object signatures. NoMount hooks VFS
operations and is marked experimental by its upstream project, so it remains
an explicit opt-in instead of changing existing build presets.
SukiSU SUSFS presets also enable and verify
`CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS`. The kernel build filters exact
symbol names when generating kallsyms.

## Manual branch selection

In **Build OnePlus Kernel**, **kernel branch** defaults to `Auto (recommended)` and
also offers `Android 16 + 17 (crDroid batch)` plus active ROM branches (such as `16.0`,
`17.0`, `lineage-23.2`, `lineage-22.2`, and OxygenOS 15). For older Android 12–15
branches or custom AOSP Clang overrides, open **Build OnePlus Kernel (Advanced / Debug)**
and keep Clang on **Recommended** unless you need a specific compiler.

Manually selected branch names are validated with Git before they are written
to GitHub Actions environment files. Every kernel, modules, root implementation,
SUSFS, NoMount, ZeroMount patches, and AnyKernel input are resolved to exact
commits before cloning.

The branch menu is shared across sources: selecting LineageOS does not
make branches such as `seventeen` or crDroid's `17.0` valid for that repository.
Keep `Auto (recommended)`, or select an existing `lineage-*` branch that
matches the installed ROM. Missing branches fail immediately with a source URL
and a selection hint, before optional root or patch dependencies are queried.

## Local builds

Use Bash on an x86-64 Ubuntu 24.04 host with Git, jq, Python 3 and GNU
coreutils. Run from a Git checkout. Each invocation creates a new working
directory under `$LOCAL_BUILD_ROOT` or `~/.local/state/oneplus-kernel`.
Ensure sufficient disk and memory before compilation. Local builds leave
system swap, SDKs and kernel settings unchanged.

```bash
bash scripts/build-local.sh --list
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan
bash scripts/build-local.sh --validate --install-deps
bash scripts/build-local.sh --install-deps
```

The optional `--install-deps` uses sudo and Ubuntu APT. Omit it when dependencies
are installed. The default is a single full build with no root changes and
strict GKI checks. Set `INPUT_ROOT_SOLUTION`, `INPUT_ROOT_ADDONS`, `INPUT_CLANG_CHOICE`
or `INPUT_SOURCE_COMMITS` to the corresponding workflow values as needed.
Each run resolves its own plan. Use explicit source pins for repeat builds.
The script prints the directory containing `plan.json`, `summary.md` and, after
a successful full build, the verified `release-assets/`. Publication and batch
builds remain in Actions.

## Local checks

Run `bash scripts/tests/offline.sh` from the repository root, then run
`actionlint`. See [local test setup](scripts/README.md#tests) for macOS
dependencies and the separate network tests.

## Build performance

The full build passes `CC="ccache clang"` and host compiler wrappers directly
on every `make` invocation so Kbuild cannot replace the ccache launcher.
Build timestamps, user, and host metadata are deterministic for a given kernel
commit, which improves repeat-build cache hits.

The workflow also:

- checks out kernel and modules at exact commits in parallel with AOSP Clang preparation on full builds
- installs distribution `clang`/`lld`/`llvm` only for validation mode and `gcc-aarch64-linux-gnu` only for ABI 2 KPM builds
- caches the pinned AOSP Clang toolchain, pristine `AnyKernel3` checkout (packaged via an isolated staging directory without network fetches on cache hits), and verified Magisk/KPM packaging tools
- restores a profile/branch/compiler-specific compressed ccache with a 2 GB default limit and a cross-root fallback prefix for faster variant switching
- reports checkout, Clang preparation, ccache restore, config and compile times alongside cache settings, hit rate and size
- reclaims hosted runner SDKs only when the generated config and available
  space call for it. The runner reserves 12 GiB for objects and aims for
  48 GiB of RAM plus swap with Full LTO, or 24 GiB otherwise. Existing swap
  counts toward the target. Additional swap is capped at 32 GiB
- samples memory, disk and linker usage every 30 seconds during compilation
  and reports sampled peak RAM, peak swap and minimum free disk space
- uses compression level 1 for package uploads and level 6 for diagnostics

GitHub cache entries are an optimization only. A build remains able to download
or regenerate every cached input.
The first successful compile with cached objects in a UTC week saves a
snapshot keyed by the week, source commits and build inputs unless the restored
snapshot already matches those inputs. Later builds
reuse a matching weekly snapshot for the same profile, branch, compiler,
root and compatibility settings. If no weekly snapshot exists, an older
snapshot can warm the cache. When inputs change and at least 100 calls are
cacheable, a hit rate below the configured threshold allows another save
within the same week. Unchanged inputs reuse their existing snapshot.

Multi-variant full builds check for a cached compiler once per shared
Clang version. A miss starts one download before the matrix. Each consumer
still checks the compiler and can recover from an unavailable or corrupt cache.

**Compare build performance** records elapsed seconds, ccache hits and size,
and sampled RAM and swap. Final link time runs from the first `LTO vmlinux.o`, `LD vmlinux.o`
or `LD vmlinux` marker through Image creation and is included in compile time.
An absent marker displays a dash. Source and compiler preparation overlap.
The `build-history` artifact keeps up to 200 recent configurations for 60 days.
Comparisons use the same Git branch, profile, ROM branch, root, compiler and
GKI mode. The table flags source changes. Missing history starts a baseline.

### Optional Actions repository variables

| Variable | Default | Effect |
| --- | --- | --- |
| `KERNEL_CCACHE_LEVEL` | `6` | Compression level for new objects. Compare `1` or `3` on the same sources and runner type. |
| `KERNEL_CCACHE_SIZE` | `2G` | Local ccache size limit. Larger caches also increase transfer and storage costs. |
| `KERNEL_CCACHE_REFRESH_BELOW` | `60` | Same-week refresh threshold in percent. Set to `0` to disable early refresh. |
| `KERNEL_WARM_CLANG` | `true` | Pre-warm shared compilers on full builds. |
| `KERNEL_CACHE_PRUNE` | `false` | Allow weekly removal of superseded default-branch ccache snapshots idle for over three days. |
| `KERNEL_UPDATE_PRS` | `false` | Allow a draft PR for reviewed categories of dependency updates when repository permissions permit. |
| `KERNEL_SHARE_SOURCES` | `false` | Set to `true` to fetch each branch once when building multiple root variants. |

Advanced also provides a per-run `share_sources` checkbox.
Source sharing adds one preparation job per shared branch. Each publishes
Git object packs as a one-day artifact for the current attempt. Each build
imports the packs into fresh repositories and checks out the planned commits.
Missing packs and packs rejected by Git fall back to direct fetches.
Compare end-to-end job times, including artifact transfers, before enabling
this for routine builds. Single-root builds skip source sharing.

## Safe packaging and provenance

Generated AnyKernel3 ZIPs enable `do.devicecheck=1` and contain only the
device-specific codenames and stock board IDs assigned to the selected profile.
Every ZIP requires one Android major version inferred from the complete ROM
branch name. The build checks that version against the source lock before
compilation and checks the branch again during packaging. A GKI base such as
`android14-6.1` cannot establish which ROM is installed.

Before touching boot, the installer checks the installed Android release and
SDK level against the ZIP. Android 12 accepts API 31 or 32 (12L requires 32).
Android 13 through 17 require APIs 33 through 37, respectively. A numeric
point release such as `16.0.0` is accepted with the matching major and SDK.
This check does not establish QPR, firmware, or vendor module compatibility.

In recovery the installer reads the mounted system's `build.prop`. When
running inside Android it also checks live system properties. Missing release
or SDK information, conflicting versions, and unrecognized values abort the
installation. If recovery cannot read the ROM, mount the active system
partition before retrying. Recovery and vendor versions cannot substitute
for the installed ROM version.

The installer targets the current active `boot`
partition by name, refuses to continue unless the resolved `boot_a`/`boot_b`
path matches that slot, splits and rebuilds the boot image without unpacking
its ramdisk, and replaces only the kernel Image. Slot detection uses the boot
properties, `/proc/cmdline`, and `/proc/bootconfig`, supporting recoveries that
do not publish `ro.boot.slot_suffix`. Missing or invalid slot metadata still
aborts installation without writing a partition. This supports newer devices such as OnePlus 11,
where the first-stage ramdisk lives in `init_boot` and `boot` legitimately has
no ramdisk, while preserving a boot ramdisk when one is present. Upstream
AnyKernel example-device paths and demo ramdisk edits are not included.
AnyKernel3 is pinned to `41f04bd`, including the boot image unpack fix.
KPM packages use MagiskBoot from Magisk 31.1 and prefer BusyBox from the pinned
SukiSU source when available. KPM builds without bundled BusyBox and other
OnePlus 12 builds use both tools from the Magisk APK.
For ARM64 toolsets the installer discards incompatible ARM32 `mkbootfs`
injection and uses BusyBox `cpio`. Packaging verifies all native runtime tools
in these ZIPs are ELF64/AArch64.

Each full build produces `release-assets/` containing:

- a device-checked AnyKernel3 ZIP
- a uniquely named raw `Image`
- `build-info.json` with all exact source commits, the KPM enabled state, and
  the workflow run URL
- `SHA256SUMS`
- generated `release-notes.md`

GitHub Actions uploads these release-ready files as one flat package artifact.
Build logs and configuration are kept in a separate diagnostics artifact,
along with `kpm-source-proof.txt` and `kpm-proof.txt` when KPM is selected (and
equivalent SUSFS/NoMount proofs for those presets). The release job downloads
the newest package for every planned variant. The plan resolves each branch’s
kernel and modules commits once, including any requested manual pins. All
root variants on that branch use that pair. The plan also locks each root
revision and the shared NoMount revision across Android versions. FinaSU
uses its own vendored NoMount revision. When retrying failed jobs,
earlier packages must still match the plan and builder commit.

Before publication, staging checks the SHA-256 list, reads every ZIP entry
to verify CRCs and compares the embedded Image and manifest byte for byte
with the standalone files. It checks the manifest against the planned device,
Android version, branches, commits, compiler, root and compatibility settings.
The plan also specifies the SUSFS, ZeroMount and AnyKernel3 revisions and
whether KPM must be enabled. Both artifact uploads and release staging check the complete
`anykernel.sh` against the rendered template, including all device slots and
active boot settings. They check both helper scripts byte for byte, slot
detector call sites, and the Android gate before installation.

Release notes include a configuration table and input changes since the
last matching variant. The lookup searches up to three releases of this
profile among the 30 most recent releases. Missing history leaves the
configuration table and per-variant details intact.
If an older package conflicts with a new plan, rebuild the entire matrix.

The scheduled health check compares recommended profiles with the previous
successful run on the same branch. It reports branch, commit and compiler
changes in the job summary and keeps `upstream.json` for 60 days. The first
run or an unavailable snapshot establishes a new baseline. This report does
not update any pinned versions.

The same `build-info.json` is embedded in the flashable ZIP. Keep a known-good
stock boot image available and never flash a package whose device check does
not match the phone.

### Weekly maintenance

**Review dependency updates and cache usage** runs on Mondays and on manual
dispatch. Its `dependency-review` artifact contains `review.md` and
`updates.patch`. A proposal requires a fast-forward within the fetched
64-commit history and the same shared SUSFS v2.4.0 version. FinaSU and legacy
pins stay separate. Review the patch and run upstream health before merging.
Draft PRs require the repository setting allowing Actions to create pull
requests and `KERNEL_UPDATE_PRS=true`. The workflow never merges changes.
The upstream health table flags manager UAPI drift for BakaSU and KernelSU-Next.

Cache maintenance previews reclaimable space by default. With explicit opt-in
it keeps the newest snapshot for each ccache key prefix and cache version,
preserves recently used entries, and never targets Clang or packaging caches.
Both write operations are restricted to the default branch.

## CI security and reliability

The build job keeps read-only repository permissions and does not persist
checkout credentials. The separate publication job has `contents: write`. It
verifies the full set of packages before creating or reusing a tag at the
workflow commit. It uploads assets to a draft, then publishes the Release.
Each workflow run has one release tag, shared by its attempts. A retry can
finish a draft, and a published Release completes the run's publication.

Network Git operations use bounded retries. Release creation and asset uploads
are idempotent, time-limited, and retried, preventing a stalled upload from
holding the build runner indefinitely.

All third-party GitHub Actions are pinned to full commit hashes. AOSP Clang
archive URLs are pinned to exact Gitiles commits, and changing the downloader
invalidates the toolchain cache.
Both restored and downloaded toolchains must pass executable checks and
match the pinned revision in `AndroidVersion.txt`. The workflow replaces
invalid cache entries under a fresh key. It allows up to five download
attempts with a ten-minute limit per transfer and a 25-minute total budget
for compiler preparation. Only validated extractions enter the cache.

## Validation and upstream health

Pushes and pull requests run:

- Bash syntax checks
- ShellCheck at warning severity
- offline tests for all fourteen profile mappings, root mappings (including the
  three ZeroMount variants), Clang selection, KPM configuration, SUSFS
  selection/version floor, NoMount/ZeroMount selection and wiring,
  Android version inference, and workflow option synchronization
- actionlint for all workflow files

`Check upstream health` runs every Monday and can also be started manually. It
resolves exact commits for all fourteen profiles and runs its integration smoke
tests grouped across all fourteen profiles. A separate advisory table compares
FinaSU, SukiSU, KernelSU-Next, BakaSU, Magisk, KernelPatch, AnyKernel3,
ZeroMount, actionlint, and SUSFS pins against upstream. Diverged branches
require manual review. Lookup failures appear in the table and do not change
the integration test result.

Each group installs dependencies and fetches its
kernel and modules commits once. Every integration gets a fresh checkout
backed by those shared Git objects. KernelSU-Next + SUSFS + NoMount, SukiSU Nova + SUSFS +
NoMount + KPM
(including the crDroid OnePlus 12 / Android 6.1 vendor include drift),
and BakaSU + SUSFS + NoMount are validated on representative SM7550 (including
both CE4 source families), SM8450, SM8550 (including crDroid), and SM8650
sources, with an additional
baseline validation for the LunarisOS OnePlus 11, Lunaris-AOSP OnePlus 12R,
and crDroid OnePlus 12 sources.
The SukiSU Ultra ZeroMount preset is validated across the representative
5.10, 5.15, and 6.1 source families; the KernelSU-Next and BakaSU ZeroMount
presets additionally run against the representative SM8550 LineageOS source.
BakaSU ZeroMount also runs against the SM8550 crDroid source.

## Important limitations

- A successful build does not prove that a kernel is safe for every firmware,
  region, or boot stack of the listed device.
- Community sources are not official OnePlus sources.
- Unknown ROM branches support patch/config validation only. Select a recognized
  branch for a flashable ZIP.
- This pipeline builds the raw GKI `Image`; it does not rebuild every vendor
  module or replace device-specific firmware.
- NoMount and ZeroMount modify VFS behavior and their upstreams label them
  experimental. Test their opt-in presets on a recoverable device before
  distributing them.
- KPM dynamically patches kernel behavior at runtime. Treat all SukiSU
  presets as experimental and test them only on a recoverable device.
- Runtime performance tuning is intentionally left at upstream/vendor config
  defaults. Options such as KASAN, LTO mode, scheduler changes, and compiler
  optimization flags require device-specific boot, stability, power, and
  benchmark testing before becoming defaults.
