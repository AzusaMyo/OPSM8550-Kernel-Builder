# Maintenance, validation and CI security

[← Back to README](../README.md)

This page is for maintainers and contributors.

- [Local checks](#local-checks)
- [Pull request validation](#pull-request-validation)
- [Upstream health](#upstream-health)
- [Weekly dependency and cache review](#weekly-dependency-and-cache-review)
- [CI security and reliability](#ci-security-and-reliability)

## Local checks

Run `bash scripts/tests/offline.sh` from the repository root, then run
`actionlint`. See [local test setup](../scripts/README.md#tests) for macOS
dependencies and the separate network tests.

Centralized pins, checksums, toolchain URLs, device profiles and root presets
live in [`scripts/config/pins.json`](../scripts/config/pins.json) and
[`scripts/config/profiles.json`](../scripts/config/profiles.json). When a pin
changes, update the matching text in [root.md](root.md) or
[packaging.md](packaging.md) as well.

## Pull request validation

**Validate build pipeline** runs on pushes and pull requests:

- Bash syntax checks
- ShellCheck at warning severity
- offline tests for all fourteen profile mappings, root mappings (including the
  three ZeroMount variants), Clang selection, KPM configuration, SUSFS
  selection/version floor, NoMount/ZeroMount selection and wiring, Android
  version inference, and workflow option synchronization
- actionlint for all workflow files

## Upstream health

**Check upstream health** runs every Monday and can also be started manually.

- It resolves exact commits for all fourteen profiles and runs its integration
  smoke tests grouped across all fourteen profiles.
- A separate advisory table compares FinaSU, SukiSU, KernelSU-Next, BakaSU,
  Magisk, KernelPatch, AnyKernel3, ZeroMount, actionlint, and SUSFS pins
  against upstream. Diverged branches require manual review. Lookup failures
  appear in the table and do not change the integration test result. The
  table also flags manager UAPI drift for BakaSU and KernelSU-Next.
- It compares recommended profiles with the previous successful run on the
  same branch, reports branch, commit and compiler changes in the job summary
  and keeps `upstream.json` for 60 days. The first run or an unavailable
  snapshot establishes a new baseline. This report does not update any pinned
  versions.

Each group installs dependencies and fetches its kernel and modules commits
once. Every integration gets a fresh checkout backed by those shared Git
objects. Coverage:

- KernelSU-Next + SUSFS + NoMount, SukiSU Nova + SUSFS + NoMount + KPM
  (including the crDroid OnePlus 12 / Android 6.1 vendor include drift), and
  BakaSU + SUSFS + NoMount are validated on representative SM7550 (including
  both CE4 source families), SM8450, SM8550 (including crDroid), and SM8650
  sources.
- Additional baseline validation runs for the LunarisOS OnePlus 11,
  Lunaris-AOSP OnePlus 12R, and crDroid OnePlus 12 sources.
- The SukiSU Ultra ZeroMount preset is validated across the representative
  5.10, 5.15, and 6.1 source families; the KernelSU-Next and BakaSU ZeroMount
  presets additionally run against the representative SM8550 LineageOS source.
  BakaSU ZeroMount also runs against the SM8550 crDroid source.

## Weekly dependency and cache review

**Review dependency updates and cache usage** runs on Mondays and on manual
dispatch.

- Its `dependency-review` artifact contains `review.md` and `updates.patch`.
- A proposal requires a fast-forward within the fetched 64-commit history and
  the same shared SUSFS v2.4.0 version. FinaSU and legacy pins stay separate.
- Review the patch and run upstream health before merging.
- Draft PRs require the repository setting allowing Actions to create pull
  requests and `KERNEL_UPDATE_PRS=true`. The workflow never merges changes.

Cache maintenance previews reclaimable space by default. With explicit opt-in
(`KERNEL_CACHE_PRUNE=true`) it keeps the newest snapshot for each ccache key
prefix and cache version, preserves recently used entries, and never targets
Clang or packaging caches. Both write operations are restricted to the default
branch.

## CI security and reliability

- The build job keeps read-only repository permissions and does not persist
  checkout credentials.
- The separate publication job has `contents: write`. It verifies the full set
  of packages before creating or reusing a tag at the workflow commit. It
  uploads assets to a draft, then publishes the Release.
- Each workflow run has one release tag, shared by its attempts. A retry can
  finish a draft, and a published Release completes the run's publication.
- Network Git operations use bounded retries. Release creation and asset
  uploads are idempotent, time-limited, and retried, preventing a stalled
  upload from holding the build runner indefinitely.
- All third-party GitHub Actions are pinned to full commit hashes.
- AOSP Clang archive URLs are pinned to exact Gitiles commits, and changing the
  downloader invalidates the toolchain cache. Both restored and downloaded
  toolchains must pass executable checks and match the pinned revision in
  `AndroidVersion.txt`. The workflow replaces invalid cache entries under a
  fresh key. It allows up to five download attempts with a ten-minute limit per
  transfer and a 25-minute total budget for compiler preparation. Only
  validated extractions enter the cache.
