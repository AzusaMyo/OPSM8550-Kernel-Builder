# Build performance and caching

[← Back to README](../README.md)

- [What the workflow optimizes](#what-the-workflow-optimizes)
- [ccache snapshots](#ccache-snapshots)
- [Shared compilers](#shared-compilers)
- [Comparing build performance](#comparing-build-performance)
- [Repository variables](#repository-variables)
- [Source sharing](#source-sharing)

## What the workflow optimizes

The full build passes `CC="ccache clang"` and host compiler wrappers directly
on every `make` invocation so Kbuild cannot replace the ccache launcher.
Build timestamps, user, and host metadata are deterministic for a given kernel
commit, which improves repeat-build cache hits.

The workflow also:

- checks out kernel and modules at exact commits in parallel with AOSP Clang
  preparation on full builds
- installs distribution `clang`/`lld`/`llvm` only for validation mode and
  `gcc-aarch64-linux-gnu` only for ABI 2 KPM builds
- caches the pinned AOSP Clang toolchain, pristine `AnyKernel3` checkout
  (packaged via an isolated staging directory without network fetches on cache
  hits), and verified Magisk/KPM packaging tools
- restores a profile/branch/compiler-specific compressed ccache with a 2 GB
  default limit and a cross-root fallback prefix for faster variant switching
- reports checkout, Clang preparation, ccache restore, config and compile times
  alongside cache settings, hit rate and size
- reclaims hosted runner SDKs only when the generated config and available
  space call for it. The runner reserves 12 GiB for objects and aims for
  48 GiB of RAM plus swap with Full LTO, or 24 GiB otherwise. Existing swap
  counts toward the target. Additional swap is capped at 32 GiB
- samples memory, disk and linker usage every 30 seconds during compilation
  and reports sampled peak RAM, peak swap and minimum free disk space
- uses compression level 1 for package uploads and level 6 for diagnostics

GitHub cache entries are an optimization only. A build remains able to
download or regenerate every cached input.

## ccache snapshots

The first successful compile with cached objects in a UTC week saves a
snapshot keyed by the week, source commits and build inputs unless the
restored snapshot already matches those inputs. Later builds reuse a matching
weekly snapshot for the same profile, branch, compiler, root and compatibility
settings. If no weekly snapshot exists, an older snapshot can warm the cache.

When inputs change and at least 100 calls are cacheable, a hit rate below the
configured threshold (`KERNEL_CCACHE_REFRESH_BELOW`) allows another save within
the same week. Unchanged inputs reuse their existing snapshot.

## Shared compilers

Multi-variant full builds check for a cached compiler once per shared Clang
version. A miss starts one download before the matrix. Each consumer still
checks the compiler and can recover from an unavailable or corrupt cache.

## Comparing build performance

The **Compare build performance** summary records elapsed seconds, ccache hits
and size, and sampled RAM and swap.

- Final link time runs from the first `LTO vmlinux.o`, `LD vmlinux.o` or
  `LD vmlinux` marker through Image creation and is included in compile time.
  An absent marker displays a dash.
- Source and compiler preparation overlap.
- The `build-history` artifact keeps up to 200 recent configurations for 60 days.
- Comparisons use the same Git branch, profile, ROM branch, root, compiler and
  GKI mode. The table flags source changes. Missing history starts a baseline.

## Repository variables

Set these under **Settings → Secrets and variables → Actions → Variables**.
All are optional.

| Variable | Default | Effect |
| --- | --- | --- |
| `KERNEL_CCACHE_SIZE` | `2G` | Local ccache size limit per job. Larger caches also increase transfer and storage costs. |
| `KERNEL_CCACHE_LEVEL` | `6` | Compression level for new objects. Compare `1` or `3` on the same sources and runner type. |
| `KERNEL_CCACHE_REFRESH_BELOW` | `60` | Same-week refresh threshold in percent. Set to `0` to disable early refresh. |
| `KERNEL_WARM_CLANG` | `true` | Pre-warm shared compilers on multi-variant full builds. |
| `KERNEL_SHARE_SOURCES` | `false` | Set to `true` to fetch each branch once when building multiple root variants. |
| `KERNEL_CACHE_PRUNE` | `false` | Allow weekly removal of superseded default-branch ccache snapshots idle for over three days. |
| `KERNEL_UPDATE_PRS` | `false` | Allow a draft PR for reviewed categories of dependency updates when repository permissions permit. |

## Source sharing

Advanced also provides a per-run `share_sources` checkbox.

- Source sharing adds one preparation job per shared branch. Each publishes
  Git object packs as a one-day artifact for the current attempt.
- Each build imports the packs into fresh repositories and checks out the
  planned commits.
- Missing packs and packs rejected by Git fall back to direct fetches.
- Single-root builds skip source sharing.

Compare end-to-end job times, including artifact transfers, before enabling
this for routine builds.
