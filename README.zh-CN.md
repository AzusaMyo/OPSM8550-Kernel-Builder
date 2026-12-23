# 一加骁龙内核构建器

[![Validate build pipeline](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml)
[![Check upstream health](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml)
[![Latest release](https://img.shields.io/github/v/release/AzusaMyo/OPSM8550-Kernel-Builder?include_prereleases&sort=date)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/releases)
[![License](https://img.shields.io/github/license/AzusaMyo/OPSM8550-Kernel-Builder)](LICENSE)

[English](README.md) · **简体中文** · [日本語](README.ja.md)

本项目使用 GitHub Actions，为搭载骁龙 7 Gen 3（SM7550）、8 Gen 1（SM8450）、8 Gen 2（SM8550）和 8 Gen 3（SM8650）的部分一加机型构建 GKI 内核，可选集成 KernelSU-Next、BakaSU、SukiSU、FinaSU 等 Root 方案，以及 SUSFS / NoMount / ZeroMount 附加组件。内核与模块源码在构建时从上游获取并固定到具体提交，每次构建生成带设备校验的 AnyKernel3 刷机包、内核 `Image`、构建信息和校验文件。

> [!NOTE]
> 仓库名中的 SM8550 是历史原因，目前已支持 4 个平台、14 种机型与源码组合。

> [!WARNING]
> 刷入自定义内核可能导致手机无法开机。构建成功**不代表**内核与你的固件、地区版本或 ROM 模块兼容。刷机前请保留可恢复的原厂 `boot` 镜像，并先阅读[刷机前检查](#刷机前检查)。使用本项目的风险由你自行承担。

> [!TIP]
> 本页是中文使用指南。更深入的技术细节在 [docs/](docs/) 目录中，目前仅提供英文。

## 目录

- [快速开始](#快速开始)
- [选择构建配置](#选择构建配置)
- [选择 Root 与附加组件](#选择-root-与附加组件)
- [构建模式](#构建模式)
- [刷机前检查](#刷机前检查)
- [高级构建](#高级构建)
- [本地 Linux 构建](#本地-linux-构建)
- [常见问题](#常见问题)
- [已知限制](#已知限制)
- [更多文档](#更多文档)
- [参与贡献与反馈问题](#参与贡献与反馈问题)
- [致谢](#致谢)

## 快速开始

1. **Fork** 本仓库，并在 Fork 仓库的 **Actions** 页面启用工作流。
2. 打开 **Actions → Build OnePlus Kernel → Run workflow**（`build.yml`）。
3. 按下表选择五个选项：

| 选项 | 选择方法 |
| --- | --- |
| **Build profile** | 同时匹配手机**和**已安装的 ROM。使用 crDroid 时选择对应的 crDroid 配置。见[选择构建配置](#选择构建配置)。 |
| **Kernel branch** | 选择与已安装 ROM 一致的分支，例如 crDroid 的 `16.0` 或 `17.0`。`Auto (recommended)` 会跟随上游推荐分支，可能**比手机上的系统更新**。`Android 16 + 17 (crDroid batch)` 会同时构建两个版本。 |
| **Root solution** | 默认 `No root changes` 保留源码已有状态（部分社区源码可能已内置 Root）。也可以选择一个 Root 方案，或三合一批量构建。 |
| **Root add-ons** | 默认 `None`，兼容的 Root 方案可加 SUSFS / NoMount / ZeroMount。不支持的组合会在规划阶段报错。 |
| **Build mode** | 初次适配或上游更新后，先选 `Patch/config validation only`。需要刷机包时再选 `Full build (artifact only)`。 |

4. 运行完成后，在运行页面下载 `kernel-package-*` 产物（保留 14 天），然后按[刷机前检查](#刷机前检查)操作。

**示例：** 一加 11 或 12R 使用 crDroid 12（Android 16）时，选择 `SM8550 | OnePlus 11 / 12R | crDroid` 和 `16.0`。crDroid 13（Android 17）选择 `17.0`。

> [!NOTE]
> crDroid 13 基于 Android 17，对应分支是 `17.0`，不要与 Android 分支 `13.0` 混淆。

主工作流会自动选择推荐的 Clang，并保持严格的 GKI 模块检查。只有需要旧分支、指定编译器或固定源码提交时，才使用[高级构建](#高级构建)。

## 选择构建配置

工作流只提供经过适配的机型与源码组合，避免 SoC 和源码搭配错误。请**同时**匹配手机和已安装的 ROM。

| 机型 | 已安装的 ROM | Build profile |
| --- | --- | --- |
| 一加 Nord CE4 | crDroid | `SM7550 \| OnePlus Nord CE4 \| crDroid (recommended for crDroid)` |
| | 其他 / 开发版 | `SM7550 \| OnePlus Nord CE4 \| development` |
| 一加 10 Pro | OxygenOS | `SM8450 \| OnePlus 10 Pro \| OnePlus official` |
| 一加 10T / Ace Pro | LineageOS | `SM8450 \| OnePlus 10T / Ace Pro \| LineageOS community` |
| 一加 11 | OxygenOS | `SM8550 \| OnePlus 11 \| OnePlus official` |
| | LunarisOS | `SM8550 \| OnePlus 11 \| LunarisOS` |
| 一加 11 / 12R / Ace 3 | LineageOS | `SM8550 \| OnePlus 11 / 12R \| LineageOS (recommended)` |
| | crDroid | `SM8550 \| OnePlus 11 / 12R \| crDroid` |
| 一加 12R | OxygenOS | `SM8550 \| OnePlus 12R \| OnePlus official` |
| | Lunaris-AOSP | `SM8550 \| OnePlus 12R \| Lunaris-AOSP` |
| 一加 12R / Ace 3 | 开发版 | `SM8550 \| OnePlus 12R \| development` |
| 一加 12 | OxygenOS | `SM8650 \| OnePlus 12 \| OnePlus official` |
| | LineageOS | `SM8650 \| OnePlus 12 \| LineageOS (recommended)` |
| | crDroid | `SM8650 \| OnePlus 12 \| crDroid` |

各刷机包接受的设备 ID、各源码的说明和分支规则见 [docs/devices.md](docs/devices.md)。

## 选择 Root 与附加组件

✅ 支持 · 🧪 实验性 · — 规划阶段拒绝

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

- **SUSFS** 用于向应用隐藏 Root 痕迹。**NoMount** 和 **ZeroMount** 通过 VFS 路径重定向代替挂载，二者不会同时启用。
- **请使用配套的管理器。** FinaSU 需要配套的 v2.1.1 管理器，内核驱动和管理器需要同步更新。
- 批量模式会按所选附加组件，为三个 Root 方案各生成一个变体。

固定版本、管理器配套关系、UAPI 版本和各方案细节见 [docs/root.md](docs/root.md)。

## 构建模式

| 模式 | 结果 |
| --- | --- |
| `Patch/config validation only` | 应用补丁、检查配置并编译相关驱动。速度快，**不生成刷机包**。 |
| `Full build (artifact only)` | 默认模式。完整构建，产物保留 14 天。 |
| `Full build and publish release` | 同样的完整构建，并以不可变标签发布 GitHub Release。发布说明会列出各版本的配置和相对上次匹配构建的变化。 |

完整构建保留上游/厂商与 ABI 相关的配置，并把内核版本后缀固定为源码提交，使 vermagic 与 ROM 的厂商模块保持一致。详见 [docs/packaging.md](docs/packaging.md)。

## 刷机前检查

1. **核对构建信息。** 解压 `kernel-package-*` 产物，核对 `build-info.json` 中的机型、设备 ID、Android 版本、源码分支、提交和编译器。
2. **校验文件。** 在解压目录中运行 `sha256sum --check SHA256SUMS`。从 Release 下载时，使用同一变体对应的 `SHA256SUMS-*` 文件。
3. **保留退路。** 保留与当前 ROM 版本对应、可恢复的原厂 `boot` 镜像。
4. **刷入 ZIP。** 使用 Recovery 或内核刷写工具刷入。安装脚本只替换当前活动槽位 `boot` 分区中的内核，以下任一检查失败都会在写入前中止：
   - 设备代号 / 主板 ID 必须与配置一致；
   - 已安装的 Android 版本和 SDK 必须与 ZIP 一致；
   - 必须能明确识别当前活动的 `boot_a`/`boot_b` 槽位。
5. **检查失败时，** 先核对机型、系统版本和分支。不要跳过刷机保护。

厂商和系统模块仍然来自原 ROM，刷入成功不能证明这些模块与新内核兼容。安装脚本的具体检查见 [docs/packaging.md](docs/packaging.md#installer-safety-checks)。

## 高级构建

**Build OnePlus Kernel (Advanced / Debug)**（`build-advanced.yml`）使用相同的构建、验证和打包流程，并额外提供：

| 选项 | 用途 |
| --- | --- |
| 旧分支 | 主工作流未列出的 Android 12–15 旧分支。 |
| Clang 覆盖 | 指定 AOSP Clang 版本。与推荐版本不一致时会出现警告，一般保持 **Recommended**。 |
| `source_commits` | 复现构建：手动指定一个分支，依次输入内核和模块的 40 位小写提交 SHA，中间用空格分隔（内核在前）。适用于全部机型，自动分支和双 Android 批量模式不能使用。 |
| `op12_a16_source_commits` | 仅用于一加 12 crDroid `16.0` 的旧版固定方式。两个提交输入框只能填写一个。 |
| `share_sources` | 批量构建时每个分支只下载一次源码。会增加一个前置任务，建议先对比耗时再常态使用。 |
| ROM GKI module compatibility | 仅限一加 12 crDroid。用于解决 `rfkill.ko` 导致 Wi-Fi 无法加载的实验性选项，会降低模块保护，且不能消除 ABI 或固件差异。 |

分支规则、源码固定和 GKI 兼容模式见 [docs/devices.md](docs/devices.md)。

## 本地 Linux 构建

建议使用 x86-64 Ubuntu 24.04，预装 Git、Bash、jq、Python 3 和 GNU coreutils。在仓库根目录运行：

```bash
bash scripts/build-local.sh --list                     # 列出配置
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan                     # 只解析输入和上游提交
bash scripts/build-local.sh --validate --install-deps  # 检查补丁和配置
bash scripts/build-local.sh --install-deps             # 完整构建
```

- `--install-deps` 会使用 sudo 和 APT 安装缺失的软件包，已安装依赖时可省略。
- 默认是无 Root 改动、严格 GKI 检查的单次完整构建。可按需设置 `INPUT_ROOT_SOLUTION`、`INPUT_ROOT_ADDONS`、`INPUT_CLANG_CHOICE` 或 `INPUT_SOURCE_COMMITS`，取值与工作流选项相同。
- 每次运行都会在 `$LOCAL_BUILD_ROOT`（默认 `~/.local/state/oneplus-kernel/`）下创建独立目录。需要重复构建时请固定源码提交。
- 脚本会输出包含 `plan.json`、`summary.md` 的目录，完整构建成功后还包含已校验的 `release-assets/`。
- 本地构建一次只构建一个变体，不会发布 Release，也不会删除 SDK 或调整系统交换空间。请预留足够的磁盘、内存和交换空间。

## 常见问题

<details>
<summary><b>规划阶段报错：找不到分支</b></summary>

分支菜单是所有源码共用的。例如 LineageOS 没有 `17.0` 或 `seventeen` 分支。请保持 `Auto (recommended)`，或选择所选源码中实际存在的分支。错误信息会给出源码地址。
</details>

<details>
<summary><b>规划阶段报错：Root 与附加组件组合无效</b></summary>

请对照 [Root 组合表](#选择-root-与附加组件)。Official KernelSU、KowSU 和 `No root changes` 不能加附加组件；FinaSU 不支持 ZeroMount；`NoMount only` 只能配合 FinaSU。
</details>

<details>
<summary><b>刷机时提示设备校验失败</b></summary>

ZIP 会输出 AnyKernel 读取到的四个设备值。请确认选择的是你手机对应的配置。如果确实缺少你所在地区的主板 ID，请附上这段输出提交 Issue。不要关闭设备校验。
</details>

<details>
<summary><b>刷机时提示 Android 版本或 SDK 不匹配</b></summary>

ZIP 只接受构建分支对应的 Android 版本。请用与 ROM 一致的分支重新构建。在 Recovery 中请先挂载当前活动的 system 分区，让安装脚本能读取 ROM 的 `build.prop`。
</details>

<details>
<summary><b>FinaSU 管理器显示未安装</b></summary>

请安装 [docs/root.md](docs/root.md#finasu) 中列出的配套 FinaSU v2.1.1 管理器，并同步更新内核和管理器。
</details>

<details>
<summary><b>一加 12 crDroid 刷入后 Wi-Fi 无法使用</b></summary>

ROM 中的 `rfkill.ko` 可能被新内核拒绝加载，导致 Wi-Fi 驱动无法加载。实验性解决方法及其代价见 [ROM GKI module compatibility](docs/devices.md#oneplus-12-crdroid-rom-gki-module-compatibility)。
</details>

<details>
<summary><b>重试发布时提示产物与计划不一致</b></summary>

之前生成的产物必须与本次计划和构建器提交一致。如果旧产物与新计划冲突，请重新构建整个矩阵。
</details>

## 已知限制

- 构建成功不能证明内核适用于该机型的所有固件、地区版本或启动链。
- 社区源码不是一加官方源码。
- 无法识别的 ROM 分支只能做补丁/配置验证。需要刷机包时请选择已识别的分支。
- 本流程只构建 GKI `Image`，不会重新构建所有厂商模块，也不会替换设备固件。
- NoMount 和 ZeroMount 会修改 VFS 行为，上游项目标记为实验性。KPM 会在运行时修改内核行为，所有 SukiSU 配置都应视为实验性。请先在可恢复的设备上测试。
- 运行时性能参数保持上游/厂商默认值。KASAN、LTO 模式、调度器修改和编译优化等选项需要针对设备做启动、稳定性、功耗和性能测试后才会成为默认值。

## 更多文档

以下文档目前仅提供英文。

| 文档 | 内容 |
| --- | --- |
| [docs/devices.md](docs/devices.md) | 设备 ID、各源码说明、Android 分支、双版本批量构建、源码固定、一加 12 GKI 兼容模式 |
| [docs/root.md](docs/root.md) | Root 配置、管理器配套、固定版本、SUSFS / NoMount / ZeroMount 细节 |
| [docs/packaging.md](docs/packaging.md) | 构建模式、安装检查、产物、构建溯源和发布校验 |
| [docs/performance.md](docs/performance.md) | ccache、交换空间、构建耗时报告和仓库变量 |
| [docs/maintenance.md](docs/maintenance.md) | 测试、上游健康检查、依赖更新评审和 CI 安全 |
| [scripts/README.md](scripts/README.md) | 脚本说明和测试环境 |

## 参与贡献与反馈问题

- 提交 PR 前请运行 `bash scripts/tests/offline.sh` 和 `actionlint`。macOS 的依赖安装方法见[测试说明](scripts/README.md#tests)。
- 上游固定版本在 [`scripts/config/pins.json`](scripts/config/pins.json)，机型配置在 [`scripts/config/profiles.json`](scripts/config/profiles.json)。
- 反馈构建或刷机问题时，请附上工作流运行链接、`build-info.json` 和 diagnostics 产物；刷机问题请附上安装脚本的输出。

## 致谢

本项目只负责自动化构建，内核、驱动和工具均来自各上游项目，包括一加内核源码、[LineageOS](https://lineageos.org/)、[crDroid](https://crdroid.net/)、LunarisOS / Lunaris-AOSP 维护者、[KernelSU](https://github.com/tiann/KernelSU)、[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)、[BakaSU](https://github.com/Baka-SU/BakaSU)、[SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)、[FinaSU](https://github.com/LyraVoid/FinaSU)、[KowSU](https://github.com/KOWX712/KernelSU)、[SUSFS](https://gitlab.com/simonpunk/susfs4ksu)、[NoMount](https://github.com/maxsteeel/nomount)、ZeroMount（通过 [Super-Builders](https://github.com/troy896/Super-Builders)）、KernelPatch、[AnyKernel3](https://github.com/osm0sis/AnyKernel3) 和 [Magisk](https://github.com/topjohnwu/Magisk)。

本项目以 [MIT 许可证](LICENSE)发布，各上游组件遵循其各自的许可证。
