# OnePlus Snapdragon カーネルビルダー

[![Validate build pipeline](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/validate.yml)
[![Check upstream health](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml/badge.svg)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/actions/workflows/upstream-health.yml)
[![Latest release](https://img.shields.io/github/v/release/AzusaMyo/OPSM8550-Kernel-Builder?include_prereleases&sort=date)](https://github.com/AzusaMyo/OPSM8550-Kernel-Builder/releases)
[![License](https://img.shields.io/github/license/AzusaMyo/OPSM8550-Kernel-Builder)](LICENSE)

[English](README.md) · [繁體中文](README.zh-TW.md) · **日本語**

Snapdragon 7 Gen 3（SM7550）、8 Gen 1（SM8450）、8 Gen 2（SM8550）、8 Gen 3（SM8650）を搭載した一部の OnePlus 端末向けに、GitHub Actions で GKI カーネルをビルドするパイプラインです。KernelSU-Next、BakaSU、SukiSU、FinaSU などの root 実装と、SUSFS / NoMount / ZeroMount アドオンを任意で組み込めます。カーネルとモジュールのソースはビルド時に上流リポジトリから取得され、正確なコミットに固定されます。各ビルドでは、端末チェック付きの AnyKernel3 ZIP、カーネル `Image`、ビルド情報、チェックサムが生成されます。

> [!NOTE]
> リポジトリ名の SM8550 は歴史的な経緯によるものです。現在は 4 つの SoC、15 の端末／ソース構成に対応しています。

> [!WARNING]
> カスタムカーネルを書き込むと、端末が起動しなくなる可能性があります。ビルドが成功しても、お使いのファームウェア、地域版、ROM モジュールとの互換性は**保証されません**。復元可能な純正 `boot` イメージを必ず保管し、先に[書き込み前の確認](#書き込み前の確認)をお読みください。本プロジェクトの利用は自己責任でお願いします。

> [!TIP]
> このページは日本語の利用ガイドです。より詳しい技術情報は [docs/](docs/) にあり、現在は英語のみです。

## 目次

- [クイックスタート](#クイックスタート)
- [ビルドプロファイルの選び方](#ビルドプロファイルの選び方)
- [root とアドオンの選び方](#root-とアドオンの選び方)
- [ビルドモード](#ビルドモード)
- [書き込み前の確認](#書き込み前の確認)
- [Advanced ワークフロー](#advanced-ワークフロー)
- [ローカルビルド](#ローカルビルド)
- [トラブルシューティング](#トラブルシューティング)
- [制限事項](#制限事項)
- [ドキュメント](#ドキュメント)
- [コントリビュートと不具合報告](#コントリビュートと不具合報告)
- [クレジット](#クレジット)

## クイックスタート

1. このリポジトリを **Fork** し、Fork 先の **Actions** タブでワークフローを有効にします。
2. **Actions → Build OnePlus Kernel → Run workflow**（`build.yml`）を開きます。
3. 次の 6 項目を選びます。

| 項目 | 選び方 |
| --- | --- |
| **Build profile** | 端末**と**インストール済みの ROM の両方に合うものを選びます。crDroid の場合は crDroid 用プロファイルを選びます。[ビルドプロファイルの選び方](#ビルドプロファイルの選び方)を参照してください。 |
| **Kernel branch** | インストール済み ROM に合うブランチを選びます（例：crDroid の `16.0` または `17.0`）。`Auto (recommended)` は上流の推奨ブランチに追従するため、**端末の ROM より新しい**場合があります。`Android 16 + 17 (crDroid batch)` は両方をビルドします。 |
| **Root solution** | 既定の `No root changes` はソースをそのまま使います（一部のコミュニティソースには root が組み込み済みです）。root 実装を 1 つ選ぶか、3 種一括ビルドを選ぶこともできます。 |
| **Root add-ons** | 既定は `None`。対応する root 実装には SUSFS / NoMount / ZeroMount を追加できます。無効な組み合わせは計画段階でエラーになります。 |
| **Build mode** | 初回や上流の更新後は、まず `Patch/config validation only` を実行してください。ZIP が必要なときは `Full build (artifact only)` を選びます。 |
| **Performance profile** | *実験的機能です。* 初回は既定の `Stock` のままにしてください。その後、[A 日常、B ゲーム、C 省電力、D バランス](docs/tuning.md) を試せます。 |

4. 実行が終わったら、実行ページから `kernel-package-*` アーティファクト（保存期間 14 日）をダウンロードし、[書き込み前の確認](#書き込み前の確認)に進みます。
5. 最も簡単な書き込み方法は、リカバリーから `adb sideload` で書き込むことです。端末で **Apply update → Apply from ADB** を選び、PC で `adb sideload <kernel-package>.zip` を実行します。
6. Enjoy it！

**例：** OnePlus 11 または 12R で crDroid 12（Android 16）を使っている場合は、`SM8550 | OnePlus 11 / 12R | crDroid` と `16.0` を選びます。crDroid 13（Android 17）なら `17.0` です。

> [!NOTE]
> crDroid 13 は Android 17 ベースで、対応するブランチは `17.0` です。Android のブランチ `13.0` と混同しないでください。

メインのワークフローは推奨の Clang を自動で選び、厳格な GKI モジュールチェックを維持します。旧ブランチ、コンパイラの指定、ソースコミットの固定、または下記の追加パフォーマンス設定が必要な場合のみ [Advanced ワークフロー](#advanced-ワークフロー)を使ってください。

### 任意：実験的なパフォーマンス調整

`Stock` ビルドが端末で正常に起動・動作することを確認したら、**Build OnePlus Kernel (Advanced / Debug)**（`build-advanced.yml`）でさらに調整できます。A〜D プリセットに加えて、次の項目があります。

| 項目 | 内容 |
| --- | --- |
| `Performance` プリセット | MGLRU 有効、Lazy RCU 無効、Full Clang LTO。手動適用の top-app 最小使用率 15% と swappiness 80 も含みます。 |
| ビルド時の個別設定 | `mglru`、`rcu_lazy`、`debug_checks`、`lto`（Full / Thin）、`optimization`（O2 / O3）、`tcp_bbr`。カーネルに直接組み込まれます。 |
| 手動のランタイム設定 | `cpu_uclamp`、`swappiness`、`zram`、`io_scheduler`。ZIP 内の任意の `performance.sh` に書き込まれます。インストーラーが実行することは**ありません**。root で自分で適用してください。 |

各個別設定の既定値は `Preset`（選んだプリセットに従う）です。`Stock` を選ぶとその項目は上流の動作のまま、具体的な値を選ぶとプリセットを上書きします。

> [!TIP]
> 一度に変更する項目は 1 つにし、まず `Patch/config validation only` を実行してください。同じブランチ、root、ソースコミットの `Stock` ビルドと比較し、端末で計測してから日常利用に移ってください。LTO と O3 は、ビルド失敗や一部の処理での性能低下を最も起こしやすい設定です。各項目の詳細と端末での確認方法は [docs/tuning.md](docs/tuning.md)（英語）を参照してください。

## ビルドプロファイルの選び方

意図的に設定された端末とソースの組み合わせのみが選択肢に表示されるため、互換性のない SoC とソースを組み合わせることはできません。端末とインストール済み ROM の**両方**に合わせて選んでください。

| 端末 | インストール済み ROM | Build profile |
| --- | --- | --- |
| OnePlus Nord CE4 | crDroid | `SM7550 \| OnePlus Nord CE4 \| crDroid (recommended for crDroid)` |
| | その他／開発版 | `SM7550 \| OnePlus Nord CE4 \| development` |
| OnePlus 10 Pro | OxygenOS | `SM8450 \| OnePlus 10 Pro \| OnePlus official` |
| OnePlus 10T / Ace Pro | LineageOS | `SM8450 \| OnePlus 10T / Ace Pro \| LineageOS community` |
| OnePlus 11 | OxygenOS | `SM8550 \| OnePlus 11 \| OnePlus official` |
| | LunarisOS | `SM8550 \| OnePlus 11 \| LunarisOS` |
| OnePlus 11 / 12R / Ace 3 | LineageOS | `SM8550 \| OnePlus 11 / 12R \| LineageOS (recommended)` |
| | crDroid | `SM8550 \| OnePlus 11 / 12R \| crDroid` |
| OnePlus 12R | OxygenOS | `SM8550 \| OnePlus 12R \| OnePlus official` |
| | Lunaris-AOSP | `SM8550 \| OnePlus 12R \| Lunaris-AOSP` |
| OnePlus 12R / Ace 3 | 開発版 | `SM8550 \| OnePlus 12R \| development` |
| OnePlus 12 | OxygenOS | `SM8650 \| OnePlus 12 \| OnePlus official` |
| | LineageOS | `SM8650 \| OnePlus 12 \| LineageOS (recommended)` |
| | crDroid | `SM8650 \| OnePlus 12 \| crDroid` |
| | Resurrected Remix | `SM8650 \| OnePlus 12 \| Resurrected Remix` |

OnePlus 12 で Resurrected Remix（Android 17）を使う場合は、**Auto (recommended)** または `rr-17.0` を選びます。OnePlus 11 の RR は別のカーネルを使用しており、対応するビルド構成はまだありません。

各 ZIP が受け付ける端末 ID、ソースごとの注意点、ブランチのルールは [docs/devices.md](docs/devices.md) を参照してください。

## root とアドオンの選び方

✅ 対応 · 🧪 実験的 · — 計画段階で拒否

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

- **SUSFS** はアプリから root の痕跡を隠します。**NoMount** と **ZeroMount** はマウントの代わりに VFS パスをリダイレクトする仕組みで、両者を同時に有効にすることはありません。
- **対応するマネージャーアプリを使ってください。** FinaSU には対応する v2.2.2 マネージャーが必要です。カーネルとマネージャーは同時に更新してください。
- 一括ビルドでは、選んだアドオンを付けて 3 つの root 実装ごとに 1 つずつビルドします。

固定リビジョン、マネージャーとの対応、UAPI バージョン、root 実装ごとの詳細は [docs/root.md](docs/root.md) を参照してください。

## ビルドモード

| モード | 結果 |
| --- | --- |
| `Patch/config validation only` | パッチ適用、設定の検証、関連ドライバのコンパイルのみ行います。高速ですが **ZIP は生成されません**。 |
| `Full build (artifact only)` | 既定のモード。フルビルドを行い、14 日間保存されるアーティファクトとしてアップロードします。 |
| `Full build and publish release` | 同じ検証済みビルドを行い、変更不可のタグで GitHub Release として公開します。リリースノートには構成表と、前回の同一構成ビルドからの変更点が記載されます。 |

フルビルドでは、上流／ベンダーの ABI に関わる設定を維持し、カーネルのリリース接尾辞をソースコミットに固定します。これにより vermagic が ROM のベンダーモジュールと一致します。詳細は [docs/packaging.md](docs/packaging.md) を参照してください。

## 書き込み前の確認

1. **ビルド情報を確認する。** `kernel-package-*` を展開し、`build-info.json` の端末、端末 ID、Android バージョン、ソースブランチ、コミット、コンパイラが正しいことを確認します。
2. **チェックサムを検証する。** 展開したフォルダで `sha256sum --check SHA256SUMS` を実行します。Release からダウンロードした場合は、同じバリアントの `SHA256SUMS-*` を使います。
3. **戻れる手段を用意する。** 現在の ROM バージョンに対応した、復元可能な純正 `boot` イメージを保管しておきます。
4. **ZIP を書き込む。** リカバリーやカーネル書き込みツールで書き込みます。インストーラーはアクティブスロットの `boot` パーティション内のカーネルだけを置き換え、次のいずれかのチェックに失敗すると書き込み前に中止します。
   - 端末のコードネーム／ボード ID がプロファイルと一致すること
   - インストール済みの Android バージョンと SDK が ZIP と一致すること
   - アクティブな `boot_a`/`boot_b` スロットを一意に特定できること
5. **チェックに失敗した場合は、** プロファイル、ROM のバージョン、ブランチを確認してください。端末チェックやバージョンチェックを回避しないでください。

ベンダーモジュールとシステムモジュールは引き続き ROM のものが使われます。書き込みに成功しても、それらが新しいカーネルと互換性があることは保証されません。インストーラーが行うチェックの詳細は [docs/packaging.md](docs/packaging.md#installer-safety-checks) を参照してください。

## Advanced ワークフロー

**Build OnePlus Kernel (Advanced / Debug)**（`build-advanced.yml`）は同じビルド・検証・パッケージングの流れを使い、さらに次のオプションを提供します。

| オプション | 用途 |
| --- | --- |
| 旧ブランチ | メインのワークフローに表示されない Android 12〜15 の旧ブランチ。 |
| Clang の指定 | 特定の AOSP Clang を選びます。推奨と異なる場合は警告が表示されます。通常は **Recommended** のままにしてください。 |
| `source_commits` | ブランチを 1 つ指定し、[一覧](scripts/config/rom-releases.json)の crDroid ID（例 `crDroid-12.14-20261120-salami`）か、カーネルとモジュールの 40 桁の小文字 SHA を空白区切りで入力します（SHA は全プロファイル対応）。空欄の場合はブランチの最新コミットを使います。[詳細](docs/devices.md#reproducing-a-source-pair) |
| `op12_a16_source_commits` | OnePlus 12 crDroid `16.0` 専用の旧形式の固定入力。2 つのコミット入力欄のうち、片方のみ入力してください。 |
| `share_sources` | 複数 root の一括ビルドで、ブランチごとにソースを 1 回だけ取得します。準備ジョブが 1 つ増えるため、常用する前に所要時間を比較してください。 |
| ROM GKI module compatibility | OnePlus 12 crDroid 専用。`rfkill.ko` が原因で Wi-Fi が読み込まれない問題への実験的な回避策です。モジュール保護が弱まり、ABI やファームウェアの差異は解消されません。 |
| **Performance profile** | Advanced では `Performance` プリセットと [10 項目の個別設定](docs/tuning.md) も利用できます。 |

ブランチのルール、ソースの固定、GKI 互換モードについては [docs/devices.md](docs/devices.md) を参照してください。

## ローカルビルド

x86-64 の Ubuntu 24.04 に Git、Bash、jq、Python 3、GNU coreutils を用意し、リポジトリのルートで実行します。

```bash
bash scripts/build-local.sh --list                     # プロファイル一覧
export INPUT_BUILD_PROFILE='SM8550 | OnePlus 11 / 12R | crDroid'
export INPUT_KERNEL_BRANCH='16.0'
bash scripts/build-local.sh --plan                     # 入力と上流コミットの解決のみ
bash scripts/build-local.sh --validate --install-deps  # パッチと設定の検証
bash scripts/build-local.sh --install-deps             # フルビルド
```

- `--install-deps` は sudo と APT で不足しているパッケージをインストールします。依存関係がそろっていれば省略できます。
- 既定は root 変更なし、厳格な GKI チェックでの単一フルビルドです。必要に応じて `INPUT_ROOT_SOLUTION`、`INPUT_ROOT_ADDONS`、`INPUT_CLANG_CHOICE`、`INPUT_SOURCE_COMMITS` にワークフローと同じ値を設定してください。
- 実行ごとに `$LOCAL_BUILD_ROOT`（既定は `~/.local/state/oneplus-kernel/`）の下に新しいディレクトリが作られます。同じビルドを繰り返す場合はソースコミットを固定してください。
- スクリプトは `plan.json` と `summary.md` を含むディレクトリを表示します。フルビルドが成功した場合は、検証済みの `release-assets/` も含まれます。
- ローカルビルドは一度に 1 バリアントのみをビルドし、Release の公開、SDK の削除、システムのスワップ設定の変更は行いません。十分なディスク、メモリ、スワップを確保してください。

## トラブルシューティング

<details>
<summary><b>計画段階でブランチが見つからないエラーになる</b></summary>

ブランチのメニューは全ソースで共通です。たとえば LineageOS には `17.0` や `seventeen` ブランチはありません。`Auto (recommended)` のままにするか、選んだソースに実在するブランチを選んでください。エラーメッセージにはソースの URL が表示されます。
</details>

<details>
<summary><b>計画段階で root とアドオンの組み合わせが無効になる</b></summary>

[root の組み合わせ表](#root-とアドオンの選び方)を確認してください。Official KernelSU、KowSU、`No root changes` にはアドオンを付けられません。FinaSU は ZeroMount に対応していません。`NoMount only` は FinaSU 専用です。
</details>

<details>
<summary><b>書き込み時に端末チェックで中止される</b></summary>

ZIP は AnyKernel が取得した 4 つの端末情報を表示します。お使いの端末に合ったプロファイルを選んだか確認してください。お住まいの地域のボード ID が本当に含まれていない場合は、その出力を添えて Issue を作成してください。端末チェックは無効にしないでください。
</details>

<details>
<summary><b>書き込み時に Android バージョン／SDK の不一致で中止される</b></summary>

ZIP はビルドしたブランチの Android バージョンのみを受け付けます。ROM に合うブランチで再ビルドしてください。リカバリーでは、インストーラーが ROM の `build.prop` を読めるよう、アクティブな system パーティションをマウントしてから再試行してください。
</details>

<details>
<summary><b>FinaSU マネージャーが「未インストール」と表示する</b></summary>

[docs/root.md](docs/root.md#finasu) に記載されている対応の FinaSU v2.2.2 マネージャーをインストールし、カーネルとマネージャーを同時に更新してください。
</details>

<details>
<summary><b>OnePlus 12 crDroid で書き込み後に Wi-Fi が使えない</b></summary>

ROM の `rfkill.ko` が新しいカーネルに拒否され、Wi-Fi ドライバが読み込まれないことがあります。実験的な回避策とそのリスクは [ROM GKI module compatibility](docs/devices.md#oneplus-12-crdroid-rom-gki-module-compatibility) を参照してください。
</details>

<details>
<summary><b>リリースの再試行時にパッケージが計画と一致しないエラーになる</b></summary>

以前に生成されたパッケージは、今回の計画およびビルダーのコミットと一致している必要があります。古いパッケージが新しい計画と競合する場合は、マトリックス全体を再ビルドしてください。
</details>

## 制限事項

- ビルドが成功しても、対象端末のすべてのファームウェア、地域版、ブートスタックで安全とは限りません。
- コミュニティソースは OnePlus 公式のソースではありません。
- 認識されない ROM ブランチは、パッチ／設定の検証のみに対応します。書き込み用 ZIP が必要な場合は、認識されるブランチを選んでください。
- このパイプラインがビルドするのは GKI の `Image` のみで、すべてのベンダーモジュールの再ビルドや、端末固有のファームウェアの置き換えは行いません。
- NoMount と ZeroMount は VFS の動作を変更し、上流プロジェクトでも実験的とされています。KPM は実行時にカーネルの動作を書き換えるため、SukiSU のプリセットはすべて実験的として扱ってください。配布する前に、復旧可能な端末でテストしてください。
- 実行時の性能チューニングは上流／ベンダーの既定値のままです。KASAN、LTO モード、スケジューラの変更、コンパイラ最適化などは、端末ごとの起動・安定性・消費電力・ベンチマークのテストを経てから既定値になります。

## ドキュメント

以下のドキュメントは現在英語のみです。

| ドキュメント | 内容 |
| --- | --- |
| [docs/devices.md](docs/devices.md) | 端末 ID、ソースごとの注意点、Android ブランチ、2 バージョン一括ビルド、ソースの固定、OnePlus 12 の GKI 互換モード |
| [docs/root.md](docs/root.md) | root プリセット、マネージャーとの対応、固定リビジョン、SUSFS / NoMount / ZeroMount の詳細 |
| [docs/packaging.md](docs/packaging.md) | ビルドモード、インストーラーのチェック、成果物、来歴情報、リリース検証 |
| [docs/performance.md](docs/performance.md) | ccache、スワップ、ビルド時間のレポート、リポジトリ変数 |
| [docs/maintenance.md](docs/maintenance.md) | テスト、上流ヘルスチェック、依存関係の更新レビュー、CI のセキュリティ |
| [scripts/README.md](scripts/README.md) | スクリプトの説明とテスト環境 |

## コントリビュートと不具合報告

- プルリクエストを送る前に `bash scripts/tests/offline.sh` と `actionlint` を実行してください。macOS での依存関係のインストール方法は[テストの説明](scripts/README.md#tests)を参照してください。
- 上流の固定リビジョンは [`scripts/config/pins.json`](scripts/config/pins.json)、端末プロファイルは [`scripts/config/profiles.json`](scripts/config/profiles.json) にあります。
- ビルドや書き込みの問題を報告するときは、ワークフロー実行の URL、`build-info.json`、diagnostics アーティファクトを添えてください。書き込みの問題では、インストーラーの出力も添えてください。

## クレジット

本プロジェクトはビルドの自動化のみを担当しています。カーネル、ドライバ、ツールは各上流プロジェクトによるものです。主なものは OnePlus のカーネルソース、[LineageOS](https://lineageos.org/)、[crDroid](https://crdroid.net/)、LunarisOS / Lunaris-AOSP のメンテナー、[KernelSU](https://github.com/tiann/KernelSU)、[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)、[BakaSU](https://github.com/Baka-SU/BakaSU)、[SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)、[FinaSU](https://github.com/LyraVoid/FinaSU)、[KowSU](https://github.com/KOWX712/KernelSU)、[SUSFS](https://gitlab.com/simonpunk/susfs4ksu)、[NoMount](https://github.com/maxsteeel/nomount)、ZeroMount（[Super-Builders](https://github.com/troy896/Super-Builders) 経由）、KernelPatch、[AnyKernel3](https://github.com/osm0sis/AnyKernel3)、[Magisk](https://github.com/topjohnwu/Magisk) です。

本プロジェクトは [MIT ライセンス](LICENSE)で公開されています。上流のコンポーネントにはそれぞれのライセンスが適用されます。
