# scripts/

Shell implementation used by the GitHub Actions workflows.

## Top-level scripts

| Script | Purpose |
| --- | --- |
| `build-local.sh` | Plans, validates or builds one variant in an isolated local directory. |
| `install-build-dependencies.sh` | Selects the same mode-specific Ubuntu packages for Linux and Actions. |
| `check-ccache.sh` | Applies the weekly snapshot policy and minimum sample size for early refresh. |
| `build-report.py` | Records timing and memory data and compares each variant with earlier successful builds. |
| `release-report.py` | Adds a configuration table and matching previous revision changes to release notes. |
| `cache-maintenance.py` | Previews superseded ccache entries. Deletion requires `--prune`. |
| `propose-updates.py` | Writes a shared-pin review and optional patch to a separate directory. |
| `install-dependencies.sh` | Installs missing packages using the Ubuntu runner’s distribution package sources. |
| `check-root-updates.sh` | Reports upstream release changes and branch divergence without modifying pins. |
| `check-upstreams.sh` | Resolves all supported profiles against live upstream refs for the scheduled health workflow. |
| `check-upstream-integrations.sh` | Resolves one source pair and smoke-tests each integration in a fresh checkout using shared local Git objects. |
| `kernel_tuning.py` | Resolves [kernel presets](../docs/tuning.md), applies and checks Kconfig, and renders the optional runtime script. |
| `resolve-profile.sh` | Resolves a valid device/source profile, branch, toolchain, add-ons, and every upstream input to exact commits. |
| `plan-build.sh` | Locks kernel/modules per branch and shares root and NoMount revisions across branches. |
| `set-build-metadata.sh` | Assigns package/diagnostics artifact names and branch-specific cache keys; Android batches add A16/A17 labels. |
| `prepare-build-inputs.sh` | Runs source checkout and full-build compiler preparation concurrently and checks both results. |
| `pack-sources.sh` | Creates optional shallow Git packs for multi-root builds without sharing worktrees or Git configuration. |
| `clone-sources.sh` | Fetches exact kernel and modules commits in parallel and prepares the official OnePlus layout when required. |
| `download-clang.sh` | Downloads and validates an AOSP Clang directory from an exact pinned Gitiles commit, retrying incomplete archives before installing from staging. |
| `compile-kernel.sh` | Applies integrations, generates config, performs validation-only runs or a full ccache-backed build, and reports timing/cache metrics. |
| `prepare-build-storage.sh` | Checks available disk space and provisions swap according to the generated kernel config. |
| `make-anykernel-zip.sh` | Creates a device-checked AnyKernel3 ZIP, provenance manifest, release notes, raw Image asset, and SHA-256 checksums. |
| `publish-diagnostics.sh` | Appends config, KPM, SUSFS, NoMount, and ZeroMount proof files to the job summary. |
| `select-release-artifacts.sh` | Selects the newest available artifact for each planned variant across attempts of the same run. |
| `stage-release-assets.sh` | Verifies and merges the selected packages, preserving per-variant manifests and checksums. |
| `verify-release.py` | Checks the selection and manifests against the plan, streams ZIP entries and compares embedded files. |
| `upstream-report.py` | Compares the resolved profile snapshot with the previous successful run. |
| `publish-release.sh` | Uploads the staged files to a draft and publishes it after all uploads succeed. |

## Shared libraries

- `config/pins.json` and `config/profiles.json` store the centralized upstream
  commit pins, checksums, toolchain URLs, device profiles, root presets and legacy aliases.
- `lib/pins.sh` loads `config/pins.json` once per shell process and computes
  scoped cache keys for AOSP Clang and packaging tools.
- `lib/root-source.sh` maps root capabilities and NoMount presets to
  repositories, refs, and pinned revisions from `lib/pins.sh`.
- `lib/profile-data.sh` reads `config/profiles.json` and exposes profile,
  capability-flag (`parse_ksu_capabilities`), Clang, SUSFS, and Android version
  mappings without network access.
- `lib/git-helpers.sh` provides bounded five-attempt retries for upstream ref
  lookup and fetches, plus `git_checkout_pinned_commit` for verified detached
  shallow checkouts with interactive credential prompts disabled in CI.
- `lib/build-monitor.sh` samples build resources and summarizes timings and ccache usage.
- `lib/smoke-targets.sh` selects driver and feature targets for quick validation.
- `lib/build-metadata.sh` validates Android batch flags and version labels so
  two branches sharing one commit still produce distinct artifacts and files.
- `lib/anykernel-helpers.sh` applies and verifies device/version protection in
  AnyKernel3 properties.
- `lib/kernel-helpers.sh` edits and verifies Kconfig values (including rejecting
  tristate `=m` when a symbol must stay disabled) and source insertions, and
  repairs the narrowly identified legacy `extract-cert` `key_pass` guard
  regression without changing provider-aware implementations.
- `lib/ksu-setup.sh` checks out the selected KernelSU-compatible implementation
  at the exact resolved commit from `lib/root-source.sh` and connects it to the
  kernel driver tree.
- `lib/ksu-uapi.sh` applies guarded UAPI 5/6 backports after SUSFS, preserving
  the pinned hook ABI while implementing the newer manager interfaces. The
  optional SukiSU preinit runner remains unavailable and is not advertised.
  Its extension-hub bridge exposes only config-backed KPM/SuSFS discovery and
  forwards KPM IO to the existing loader, retaining legacy ioctl support.
- `lib/kpm-image.sh` injects a release-pinned or source-pinned SukiSU KernelPatch payload after
  full compilation (reusing verified binaries from `KPM_CACHE_DIR` when available),
  inspects the result, and binds the packaging gate to its Image SHA-256.
  Source/config validation alone cannot prove KPM is injected.
- `templates/anykernel.sh` provides the slot-aware OnePlus `boot` installer used
  in release ZIPs instead of AnyKernel3's example-device script.
- `templates/check-android.sh` checks the installed ROM release and SDK against
  the ZIP target after device verification. The updater aborts on missing or
  contradictory Android metadata before starting the boot installer.
- `templates/detect-slot.sh` resolves only valid A/B slots from boot properties,
  cmdline, and bootconfig. Packaging patches both recovery mounting and core
  partition selection to use it; unrecognized upstream detection code fails.
- `lib/susfs-apply.sh` applies SUSFS at an exact commit, repairs explicitly
  recognized upstream drift, enforces the supported version floor, and rejects
  unknown conflicts.
- `patches/sukisu-susfs-core-init-compat.patch` is the guarded compatibility
  delta for the recognized SukiSU Ultra UTS-spoof init and KPM symbol-resolver
  drift.
- `patches/sukisu-susfs-policy-compat.patch` is the guarded compatibility delta
  for the recognized SukiSU Ultra kernel-umount and manager-allowlist drift.
- `lib/nomount-setup.sh` integrates an exact NoMount commit into the kernel fs
  Kconfig/Makefile only for the explicit experimental preset.
- `lib/zeromount-setup.sh` fetches a pinned Super-Builders revision, verifies
  the versioned VFS patch checksum, and preflights it before applying it after
  SUSFS.
- `lib/verify.sh` performs source, config, hook-mode, and binary verification,
  including an LTO-aware `llvm-nm` check of the compiled KPM resolver, plus
  dedicated KPM, SUSFS, NoMount, and ZeroMount proofs. Full builds also verify
  that the final `Image` release suffix identifies the pinned kernel commit.
  SUSFS validation also checks exec/SELinux object references against global
  KernelSU, SUSFS, and SELinux service definitions with the active toolchain's
  `llvm-nm` to catch missing hook symbols before the final kernel link.

## Tests

Run these commands from the repository root. The offline suite needs Bash 4+,
GNU coreutils, awk, sed and patch, Git, jq, Python 3.9+, a C toolchain,
ShellCheck, zip and unzip. Install actionlint for workflow validation.
On macOS with Homebrew and the Xcode command line tools installed, run

```sh
brew install bash coreutils gawk gnu-sed gpatch jq shellcheck actionlint
bash scripts/tests/offline.sh
actionlint
```

The offline runner loads `tests/host-tools.sh` to select GNU programs on
macOS. To run the additional network tests in Bash or zsh, use

```sh
. scripts/tests/host-tools.sh
bash scripts/tests/finasu-manager-test.sh
bash scripts/tests/finasu-features-test.sh
bash scripts/tests/ksu-uapi-test.sh
bash scripts/check-upstreams.sh
```

`tests/performance-test.py` covers cache refresh thresholds, sampled peaks,
retry selection and history deltas. `tests/maintenance-test.py` exercises
cleanup scope, candidate filtering, a local validation fixture and release
comparisons using a simulated GitHub CLI.
`tests/pipeline-test.py` uses temporary command stubs to test storage bounds,
existing swap, draft creation, failed uploads, retries, published releases,
tag mismatches and upstream diffs. It performs no privileged or remote writes.
`tests/android-version-test.py` runs the patched version check with simulated
recovery mounts and booted Android properties for Android 12 through 17.
`tests/android-batch-test.py` checks manual pins, per-branch resolution,
cross-attempt selection and malformed packages with recomputed checksums.

`tests/profile-data-test.sh` verifies all supported profile mappings, root
capability flags, Clang/SUSFS/Android mappings, resolver pins, and workflow
option/caching synchronization.
`tests/config-verify-test.sh` exercises Kconfig generation, ABI/module-compat
guards, certificate host-tool repair, SUSFS hook linkage, and LTO-aware
`llvm-nm` binary verification.
`tests/integrations-compat-test.sh` exercises KernelSU routing,
`git_checkout_pinned_commit`, SUSFS/ZeroMount/SELinux drift recovery, and
NoMount source integration in both `fs/` and `common/fs/` layouts.
`tests/anykernel-package-test.sh` validates the AnyKernel template, active-slot
checks, clean temporary-stage packaging (preserving a clean `AnyKernel3` cache
and skipping fetches on cache hits), and provenance manifests.
FinaSU coverage checks the exact reviewed release pin, checkout routing, required
driver/manager config, and exclusion of the existing SUSFS patch pipeline.
Its upstream-health entries compile the driver on 5.10, 5.15, and 6.1 profiles.
`tests/finasu-manager-test.sh` runs the real pinned FinaSU Kbuild and certificate
matcher against its public release certificate (unchanged from v1.2.1 to
v2.2.0). It reproduces rejection
with the upstream default key, verifies our release-slot arguments authorize
FinaSU while other preset managers stay untrusted, and rejects an Image missing
the release certificate hash. Each FinaSU build also runs this matcher test
against the driver revision it actually checked out, before compiling the
kernel. `lib/finasu-manager.sh` supplies the release identity to every make
invocation; full builds and packaging independently verify the final Image.
`lib/finasu-release.sh` keeps the source commit and matching APK URL/digest
together. The same test job downloads the paired APK and checks its digest and
APK v2 signer against the pinned identity with `tests/finasu-release-test.py`.
`tests/finasu-integration-test.py` applies the guarded netisolate stack patch to
the exact release, compiles the real cleanup function with its UAPI structures,
reproduces the old 2 KiB stack-limit failure, and checks the corrected cleanup
order. It also rejects source drift and missing, wrong-architecture, or
unembedded preinit artifacts. `lib/finasu-integration.sh` applies that patch and
checks preinit in smoke builds, full builds, and packaging. FinaSU config enables
`CONFIG_HEADERS_INSTALL`, disables debug, and installs UAPI headers before
adding `KSU_REQUIRE_PREINIT=1` to subsequent make invocations. Base/NoMount-only
presets use Tracepoint; SUSFS presets use the checked SUSFS Inline backend.
`tests/finasu-features-test.sh` composes all four per-KMI SUSFS snapshots with
the pinned driver. It checks Kconfig/command coverage, executes the real SUSFS
reboot dispatcher (including root restrictions and FD cleanup), and checks the
NoMount add/list/delete wire layouts against ksud. NoMount source integration
is exercised in both `fs/` and `common/fs/` layouts with idempotence checks.
`install_finasu_nomount` verifies the vendored NoMount source digests and reuses the
shared NoMount Kconfig/Makefile wiring. It avoids a floating driver update that
could silently break FinaSU's userspace rule protocol.
crDroid 13 coverage checks Android 17 branch inference, the pinned
`clang-r584948` toolchain, automatic/manual resolver output for all three
crDroid profiles, retained Android 16 selection, and Android 17 ZIP properties.
Android batch coverage resolves A16/A17 separately for all three crDroid
profiles, checks the corresponding recommended Clang and module branches,
and rejects unsupported profiles or an unexpanded batch selection. Real
packaging fixtures check both version gates and A16/A17 filename suffixes.
`tests/android-batch-test.py` runs metadata generation and release staging for
six root/version variants with identical source commits and timestamps. It
checks independent artifacts, stable cache keys, mixed-attempt package selection,
retained manifests and checksums, and rejection of missing or corrupted packages
and colliding asset names.

The push/PR validation workflow runs Bash syntax checks, ShellCheck, these
offline tests, and actionlint. A separate `tests/ksu-uapi-test.sh` integration
test composes the exact upstream drivers with SUSFS and the backports, then
executes the real C service handlers and symbol resolver with host mocks.
It checks restart semantics, duplicate/suffixed/module symbols, lookup argument
errors, capability/permission wiring, idempotence, and rejection of source drift.
Extension tests execute the real bridge for all KPM/SuSFS config combinations,
checking wire layout, routing, unsupported operations, and copy errors.
`tests/kpm-image-test.sh` checks download integrity, patch failure handling,
output inspection, and rejection of a missing or stale Image proof.
`tests/download-clang-test.py` exercises truncated HTTP-success downloads,
invalid tar archives, missing tools, retry exhaustion, and staged installation.
`tests/anykernel-slot-test.py` runs both patched upstream slot-detection paths
against property/cmdline/bootconfig fixtures and rejects invalid or absent slots.
The scheduled upstream-health workflow resolves
every profile and runs a matrix covering KernelSU-Next + SUSFS + NoMount, the combined
SukiSU Nova + SUSFS + NoMount + KPM preset, and BakaSU + SUSFS + NoMount on
representative SM7550, SM8450, SM8550 (including crDroid), and SM8650 sources,
including targeted
integration object compilation and a LunarisOS OnePlus 11 baseline smoke test.
`tests/upstream-integrations-test.py` checks that shallow sources are fetched
once, modifications stay in the individual checkouts, and the group continues
after a variant fails.

## Conventions

- Top-level scripts use `set -euo pipefail`.
- Library files are sourced and do not enable shell options themselves.
- Exact upstream commits are resolved before clone/fetch operations.
- AnyKernel3 uses a tested commit from the canonical `osm0sis/AnyKernel3`
  repository rather than the removed `Kernel-SU/AnyKernel3` fork.
- Full builds pass ccache compiler launchers on the `make` command line and use
  deterministic Kbuild metadata for repeatability.
- Unknown device/source pairs, invalid branch names, patch rejects, missing
  configs, and missing root/KPM/SUSFS/NoMount/ZeroMount signatures fail closed.
