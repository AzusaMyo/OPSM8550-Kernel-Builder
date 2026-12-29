# Root integrations

[← Back to README](../README.md)

Revisions and checksums quoted on this page mirror
[`scripts/config/pins.json`](../scripts/config/pins.json), which is the
authoritative source. If the two disagree, `pins.json` wins.

- [Choosing a root solution and add-ons](#choosing-a-root-solution-and-add-ons)
- [Three-root batch](#three-root-batch)
- [FinaSU](#finasu)
- [SukiSU (Nova / Ultra) and KPM](#sukisu-nova--ultra-and-kpm)
- [BakaSU](#bakasu)
- [KernelSU-Next](#kernelsu-next)
- [SUSFS](#susfs)
- [NoMount and ZeroMount](#nomount-and-zeromount)

## Choosing a root solution and add-ons

Both workflows split root configuration into two dropdowns: **Root solution**
(the root engine or the three-variant batch) and **Root add-ons**. Each valid
pair expands to one canonical preset; unsupported combinations fail fast
during planning.

| Root solution | Root add-ons | Resolved preset | Status |
| --- | --- | --- | --- |
| `No root changes` | `None` | `No root changes` | Baseline |
| `Official KernelSU` | `None` | `Official KernelSU` | Supported |
| `KowSU` | `None` | `KowSU` | Supported |
| `KernelSU-Next` | `None` | `KernelSU-Next` | Supported |
| `KernelSU-Next` | `SUSFS` | `KernelSU-Next + SUSFS` | Supported |
| `KernelSU-Next` | `SUSFS + NoMount (experimental)` | `KernelSU-Next + SUSFS + NoMount (experimental)` | Experimental |
| `KernelSU-Next` | `SUSFS + ZeroMount (experimental)` | `KernelSU-Next + SUSFS + ZeroMount (experimental)` | Experimental |
| `BakaSU` | `None` | `BakaSU` | Supported |
| `BakaSU` | `SUSFS` | `BakaSU + SUSFS` | Supported |
| `BakaSU` | `SUSFS + NoMount (experimental)` | `BakaSU + SUSFS + NoMount (experimental)` | Experimental |
| `BakaSU` | `SUSFS + ZeroMount (experimental)` | `BakaSU + SUSFS + ZeroMount (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `None` | `SukiSU Nova + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS` | `SukiSU Nova + SUSFS + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS + NoMount (experimental)` | `SukiSU Nova + SUSFS + NoMount + KPM (experimental)` | Experimental |
| `SukiSU + KPM (experimental)` | `SUSFS + ZeroMount (experimental)` | `SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)` | Experimental |
| `FinaSU (experimental)` | `None` | `FinaSU (experimental)` | Experimental |
| `FinaSU (experimental)` | `SUSFS` | `FinaSU + SUSFS (experimental)` | Experimental |
| `FinaSU (experimental)` | `NoMount only (FinaSU experimental)` | `FinaSU + NoMount (experimental)` | Experimental |
| `FinaSU (experimental)` | `SUSFS + NoMount (experimental)` | `FinaSU + SUSFS + NoMount (experimental)` | Experimental |

Rejected examples: any add-on with `No root changes`, `Official KernelSU` or
`KowSU`; `FinaSU` with `ZeroMount`; `NoMount only` with a non-FinaSU engine.

The resolver still accepts single-string preset names and legacy Ultra/ReSukiSU
aliases when `root_addons` is `None`.

## Three-root batch

Selecting `Batch (SukiSU + BakaSU + KernelSU-Next)` starts a three-entry matrix
combining SukiSU, BakaSU, and KernelSU-Next with the chosen **Root add-ons**
(`None`, `SUSFS`, `SUSFS + NoMount (experimental)`, or `SUSFS + ZeroMount (experimental)`).

| Add-on | Variants built |
| --- | --- |
| `SUSFS + NoMount (experimental)` | SukiSU Nova + SUSFS + NoMount + KPM, BakaSU + SUSFS + NoMount, KernelSU-Next + SUSFS + NoMount |
| `SUSFS + ZeroMount (experimental)` | SukiSU Ultra + SUSFS + ZeroMount + KPM, BakaSU + SUSFS + ZeroMount, KernelSU-Next + SUSFS + ZeroMount |

Each entry keeps its own package and diagnostics artifact; release mode
publishes all three builds under the same immutable release tag. With
`Android 16 + 17 (crDroid batch)`, the same root matrix runs once per Android
version and publishes all six builds under that tag.

## FinaSU

FinaSU is pinned to [`LyraVoid/FinaSU v2.2.2`](https://github.com/LyraVoid/FinaSU/releases/tag/v2.2.2),
commit `28f435b1557d367438de92de08548660332f9ad0`.

> [!IMPORTANT]
> Install the matching official
> [`FinaSU_v2.2.2_33467-release.apk`](https://github.com/LyraVoid/FinaSU/releases/download/v2.2.2/FinaSU_v2.2.2_33467-release.apk)
> (SHA-256 `a85b237c80fedaa30392147ddd5de2d3c9ced40f64217df37f1b9cbb563f4a9c`)
> and update the kernel and Manager together. The driver retains UAPI 7
> and the upstream UID policy and fastbootd ioctl numbers.

**Build configuration.** All FinaSU presets enable the driver's KPROBES/EXT4
dependencies, `CONFIG_KALLSYMS_ALL`, dynamic manager support, installed UAPI
headers, and the selected hook backend. They disable debug logging and require
preinit with `KSU_REQUIRE_PREINIT=1`; smoke builds check the ARM64 runner and
blob, and full builds and packaging also check its bytes in the final Image. A
guarded patch moves netisolate's 2064-byte empty cleanup policy from the kernel
stack to read-only storage, preserving the cleanup order.

**Manager certificate.** The verified v2.2.2 manager certificate
(`2d89b50a…5d448458`, 716 bytes, unchanged since v1.2.1) is supplied in the
release signature slot. Both post-build verification and packaging check that
the final Image contains this certificate hash; `build-info.json` records the
manager release, APK URL/digest, certificate hash, and compatibility patch
digest. Release notes link the paired APK. A build using only the upstream
default certificate can boot but reject FinaSU Manager as not installed.

**Hook backends and SUSFS.** The base and NoMount-only presets use Tracepoint.
SUSFS presets use FinaSU's Built-In-only **SUSFS Inline** backend and apply the
kernel-side SUSFS v2.4.0 patch. FinaSU supplies the driver interface. Each
pinned snapshot matches FinaSU's Kconfig and command dispatcher. The v2.2.2
Manager supports `sus_path_uid_filter`, but the built-in driver lacks that
command, so these presets keep the earlier snapshots listed below.

The pinned SUSFS sources do not provide the FUSE directory entry helper that
FinaSU v2.2.2 calls on an inode cache miss. The compatibility patch leaves
those entries visible when no cached inode is available.

| SUSFS target | Pinned commit |
| --- | --- |
| `gki-android13-5.10` | `1bea9e8fb4a64920f068e5da43f9751dfe601199` |
| `gki-android13-5.15` | `fe943d15ec6a1891f7a360bf210589bdffe4e318` |
| `gki-android14-5.15` | `10751e3c83f6e63f886cd2af937fd0a34463824b` |
| `gki-android14-6.1` | `69b8e734920b8f9ed885ab8d112969719698e242` |

**NoMount.** The NoMount presets build FinaSU v2.2.2's vendored NoMount v2.4.0
driver (API **24**) into the kernel with `CONFIG_NOMOUNT=y` and `CONFIG_KEYS=y`.
The four source files are checked against their recorded SHA-256 values. This
keeps the kernel's rule format aligned with the paired Manager/ksud; it does
not follow NoMount `master`. Select **NoMount** in FinaSU Manager's mounting
settings to use it. ksud detects the built-in key API and does not load another
`nomount.ko`; the default automatic mount mode does not activate NoMount.
`build-info.json` records the hook backend and NoMount source repository/ref.

KPM and ZeroMount are not included in the FinaSU presets. Upstream health
includes combined SUSFS/NoMount driver object smoke builds on representative
SM7550, SM8450, SM8550 crDroid, and SM8650 sources. Full kernel compilation and
device boot still need validation before these presets can be considered stable.

## SukiSU (Nova / Ultra) and KPM

- The KPM-only preset (`SukiSU + KPM` + `None`) uses
  [SukiSU Nova v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0).
- The SUSFS KPM presets without ZeroMount use Nova's native SUSFS `builtin-new`
  revision `5a3ec414`. These builds expose manager UAPI 6.
- Legacy Ultra/ReSukiSU aliases keep their existing `SukiSU-Ultra-*` package identifiers.
- Nova uses the checksum-pinned KernelPatch 0.14.0 Linux tool with an ABI 2
  payload built from KernelPatch source revision `1c5b6089`. The released
  0.14.0 payload uses ABI 1. The builder verifies the compiled driver bridge,
  records the payload source and SHA-256, and validates the patched Image
  before packaging.
- The SukiSU ZeroMount preset keeps the Ultra name because it pins
  [the pre-rename driver](https://github.com/SukiSU-Nova/SukiSU-Nova/blob/7fbbb1f12e2410b69c8ebf958be84f165b8d0c93/docs/README.md)
  and uses the checksum-pinned KernelPatch 0.13.9 tool and payload. It applies
  the reviewed manager UAPI 6 backport.
- SukiSU SUSFS presets also enable and verify
  `CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS`. The kernel build filters exact
  symbol names when generating kallsyms.

> [!WARNING]
> KPM dynamically patches kernel behavior at runtime. Treat all SukiSU presets
> as experimental and test them only on a recoverable device.

## BakaSU

BakaSU (formerly ReSukiSU) is fetched from
[`Baka-SU/BakaSU`](https://github.com/Baka-SU/BakaSU) at an exact commit
(resolved from `main` without SUSFS, or pinned for SUSFS). Legacy ReSukiSU
preset inputs remain accepted and resolve to the matching BakaSU integration;
package names and provenance use `BakaSU`.

- BakaSU with SUSFS uses main revision `963810b7` and its native manager UAPI 6.
- The BakaSU ZeroMount variant applies the reviewed manager UAPI 5 backport.

## KernelSU-Next

- The regular KernelSU-Next preset follows `KernelSU-Next/KernelSU-Next@dev`.
- KernelSU-Next + SUSFS and KernelSU-Next + SUSFS + NoMount pin
  `pershoot/KernelSU-Next@dev-susfs` to
  `980cce072b9f62406de0779b30b9632e8e0fcd25` with per-KMI SUSFS v2.4.0
  snapshots that include `sus_path_uid_filter`.
- KernelSU-Next + SUSFS + ZeroMount uses driver revision
  `83349468baf83112f7ed327d6f41ed443f443058` and SUSFS v2.3.0 for
  compatibility with the pinned ZeroMount patch.

## SUSFS

- SUSFS branches are selected from the SoC and Android/kernel branch.
- SUSFS builds require upstream v2.3.0 or newer and explicitly verify the
  `SUS_MAP` and `OPEN_REDIRECT` features in the final config.
- BakaSU, KernelSU-Next, and Nova native SUSFS presets without ZeroMount use
  the December 29, 2026 SUSFS v2.4.0 snapshots. FinaSU uses its own reviewed v2.4.0
  snapshots to match its command dispatcher. ZeroMount presets retain the
  driver and SUSFS v2.3.0 combinations that match the VFS patches.
- The crDroid Android 17 `vfs_statx()` compatibility fix preserves its
  `vfs_getattr()` error path when applying the reviewed 5.15 SUSFS hunk.
- Known vendor include drift and the SukiSU UTS-spoof, KPM resolver,
  kernel-umount, and allowlist drift are repaired only for explicitly
  recognized conflicts. The compatibility checks keep the KPM symbol resolver
  linked and initialized and preserve SukiSU's WebView zygote policy after the
  SUSFS patch. Unknown patch rejects fail closed and are included in diagnostics.

## NoMount and ZeroMount

**NoMount (standalone).** The standalone NoMount integration resolves
`master`, enables `CONFIG_NOMOUNT=y`, and checks both source wiring and kernel
object signatures. NoMount hooks VFS operations and is marked experimental by
its upstream project, so it remains an explicit opt-in instead of changing
existing build presets. FinaSU uses its own vendored NoMount revision (see
[FinaSU](#finasu)).

**ZeroMount.** The three ZeroMount presets fetch the version-matched VFS patch
from a pinned Super-Builders commit, verify a per-GKI SHA-256, and apply it
only after SUSFS. The pipeline verifies the `getname()` and directory-entry
hooks, requires `CONFIG_ZEROMOUNT=y`, and checks the compiled driver.

> [!WARNING]
> ZeroMount and NoMount are kept in separate presets because both implement VFS
> path redirection and are not safe to stack without device-specific runtime
> testing. Test their opt-in presets on a recoverable device before
> distributing them.
