# Devices, sources and branches

[← Back to README](../README.md)

This page explains how each build profile resolves its upstream sources, which
branches it accepts and the device-specific options it applies. For the short
profile selection table, see [Choose a build profile](../README.md#choose-a-build-profile).

- [Device ID checks](#device-id-checks)
- [Profile notes](#profile-notes)
- [Android version branches](#android-version-branches)
- [Manual branch selection](#manual-branch-selection)
- [Reproducing a source pair](#reproducing-a-source-pair)
- [OnePlus 12 crDroid: ROM GKI module compatibility](#oneplus-12-crdroid-rom-gki-module-compatibility)

## Device ID checks

The workflow exposes only device/source combinations that are intentionally
configured. This avoids late failures caused by selecting an incompatible SoC
and source independently.

| Workflow profile | AnyKernel accepted device IDs |
| --- | --- |
| `SM7550 \| OnePlus Nord CE4 \| development` | `benz`, `OP5D3FL1`, `CPH2613` |
| `SM7550 \| OnePlus Nord CE4 \| crDroid (recommended for crDroid)` | `benz`, `OP5D3FL1`, `CPH2613` |
| `SM8450 \| OnePlus 10 Pro \| OnePlus official` | `negroni`, `OP516EL1`, `OP516FL1` |
| `SM8450 \| OnePlus 10T / Ace Pro \| LineageOS community` | `ovaltine`, `OP5551L1`, `OP5552L1` |
| `SM8550 \| OnePlus 11 \| OnePlus official` | `salami`, `OP591BL1`, `OP594DL1` |
| `SM8550 \| OnePlus 11 \| LunarisOS` | `salami`, `OP591BL1`, `OP594DL1` |
| `SM8550 \| OnePlus 12R \| OnePlus official` | `aston`, `OP5D35L1` |
| `SM8550 \| OnePlus 12R \| Lunaris-AOSP` | `aston`, `OP5D35L1` |
| `SM8550 \| OnePlus 11 / 12R \| LineageOS (recommended)` | OnePlus 11 IDs plus `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` |
| `SM8550 \| OnePlus 11 / 12R \| crDroid` | OnePlus 11 IDs plus `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` |
| `SM8550 \| OnePlus 12R \| development` | `aston`, `OP5D35L1`, `astonc`, `OP5CF9L1` |
| `SM8650 \| OnePlus 12 \| OnePlus official` | `waffle`, `OP5929L1`, `OP595DL1` |
| `SM8650 \| OnePlus 12 \| LineageOS (recommended)` | `waffle`, `OP5929L1`, `OP595DL1` |
| `SM8650 \| OnePlus 12 \| crDroid` | `waffle`, `OP5929L1`, `OP595DL1` |
| `SM8650 \| OnePlus 12 \| Resurrected Remix` | `waffle`, `OP5929L1`, `OP595DL1` |

Every package accepts both its custom-ROM codename and the device-specific
stock board IDs published by the corresponding device tree. Generic SoC board
names such as `taro`, `kalama`, and `pineapple` are deliberately excluded so a
package cannot pass the check merely because another phone shares its chipset.
The check remains enabled, and a rejected flash prints all four device values
reported to AnyKernel so a genuinely missing regional alias can be diagnosed
safely.

## Profile notes

### OnePlus official sources (10 Pro, 11, 12, 12R)

The official OnePlus 10 Pro, OnePlus 11, and OnePlus 12 profiles recommend
paired Android 16 sources. The OxygenOS 15 branches remain available in
manual mode for their corresponding ROMs.

For OnePlus 12R on OxygenOS 16, select `SM8550 | OnePlus 12R | OnePlus official`.
This profile uses `oneplus/sm8550_b_16.0.0_oneplus_12r` for both official
source trees and restricts the Android 16 ZIP to the 12R device IDs. Select
**No root changes** for a build from the official sources without a root
integration.

### OnePlus 10T / Ace Pro (community)

The OnePlus 10T community source is intentionally labeled `ovaltine`; it is
not presented as a OnePlus 10 Pro source.

The profile follows the Android 15 `lineage-22.2` default. An explicit root
preset replaces its bundled KernelSU driver and legacy call sites. The
community Android 16 tree also requires a separate `gki-modules` checkout
providing its OPlus drivers. The published `sm8450-modules` branch only
provides the Qualcomm modules.

### OnePlus Nord CE4

The Nord CE4 source projects store their SM7550/crow device support in
`sm8550`-named kernel and modules repositories and build it with the Kalama
GKI fragments plus the benz-specific `CONFIG_OPLUS_DEVICE_DTBS=y` and
`CONFIG_BENZ_DTB=y` make flags. The profiles keep the real `sm7550` device
identity in release metadata while resolving that upstream naming explicitly.

Use the dedicated crDroid profile on crDroid: it resolves crDroid's own
kernel and modules instead of the unrelated development/Lineage branch, which
is not ABI-compatible with crDroid's first-stage vendor modules.

### OnePlus 11 / 12R crDroid

The OnePlus 11 / 12R crDroid profile passes the common OPlus DTB flag and both
the Salami and Aston device flags on every make invocation, matching the
upstream device configurations for the shared kernel image.

### OnePlus 12 LineageOS, crDroid and Resurrected Remix

These profiles reproduce both device-tree make assignments,
`CONFIG_OPLUS_DEVICE_DTBS=y` from the shared SM8650 BoardConfig and
`CONFIG_WAFFLE_DTB=y` from the waffle BoardConfig, on every make invocation
and record them in build provenance. Command-line Kbuild assignments are not
expected to be written back to `.config`; keeping them on the make command
line matches how the ROM builds its kernel and external modules.

All OnePlus 12 ZIPs use verified ARM64 tools. MagiskBoot and non-KPM BusyBox
come from the official Magisk 31.1 APK. Packaging verifies the APK and
extracted binaries by SHA-256 and checks their ELF architecture.

### Resurrected Remix (OnePlus 12)

For [Resurrected Remix on OnePlus 12](https://resurrectedremix.com/download/waffle/)
(`waffle`), choose `SM8650 | OnePlus 12 | Resurrected Remix` and **Auto (recommended)**
or `rr-17.0`. Both select the `rr-17.0` kernel and modules from the
[maintainer's manifest](https://github.com/jeanrivera/local_manifests_waffle/blob/main/waffle.xml).
The ZIP requires Android 17. Start with **No root changes** and **Stock**.

The 2026-12-21 official build's `boot.img` reports `6.1.174-g5476de4568e2`
and Clang `r596125`, which is the recommended compiler for this branch.
Its `vendor_boot.img` modules report the same kernel release. To reproduce
the source pair checked here, select `rr-17.0` in Advanced and enter these
[commits](#reproducing-a-source-pair) in `source_commits` (kernel first).

```text
5476de4568e2b1375741167c09d4e019bd27ce10 d37780855f33d77ca37ef5a50bca363e52706a61
```

Auto follows both branch tips. Check the installed build before flashing.
Matching version strings alone cannot verify module CRCs or signatures.
The OnePlus 11 RR build dated 2026-11-21 uses AmberKernel
(`5.15.223-AmberKernelV1--g92f4b2fc653b`). Its matching source pair is
unconfirmed, so this profile only accepts OnePlus 12 IDs.

### LunarisOS (OnePlus 11)

The LunarisOS OnePlus 11 profile follows the kernel source published in the
LunarisOS OTA metadata. Its maintainer kernel uses `lineage-23.2`, while its
matching external modules use the `los` branch; the resolver pins both branches
independently and records both exact commits in the build provenance.

### Lunaris-AOSP (OnePlus 12R)

For Lunaris-AOSP 3.13 on OnePlus 12R (`aston`), select
`SM8550 | OnePlus 12R | Lunaris-AOSP`. The profile uses the maintainer's
`lunaris-16.2` kernel and modules branches with AOSP `clang-r563880c`. Select
**No root changes** to build the baseline kernel with the workflow's standard
AnyKernel3 package.

## Android version branches

The crDroid profiles (Nord CE4, OnePlus 11 / 12R / Ace 3, and OnePlus 12)
cover both crDroid 12 (Android 16, branch `16.0`) and crDroid 13 (Android 17,
branch `17.0`). Automatic branch selection follows the upstream default,
currently `17.0`, for both the kernel and matching modules.

> [!NOTE]
> [crDroid 13 is based on Android 17](https://crdroid.net/blog/2026-09-28-crDroid-13-BETA-source-is-now-pushed/),
> so the ROM major version `13` must not be confused with the Android branch `13.0`.

The crDroid Android 17 branches select the pinned AOSP `clang-r584948` toolchain to match
[crDroid's compiler default](https://github.com/crdroidandroid/android_build_soong/blob/17.0/cc/config/global.go).
Flashable ZIPs enforce `supported.versions=17`. SUSFS and ZeroMount still use
the devices' GKI kernel families: Android 14 / 5.15 for Nord CE4 and OnePlus
11 / 12R / Ace 3, and Android 14 / 6.1 for OnePlus 12. The ROM Android version
does not change those kernel-base mappings.

### Dual-version batch (`Android 16 + 17 (crDroid batch)`)

Select **`Android 16 + 17 (crDroid batch)`** in the **kernel branch** dropdown
of either workflow with one of the three crDroid profiles. The workflow starts
separate `16.0` and `17.0` jobs, each resolving its matching kernel/modules
commits. The main workflow automatically selects `clang-r563880c` for A16 and
`clang-r584948` for A17. In Advanced / Debug, keeping Clang on
**Recommended** does the same, while an explicit compiler selection overrides
both jobs.

- Works with every individual root preset, including FinaSU + SUSFS + NoMount.
- Combining it with the three-root batch creates six jobs.
- Package and diagnostics artifacts end in `-A16` or `-A17`; ZIP/Image
  filenames contain `_A16` or `_A17`; each ZIP accepts only its own Android version.
- Release mode publishes every variant under one tag with separate build
  manifests and checksums, even if the two branches point at the same source commit.
- Other source families are rejected early because their Android branch names differ.

## Manual branch selection

In **Build OnePlus Kernel**, **kernel branch** defaults to `Auto (recommended)`
and also offers `Android 16 + 17 (crDroid batch)` plus active ROM branches
(such as `16.0`, `17.0`, `lineage-24.0`, `lineage-23.2`, `lineage-22.2`,
`seventeen`, `sixteen-qpr2`, and OxygenOS 15). For older Android 12–15 branches
or custom AOSP Clang overrides, open **Build OnePlus Kernel (Advanced / Debug)**
and keep Clang on **Recommended** unless you need a specific compiler. A manual
Clang choice that differs from the branch recommendation emits a warning.

> [!WARNING]
> The branch menu is shared across sources: selecting LineageOS does not make
> branches such as `seventeen` or crDroid's `17.0` valid for that repository.
> Keep `Auto (recommended)`, or select an existing branch that matches the
> installed ROM. `Auto` follows the recommended upstream branch, which may be
> newer than the ROM on your phone.

Missing branches fail immediately with a source URL and a selection hint,
before optional root or patch dependencies are queried. Manually selected
branch names are validated with Git before they are written to GitHub Actions
environment files. Every kernel, modules, root implementation, SUSFS, NoMount,
ZeroMount patch, and AnyKernel input is resolved to an exact commit before
cloning.

Unknown ROM branches support patch/config validation only. Select a
recognized branch for a flashable ZIP, because the ZIP's Android version gate
is inferred from the complete ROM branch name.

## Reproducing a source pair

In **Build OnePlus Kernel (Advanced / Debug)**, choose the matching profile
and one explicit branch. Leave **Source revision** (`source_commits`) blank
for the latest commits, or use one of the formats below. Both require a
single branch. Auto and the dual-Android batch cannot select a pinned pair.

### Match an installed crDroid build

Copy the exact ID from the [release catalog](../scripts/config/rom-releases.json).
Match the version, build date and device codename from the ROM ZIP. For example,
`crDroidAndroid-16.0-20261120-salami-v12.14.zip` uses the OnePlus 11 / 12R
crDroid profile, branch `16.0` and ID `crDroid-12.14-20261120-salami`.

Unknown IDs, mismatched profiles and wrong branches stop planning. There is
no nearest-date or latest fallback. On the shared OnePlus 11 / 12R profile,
a release ID narrows the ZIP's device check to the specified phone.
The ZIP checks device and Android version, so check the exact ROM build
yourself against the ID in the ZIP and Image filenames, the release notes
or `rom_release` in `build-info.json`.

Each entry comes from the ROM's `/product/etc/build-manifest.xml`. The
catalog pins both repositories even if upstream has since rewritten the
branch. Checkout verifies both SHAs. If an object is unavailable, the build
fails. No ROM is downloaded by the workflow.

To add a release, match the official [OTA record](https://github.com/crdroidandroid/android_vendor_crDroidOTA)
to the ZIP, then extract the manifest from its product partition or run
`adb pull /product/etc/build-manifest.xml` on that exact build. Check the
project names and upstream branches against the profile. Copy the full
`revision` values for `android_kernel_oneplus_<soc>` and its `-modules`
project (Nord CE4 also uses `sm8550`). Record the SHA-256 of the unmodified
XML in `manifest_sha256`. Confirm both commits can be fetched from their
repositories. Never infer a pair from a release date alone.

### Supply two commits manually

For any profile, enter two full lowercase SHA values separated by a space,
kernel first. The planner checks each manual commit against its branch
tip or verifies ancestry with the GitHub compare API. An inaccessible
comparison or unrelated commit fails planning.

The older `op12_a16_source_commits` option remains available for historical
OnePlus 12 crDroid 16.0 revisions. Fill in only one of the two inputs. With
`op12_a16_source_commits`, choose the OnePlus 12 crDroid profile and branch
`16.0`, then enter the ROM's full kernel commit and full modules commit
(kernel first). Each checkout uses its pinned commit and both commits are
recorded in `build-info.json`. An empty input follows the current branch heads.

These checks cannot establish compatibility with installed ROM modules.

## OnePlus 12 crDroid: ROM GKI module compatibility

**When it matters.** A custom boot-only Image generates a new module signing
key, while the installed ROM keeps its `system_dlkm` GKI modules. On affected
builds, `rfkill.ko` is rejected with `exports protected symbol rfkill_alloc`,
which prevents the dependent `qca_cld3_kiwi_v2` Wi-Fi driver from loading.

**How to use it.** In **Build OnePlus Kernel (Advanced / Debug)**, choose the
OnePlus 12 crDroid profile and set **ROM GKI module compatibility** to
`Use existing ROM system_dlkm modules (experimental)`. This disables
`CONFIG_MODULE_SIG_PROTECT` for that build while retaining module signature
parsing and module version checks. The chosen mode is recorded in
`build-info.json` and in the ZIP filename. To test the known `rfkill.ko`
failure, compare against strict checks with the same source pins and root preset.

> [!CAUTION]
> This mode allows modules whose signature cannot be verified with this
> Image's newly generated key, so only use it with ROM modules you trust. It
> reduces GKI protected-symbol enforcement and does not guarantee
> compatibility if module CRCs or firmware differ. The default remains strict.
