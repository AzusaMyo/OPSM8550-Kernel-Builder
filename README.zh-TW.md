# OnePlus 驍龍核心建置器

[![Validate build pipeline](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml)
[![Check upstream health](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml)
[![Latest release](https://img.shields.io/github/v/release/AzusaMyo/OPSM8550-Kernel-Builder?include_prereleases&sort=date)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/releases)
[![License](https://img.shields.io/github/license/AzusaMyo/OPSM8550-Kernel-Builder)](LICENSE)

[English](README.md) · **繁體中文** · [日本語](README.ja.md)

本專案使用 GitHub Actions，為搭載驍龍 7 Gen 3（SM7550）、8 Gen 1（SM8450）、8 Gen 2（SM8550）與 8 Gen 3（SM8650）的部分 OnePlus 機型建置 GKI 核心，可選整合 KernelSU-Next、BakaSU、SukiSU、FinaSU 等 Root 方案，以及 SUSFS / NoMount / ZeroMount 附加元件。核心與模組原始碼在建置時從上游取得並固定至特定提交；每次建置會產生附帶裝置驗證的 AnyKernel3 刷機包、核心 `Image`、建置資訊與校驗檔。

> [!NOTE]
> 儲存庫名稱中的 SM8550 為歷史原因，目前已支援 4 個平台、15 種機型與原始碼組合。

> [!WARNING]
> 刷入自訂核心可能導致手機無法開機。建置成功**不代表**核心與你的韌體、地區版本或 ROM 模組相容。刷機前請保留可還原的原廠 `boot` 映像檔，並先閱讀[刷機前檢查](#刷機前檢查)。使用本專案的風險由你自行承擔。

> [!TIP]
> 本頁為繁體中文使用指南。更深入的技術細節位於 [docs/](docs/) 目錄中，目前僅提供英文。

## 目錄

- [快速開始](#快速開始)
- [選擇建置組態](#選擇建置組態)
- [選擇 Root 與附加元件](#選擇-root-與附加元件)
- [建置模式](#建置模式)
- [刷機前檢查](#刷機前檢查)
- [進階建置](#進階建置)
- [本機 Linux 建置](#本機-linux-建置)
- [常見問題](#常見問題)
- [已知限制](#已知限制)
- [更多文件](#更多文件)
- [參與貢獻與回報問題](#參與貢獻與回報問題)
- [致謝](#致謝)

## 快速開始

1. **Fork** 本儲存庫，並在 Fork 儲存庫的 **Actions** 頁面啟用工作流程。
2. 開啟 **Actions → Build OnePlus Kernel → Run workflow**（`build.yml`）。
3. 依下表選擇六個選項：

| 選項 | 選擇方法 |
| --- | --- |
| **Build profile** | 同時符合手機**與**已安裝的 ROM。使用 crDroid 時請選擇對應的 crDroid 組態。詳見[選擇建置組態](#選擇建置組態)。 |
| **Kernel branch** | 選擇與已安裝 ROM 一致的分支，例如 crDroid 的 `16.0` 或 `17.0`。`Auto (recommended)` 會跟隨上游推薦分支，可能**比手機上的系統更新**。`Android 16 + 17 (crDroid batch)` 會同時建置兩個版本。 |
| **Root solution** | 預設 `No root changes` 保留原始碼既有狀態（部分社群原始碼可能已內建 Root）。也可以選擇一個 Root 方案，或三合一批次建置。 |
| **Root add-ons** | 預設 `None`，相容的 Root 方案可加上 SUSFS / NoMount / ZeroMount。不支援的組合會在規劃階段報錯。 |
| **Build mode** | 初次嘗試或上游更新後，先選 `Patch/config validation only`。需要刷機包時再選 `Full build (artifact only)`。 |
| **Performance profile** | *實驗性功能。* 第一次建置請保留預設 `Stock`，之後再嘗試 [A 日常、B 遊戲、C 省電或 D 均衡](docs/tuning.md)。 |

4. 執行完成後，於執行頁面下載 `kernel-package-*` 產物（保留 14 天），再依[刷機前檢查](#刷機前檢查)操作。
5. 最簡單的刷入方式是在 Recovery 中透過 `adb sideload` 刷入：在手機上選擇 **Apply update → Apply from ADB**，再於電腦執行 `adb sideload <kernel-package>.zip`。
6. Enjoy it！

**範例：** OnePlus 11 或 12R 使用 crDroid 12（Android 16）時，選擇 `SM8550 | OnePlus 11 / 12R | crDroid` 與 `16.0`。crDroid 13（Android 17）則選擇 `17.0`。

> [!NOTE]
> crDroid 13 基於 Android 17，對應分支為 `17.0`，請勿與 Android 分支 `13.0` 混淆。

主工作流程會自動選擇推薦的 Clang，並維持嚴格的 GKI 模組檢查。只有在需要舊分支、指定編譯器、固定原始碼提交，或下方的進階效能選項時，才使用[進階建置](#進階建置)。

### 選用：實驗性效能調校

確認 `Stock` 版本能在手機上正常開機與使用後，可開啟 **Build OnePlus Kernel (Advanced / Debug)**（`build-advanced.yml`）進一步調校。除了 A–D 預設外，還提供：

| 選項 | 作用 |
| --- | --- |
| `Performance` 預設 | 開啟 MGLRU、關閉 Lazy RCU、使用 Full Clang LTO，並附帶手動套用的 15% top-app 最低使用率與 swappiness 80。 |
| 建置期覆寫 | `mglru`、`rcu_lazy`、`debug_checks`、`lto`（Full / Thin）、`optimization`（O2 / O3）與 `tcp_bbr`，會直接編譯進核心。 |
| 手動執行期設定 | `cpu_uclamp`、`swappiness`、`zram` 與 `io_scheduler`，寫入刷機包內選用的 `performance.sh`。安裝程式**永遠不會**自動執行，需自行以 Root 套用。 |

每個覆寫項預設為 `Preset`（跟隨所選預設）。選 `Stock` 則該項保留上游行為，選擇具體值則覆寫預設。

> [!TIP]
> 一次只改一個選項，並先執行 `Patch/config validation only`。請以相同分支、Root 與原始碼提交的 `Stock` 版本作為對照，實際在手機上量測後再日常使用。LTO 與 O3 最容易導致建置失敗或部分場景效能退步。各選項說明與手機端驗證方式請見 [docs/tuning.md](docs/tuning.md)（英文）。

## 選擇建置組態

工作流程僅提供經過適配的機型與原始碼組合，避免 SoC 與原始碼搭配錯誤。請**同時**符合手機與已安裝的 ROM。

| 機型 | 已安裝的 ROM | Build profile |
| --- | --- | --- |
| OnePlus Nord CE4 | crDroid | `SM7550 \| OnePlus Nord CE4 \| crDroid (recommended for crDroid)` |
| | 其他 / 開發版 | `SM7550 \| OnePlus Nord CE4 \| development` |
| OnePlus 10 Pro | OxygenOS | `SM8450 \| OnePlus 10 Pro \| OnePlus official` |
| OnePlus 10T / Ace Pro | LineageOS | `SM8450 \| OnePlus 10T / Ace Pro \| LineageOS community` |
| OnePlus 11 | OxygenOS | `SM8550 \| OnePlus 11 \| OnePlus official` |
| | LunarisOS | `SM8550 \| OnePlus 11 \| LunarisOS` |
| OnePlus 11 / 12R / Ace 3 | LineageOS | `SM8550 \| OnePlus 11 / 12R \| LineageOS (recommended)` |
| | crDroid | `SM8550 \| OnePlus 11 / 12R \| crDroid` |
| OnePlus 12R | OxygenOS | `SM8550 \| OnePlus 12R \| OnePlus official` |
| | Lunaris-AOSP | `SM8550 \| OnePlus 12R \| Lunaris-AOSP` |
| OnePlus 12R / Ace 3 | 開發版 | `SM8550 \| OnePlus 12R \| development` |
| OnePlus 12 | OxygenOS | `SM8650 \| OnePlus 12 \| OnePlus official` |
| | LineageOS | `SM8650 \| OnePlus 12 \| LineageOS (recommended)` |
| | crDroid | `SM8650 \| OnePlus 12 \| crDroid` |
| | Resurrected Remix | `SM8650 \| OnePlus 12 \| Resurrected Remix` |

OnePlus 12 使用 Resurrected Remix（Android 17）時，請選擇 **Auto (recommended)** 或 `rr-17.0`。OnePlus 11 的 RR 使用不同核心，目前沒有對應組態。

各刷機包接受的裝置 ID、各原始碼說明與分支規則詳見 [docs/devices.md](docs/devices.md)。

## 選擇 Root 與附加元件

✅ 支援 · 🧪 實驗性 · — 規劃階段拒絕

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

- **SUSFS** 用於向應用程式隱藏 Root 痕跡。**NoMount** 與 **ZeroMount** 透過 VFS 路徑重新導向取代掛載，兩者不會同時啟用。
- **請使用配套的管理器。** FinaSU 需要配套的 v2.2.2 管理器，核心驅動與管理器必須同步更新。
- 批次模式會依所選附加元件，為三個 Root 方案各產生一個變體。

固定版本、管理器配套關係、UAPI 版本與各方案細節詳見 [docs/root.md](docs/root.md)。

## 建置模式

| 模式 | 結果 |
| --- | --- |
| `Patch/config validation only` | 套用修補程式、檢查設定並編譯相關驅動。速度快，**不產生刷機包**。 |
| `Full build (artifact only)` | 預設模式。完整建置，產物保留 14 天。 |
| `Full build and publish release` | 相同的完整建置，並以不可變標籤發布 GitHub Release。發布說明會列出各版本的組態，以及相較上次對應建置的變更。 |

完整建置會保留上游／廠商與 ABI 相關的設定，並將核心版本後綴固定為原始碼提交，讓 vermagic 與 ROM 的廠商模組保持一致。詳見 [docs/packaging.md](docs/packaging.md)。

## 刷機前檢查

1. **核對建置資訊。** 解壓縮 `kernel-package-*` 產物，確認 `build-info.json` 中的機型、裝置 ID、Android 版本、原始碼分支、提交與編譯器皆正確。
2. **校驗檔案。** 在解壓縮目錄中執行 `sha256sum --check SHA256SUMS`。若從 Release 下載，請使用同一變體對應的 `SHA256SUMS-*` 檔案。
3. **保留退路。** 保留與目前 ROM 版本對應、可還原的原廠 `boot` 映像檔。
4. **刷入 ZIP。** 使用 Recovery 或核心刷寫工具刷入。安裝腳本只會替換目前作用中槽位 `boot` 分區內的核心，以下任一檢查失敗皆會在寫入前中止：
   - 裝置代號／主機板 ID 必須與組態一致；
   - 已安裝的 Android 版本與 SDK 必須與 ZIP 一致；
   - 必須能明確辨識目前作用中的 `boot_a`/`boot_b` 槽位。
5. **檢查失敗時，** 請先核對機型、系統版本與分支。切勿繞過刷機保護。

廠商與系統模組仍然來自原 ROM，刷入成功無法保證這些模組與新核心相容。安裝腳本的詳細檢查項目見 [docs/packaging.md](docs/packaging.md#installer-safety-checks)。

## 進階建置

**Build OnePlus Kernel (Advanced / Debug)**（`build-advanced.yml`）使用相同的建置、驗證與打包流程，並額外提供：

| 選項 | 用途 |
| --- | --- |
| 舊分支 | 主工作流程未列出的 Android 12–15 舊分支。 |
| Clang 覆寫 | 指定 AOSP Clang 版本。與推薦版本不一致時會發出警告，一般建議維持 **Recommended**。 |
| `source_commits` | 手動選擇單一分支，貼上[版本表](scripts/config/rom-releases.json)中的 crDroid ID（例如 `crDroid-12.14-20261120-salami`），或依序填入核心與模組的 40 位小寫 SHA，以空格分隔（適用所有機型）。留空則使用分支最新提交。[詳細說明](docs/devices.md#reproducing-a-source-pair) |
| `op12_a16_source_commits` | 僅用於 OnePlus 12 crDroid `16.0` 的舊版固定方式。兩個提交輸入欄只能填寫其中一個。 |
| `share_sources` | 批次建置時每個分支只下載一次原始碼。會增加一個前置任務，建議先比較耗時再常態啟用。 |
| ROM GKI module compatibility | 僅限 OnePlus 12 crDroid。用於解決 `rfkill.ko` 導致 Wi-Fi 無法載入的實驗性選項，會降低模組保護，且無法消除 ABI 或韌體差異。 |
| **Performance profile** | 進階版另提供 `Performance` 效能預設及 [10 個單項調整選項](docs/tuning.md)。 |

分支規則、原始碼固定與 GKI 相容模式詳見 [docs/devices.md](docs/devices.md)。

## 本機 Linux 建置

建議使用 x86-64 Ubuntu 24.04，預先安裝 Git、Bash、jq、Python 3 與 GNU coreutils。在儲存庫根目錄執行：

```bash
bash scripts/build-local.sh --list                     # 列出組態
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan                     # 只解析輸入與上游提交
bash scripts/build-local.sh --validate --install-deps  # 檢查修補程式與設定
bash scripts/build-local.sh --install-deps             # 完整建置
```

- `--install-deps` 會使用 sudo 與 APT 安裝缺少的套件，已安裝相依套件時可省略。
- 預設為無 Root 變更、嚴格 GKI 檢查的單次完整建置。可依需求設定 `INPUT_ROOT_SOLUTION`、`INPUT_ROOT_ADDONS`、`INPUT_CLANG_CHOICE` 或 `INPUT_SOURCE_COMMITS`，數值與工作流程選項相同。
- 每次執行都會在 `$LOCAL_BUILD_ROOT`（預設 `~/.local/state/oneplus-kernel/`）下建立獨立目錄。需要重複建置時請固定原始碼提交。
- 腳本會印出包含 `plan.json`、`summary.md` 的目錄，完整建置成功後還會包含已驗證的 `release-assets/`。
- 本機建置一次僅建置單一變體，不會發布 Release，也不會移除 SDK 或調整系統交換空間。請先預留足夠的磁碟、記憶體與交換空間。

## 常見問題

<details>
<summary><b>規劃階段報錯：找不到分支</b></summary>

分支選單為所有原始碼共用。例如 LineageOS 沒有 `17.0` 或 `seventeen` 分支。請維持 `Auto (recommended)`，或選擇所選原始碼中實際存在的分支。錯誤訊息會附上原始碼網址。
</details>

<details>
<summary><b>規劃階段報錯：Root 與附加元件組合無效</b></summary>

請對照 [Root 組合表](#選擇-root-與附加元件)。Official KernelSU、KowSU 與 `No root changes` 不能加上附加元件；FinaSU 不支援 ZeroMount；`NoMount only` 僅適用於 FinaSU。
</details>

<details>
<summary><b>刷機時提示裝置檢查失敗</b></summary>

ZIP 會印出 AnyKernel 讀取到的四個裝置數值。請確認你選擇的是符合手機的組態。若確實缺少你所在地區的主機板 ID，請附上這段輸出提交 Issue。切勿關閉裝置檢查。
</details>

<details>
<summary><b>刷機時提示 Android 版本或 SDK 不符</b></summary>

ZIP 只接受建置分支對應的 Android 版本。請使用與 ROM 一致的分支重新建置。在 Recovery 中請先掛載目前作用中的 system 分區，讓安裝腳本能讀取 ROM 的 `build.prop`。
</details>

<details>
<summary><b>FinaSU 管理器顯示未安裝</b></summary>

請安裝 [docs/root.md](docs/root.md#finasu) 中列出的配套 FinaSU v2.2.2 管理器，並同步更新核心與管理器。
</details>

<details>
<summary><b>OnePlus 12 crDroid 刷入後 Wi-Fi 無法使用</b></summary>

ROM 中的 `rfkill.ko` 可能被新核心拒絕載入，導致 Wi-Fi 驅動無法載入。實驗性解決方案與其取捨見 [ROM GKI module compatibility](docs/devices.md#oneplus-12-crdroid-rom-gki-module-compatibility)。
</details>

<details>
<summary><b>重試發布時提示產物與計畫不一致</b></summary>

先前產生的產物必須與本次計畫及建置器提交一致。若舊產物與新計畫衝突，請重新建置整個矩陣。
</details>

## 已知限制

- 建置成功無法證明核心適用於該機型的所有韌體、地區版本或啟動鏈。
- 社群原始碼並非 OnePlus 官方原始碼。
- 無法辨識的 ROM 分支僅支援修補／設定驗證。需要刷機包時請選擇已辨識的分支。
- 本流程只建置 GKI `Image`，不會重新建置所有廠商模組，也不會替換裝置韌體。
- NoMount 與 ZeroMount 會修改 VFS 行為，上游專案標示為實驗性。KPM 會在執行期修改核心行為，所有 SukiSU 組態皆應視為實驗性。請先在可還原的裝置上測試後再散布。
- 執行期效能參數維持上游／廠商預設值。KASAN、LTO 模式、排程器修改與編譯最佳化等選項需針對裝置進行開機、穩定性、功耗與效能測試後才會成為預設值。

## 更多文件

以下文件目前僅提供英文。

| 文件 | 內容 |
| --- | --- |
| [docs/devices.md](docs/devices.md) | 裝置 ID、各原始碼說明、Android 分支、雙版本批次建置、原始碼固定、OnePlus 12 GKI 相容模式 |
| [docs/root.md](docs/root.md) | Root 組態、管理器配套、固定版本、SUSFS / NoMount / ZeroMount 細節 |
| [docs/packaging.md](docs/packaging.md) | 建置模式、安裝檢查、產物、建置溯源與發布驗證 |
| [docs/performance.md](docs/performance.md) | ccache、交換空間、建置耗時報告與儲存庫變數 |
| [docs/maintenance.md](docs/maintenance.md) | 測試、上游健康檢查、相依更新審查與 CI 安全 |
| [scripts/README.md](scripts/README.md) | 腳本說明與測試環境 |

## 參與貢獻與回報問題

- 提交 PR 前請執行 `bash scripts/tests/offline.sh` 與 `actionlint`。macOS 的相依套件安裝方式見[測試說明](scripts/README.md#tests)。
- 上游固定版本位於 [`scripts/config/pins.json`](scripts/config/pins.json)，機型組態位於 [`scripts/config/profiles.json`](scripts/config/profiles.json)。
- 回報建置或刷機問題時，請附上工作流程執行連結、`build-info.json` 與 diagnostics 產物；刷機問題請一併附上安裝腳本的輸出。

## 致謝

本專案僅負責自動化建置，核心、驅動與工具皆來自各上游專案，包括 OnePlus 核心原始碼、[LineageOS](https://lineageos.org/)、[crDroid](https://crdroid.net/)、LunarisOS / Lunaris-AOSP 維護者、[KernelSU](https://github.com/tiann/KernelSU)、[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)、[BakaSU](https://github.com/Baka-SU/BakaSU)、[SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)、[FinaSU](https://github.com/LyraVoid/FinaSU)、[KowSU](https://github.com/KOWX712/KernelSU)、[SUSFS](https://gitlab.com/simonpunk/susfs4ksu)、[NoMount](https://github.com/maxsteeel/nomount)、ZeroMount（透過 [Super-Builders](https://github.com/troy896/Super-Builders)）、KernelPatch、[AnyKernel3](https://github.com/osm0sis/AnyKernel3) 與 [Magisk](https://github.com/topjohnwu/Magisk)。

本專案以 [MIT 授權條款](LICENSE)釋出，各上游元件遵循其各自的授權條款。
