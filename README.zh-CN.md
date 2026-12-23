# 一加骁龙内核构建器

[English](README.md) · [机型与设备 ID 对照表](README.md#supported-build-profiles) · [脚本和测试](scripts/README.md)

本项目使用 GitHub Actions 从上游获取内核和模块源码，生成内核 Image、AnyKernel3 刷机包、构建信息和校验文件。支持 SM7550、SM8450、SM8550 和 SM8650 平台的 14 种机型与源码组合。

## 第一次构建

打开 **Actions → Build OnePlus Kernel → Run workflow**。

| 选项 | 选择方法 |
| --- | --- |
| Build profile | 同时匹配手机和 ROM。使用 crDroid 时选择对应的 crDroid 配置。 |
| Kernel branch | 选择与已安装 ROM 一致的分支。自动模式会跟随推荐分支，可能比手机上的系统更新。 |
| Root solution | 默认 `No root changes` 保留源码已有状态。部分社区源码可能已内置 Root。 |
| Root add-ons | 默认 `None`。不支持的组合会在规划阶段报错。 |
| Build mode | 初次适配选择 `Patch/config validation only`。需要 ZIP 时选择 `Full build (artifact only)`。 |

例如，一加 11 或 12R 使用 crDroid Android 16 时，选择
`SM8550 | OnePlus 11 / 12R | crDroid` 和 `16.0`。Android 17 对应 `17.0`。
同一 crDroid 配置可以一次选择 Android 16 和 17。再选择三种 Root 批量模式时会生成六个独立任务。

**验证模式不生成刷机包。** 完整构建的产物默认保留 14 天。只有明确选择
`Full build and publish release` 才会发布 GitHub Release。发布说明会列出各版本的配置和相对上次匹配构建的变化。

## 刷机前检查

1. 下载对应的 `kernel-package-*` 产物并解压，核对 `build-info.json` 里的机型、设备 ID、Android 版本、源码分支、提交和编译器。
2. 在解压目录中运行 `sha256sum --check SHA256SUMS`。从 Release 下载时，使用同一变体对应的 `SHA256SUMS-*` 文件。
3. 保留可恢复的原厂 boot 镜像。ZIP 会校验设备、系统版本、SDK 和当前活动槽位，只替换 boot 内的内核。系统模块仍来自原 ROM，构建成功不能证明这些模块与新内核兼容。
4. 如果校验失败，先检查机型、系统版本和源码组合。不要跳过刷机保护。

FinaSU 实验配置已配套 [v2.1.1 管理器](https://github.com/LyraVoid/FinaSU/releases/tag/v2.1.1)。
该版本修复了部分 ioctl 编号，内核驱动和管理器需要同步更新。内置 NoMount 版本为 v2.4.0，驱动 API 为 24。
各 Root 方案支持的附加组件见 [英文说明](README.md)。

## 高级构建

**Build OnePlus Kernel (Advanced / Debug)** 提供旧分支、编译器覆盖、源码固定和共享开关。

- `source_commits` 适用于全部机型。手动指定一个分支，依次输入内核和模块的 40 位小写提交 SHA，中间用空格分隔。流水线检查提交是否属于对应分支。自动分支和双 Android 批量模式不能使用这个输入。
- `op12_a16_source_commits` 仅用于一加 12 crDroid 16.0 的旧版固定方式。两个提交输入框只能填写一个。
- 自动选择的 Clang 会随分支变化。手动选择与推荐版本不一致时会出现警告。验证模式使用 Ubuntu 自带的 LLVM 工具链。
- `share_sources` 可在本次批量构建中共享 Git 对象。它会增加一个前置任务，适合在源码下载较慢时做对比。
- 默认保留严格 GKI 检查。一加 12 crDroid 专用的实验兼容选项会降低模块保护，且不能消除 ABI 或固件差异。

## 本地 Linux 构建

建议使用 x86-64 Ubuntu 24.04，预装 Git、Bash、jq、Python 3 和 GNU coreutils。在仓库根目录运行下面的命令。

```bash
bash scripts/build-local.sh --list
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan
bash scripts/build-local.sh --validate --install-deps
bash scripts/build-local.sh --install-deps
```

`--plan` 只解析输入和上游提交。`--validate` 检查补丁、配置和部分编译目标。最后一条命令执行完整构建。
`--install-deps` 会使用 sudo 和 APT 安装缺失的软件包，已安装依赖时可省略。
本地入口一次构建一个变体，每次创建独立目录。默认位置为 `~/.local/state/oneplus-kernel/`，可用 `LOCAL_BUILD_ROOT` 修改。
本地编译前请预留足够的磁盘、内存和交换空间。脚本不会自动删除 SDK、调整系统交换空间或发布 Release。

## 性能与维护

在 Actions 的 Summary 中查看源码准备、Clang 准备、配置、编译、链接、打包、缓存命中率以及内存与交换空间采样。链接阶段包含在总编译时间内。相同配置有历史记录时会显示差值。

| 仓库变量 | 默认值 | 作用 |
| --- | --- | --- |
| `KERNEL_CCACHE_SIZE` | `2G` | 单个任务的 ccache 上限 |
| `KERNEL_CCACHE_LEVEL` | `6` | ccache 压缩等级 |
| `KERNEL_CCACHE_REFRESH_BELOW` | `60` | 输入变化、可缓存调用至少 100 次且命中率低于该百分比时，允许在本周再次保存快照。设为 0 可关闭提前刷新。 |
| `KERNEL_WARM_CLANG` | `true` | 批量完整构建时为重复使用的 Clang 版本预热缓存 |
| `KERNEL_SHARE_SOURCES` | `false` | 批量构建默认共享源码 |
| `KERNEL_CACHE_PRUNE` | `false` | 清理默认分支上已有更新版本且超过三天未使用的旧 ccache 快照 |
| `KERNEL_UPDATE_PRS` | `false` | 允许维护任务为共享 SUSFS 候选补丁创建草稿 PR，仓库也需允许 Actions 创建 PR |

每周的 **Check upstream health** 检查上游提交、接口版本和集成情况。
**Review dependency updates and cache usage** 默认只预览缓存，生成 `dependency-review` 产物。
其中的 `review.md` 和 `updates.patch` 用于人工评审。候选补丁只涉及可快进且版本仍为 v2.4.0 的共享 SUSFS 快照，不改动 FinaSU 配套快照或旧版组合。合并前应独立运行上游健康检查。

本地回归测试使用 `bash scripts/tests/offline.sh` 和 `actionlint`。macOS 的依赖安装方法见 [测试说明](scripts/README.md#tests)。
