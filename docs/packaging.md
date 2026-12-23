# Packaging, flashing safety and provenance

[← Back to README](../README.md)

- [Build modes in detail](#build-modes-in-detail)
- [ABI-preserving configuration](#abi-preserving-configuration)
- [Installer safety checks](#installer-safety-checks)
- [Packaging tools](#packaging-tools)
- [Build outputs](#build-outputs)
- [Plan locking and release verification](#plan-locking-and-release-verification)
- [Release notes](#release-notes)

## Build modes in detail

- `Patch/config validation only` clones exact upstream revisions, applies the
  selected KernelSU/KPM/SUSFS/NoMount/ZeroMount integration, verifies the final
  config, and smoke-compiles the certificate host tool. Every explicit root
  preset also compiles its driver, plus any affected KPM, SUSFS, VFS, proc,
  reboot, NoMount, and ZeroMount objects without spending time on a full kernel
  compile. Validation uses the runner's distribution Clang, LLD, and LLVM
  binutils; full builds use the selected pinned AOSP toolchain.
- `Full build (artifact only)` builds and uploads a 14-day workflow artifact.
  This is the default and does not create a permanent GitHub Release.
- `Full build and publish release` first reserves an immutable tag at the
  workflow commit, builds the same verified artifact, then a separate
  least-privilege job publishes the release from that tag.

## ABI-preserving configuration

Full builds preserve the upstream/vendor ABI-sensitive configuration instead of
forcing debugging, symbol-export, or spinlock options. The pipeline also pins
the kernel release suffix to the exact source commit (for example,
`-g0d516eb3375f`) and verifies that release in the final `Image` banner. This
keeps the kernel vermagic aligned with the ROM's vendor modules while the
selected root preset changes only its required feature options.

## Installer safety checks

**Device check.** Generated AnyKernel3 ZIPs enable `do.devicecheck=1` and
contain only the device-specific codenames and stock board IDs assigned to the
selected profile (see [Device ID checks](devices.md#device-id-checks)).

**Android version check.** Every ZIP requires one Android major version
inferred from the complete ROM branch name. The build checks that version
against the source lock before compilation and checks the branch again during
packaging. A GKI base such as `android14-6.1` cannot establish which ROM is
installed.

Before touching boot, the installer checks the installed Android release and
SDK level against the ZIP:

| Android | Accepted SDK |
| --- | --- |
| 12 | 31 or 32 (12L requires 32) |
| 13 / 14 / 15 / 16 / 17 | 33 / 34 / 35 / 36 / 37 |

A numeric point release such as `16.0.0` is accepted with the matching major
and SDK. This check does not establish QPR, firmware, or vendor module
compatibility.

In recovery the installer reads the mounted system's `build.prop`. When
running inside Android it also checks live system properties. Missing release
or SDK information, conflicting versions, and unrecognized values abort the
installation. If recovery cannot read the ROM, mount the active system
partition before retrying. Recovery and vendor versions cannot substitute for
the installed ROM version.

**Slot and boot image handling.** The installer targets the current active
`boot` partition by name, refuses to continue unless the resolved
`boot_a`/`boot_b` path matches that slot, splits and rebuilds the boot image
without unpacking its ramdisk, and replaces only the kernel Image. Slot
detection uses the boot properties, `/proc/cmdline`, and `/proc/bootconfig`,
supporting recoveries that do not publish `ro.boot.slot_suffix`. Missing or
invalid slot metadata still aborts installation without writing a partition.
This supports newer devices such as OnePlus 11, where the first-stage ramdisk
lives in `init_boot` and `boot` legitimately has no ramdisk, while preserving
a boot ramdisk when one is present. Upstream AnyKernel example-device paths and
demo ramdisk edits are not included.

## Packaging tools

- AnyKernel3 is pinned to `41f04bd`, including the boot image unpack fix.
- KPM packages use MagiskBoot from Magisk 31.1 and prefer BusyBox from the
  pinned SukiSU source when available. KPM builds without bundled BusyBox and
  other OnePlus 12 builds use both tools from the Magisk APK.
- For ARM64 toolsets the installer discards incompatible ARM32 `mkbootfs`
  injection and uses BusyBox `cpio`. Packaging verifies that all native runtime
  tools in these ZIPs are ELF64/AArch64.

## Build outputs

Each full build produces `release-assets/` containing:

- a device-checked AnyKernel3 ZIP
- a uniquely named raw `Image`
- `build-info.json` with all exact source commits, the KPM enabled state, and
  the workflow run URL (the same file is embedded in the ZIP)
- `SHA256SUMS`
- generated `release-notes.md`

GitHub Actions uploads these release-ready files as one flat package artifact.
Build logs and configuration are kept in a separate diagnostics artifact,
along with `kpm-source-proof.txt` and `kpm-proof.txt` when KPM is selected (and
equivalent SUSFS/NoMount proofs for those presets).

## Plan locking and release verification

The plan resolves each branch's kernel and modules commits once, including any
requested manual pins. All root variants on that branch use that pair. The
plan also locks each root revision and the shared NoMount revision across
Android versions (FinaSU uses its own vendored NoMount revision), as well as
the SUSFS, ZeroMount and AnyKernel3 revisions and whether KPM must be enabled.

The release job downloads the newest package for every planned variant. When
retrying failed jobs, earlier packages must still match the plan and builder
commit. If an older package conflicts with a new plan, rebuild the entire matrix.

Before publication, staging:

1. checks the SHA-256 list;
2. reads every ZIP entry to verify CRCs and compares the embedded Image and
   manifest byte for byte with the standalone files;
3. checks the manifest against the planned device, Android version, branches,
   commits, compiler, root and compatibility settings;
4. checks the complete `anykernel.sh` against the rendered template, including
   all device slots and active boot settings, both helper scripts byte for
   byte, slot detector call sites, and the Android gate before installation
   (the same check also runs on artifact upload).

## Release notes

Release notes include a configuration table and input changes since the last
matching variant. The lookup searches up to three releases of this profile
among the 30 most recent releases. Missing history leaves the configuration
table and per-variant details intact.
