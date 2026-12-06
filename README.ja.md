# ランス10 · Mac ネイティブ移植

[简体中文](README.md) | **日本語** | [English](README.en.md)

アリスソフト『ランス10』（System 4 エンジン）を、Apple Silicon でネイティブ動作する macOS アプリにする移植です。arm64 命令で動き、OpenGL ES は ANGLE を通して Metal で描画します。Wine・CrossOver・Rosetta は使いません。

エンジンは [AliceHub](https://github.com/TomorrowX6/AliceHub) に含まれる [xsystem4](https://github.com/nunuhara/xsystem4) です。このリポジトリでは、その上に macOS 用のプラットフォーム層と Swift/AppKit のシェルを加えました。中国語メニュー、プレイ中に使えるモディファイア（改造ツール）、セーブエディターが付いています。

このリポジトリには**ゲームファイルは一切含まれていません**。ゲームはご自身で正規に購入してください。ビルドと実行の際は、お手元のゲームフォルダを読み取るだけです。変更も、アプリへのコピーもしません。

> 非公式の移植です。アリスソフトとは関係ありません。

## しくみ

- xsystem4 と依存ライブラリ（SDL2、FreeType、libjpeg-turbo、libwebp、libpng、libsndfile、libvorbis、libopus、libffi、libdeflate、cglm）は、すべて公式の配布アーカイブから取得して arm64 向けに静的ビルドし、ひとつの実行ファイルにリンクします。
- OpenGL ES は ANGLE の Metal バックエンドが受け持ちます。ビルドスクリプトが、インストール済みの Chrome・Edge・Electron アプリのいずれかから arm64 版の `libEGL.dylib` と `libGLESv2.dylib`（BSD ライセンス）を取り出してアプリに入れます。
- アプリはゲームフォルダをその場で読みます。セーブ・設定・ログは `~/Library/Application Support/Rance10/` に置かれます。

## テスト環境

| 項目 | バージョン |
|---|---|
| 機種 | Apple M1 Pro（MacBook Pro 16 インチ） |
| OS | macOS 27.2.1（26B131） |
| Xcode | 27.2（27B52）、Apple clang 21.0.0、Swift 6.4.2 |
| Homebrew | cmake 4.5.1、ninja 1.13.2、bison 3.8.2、flex 2.7.3、pkgconf 3.0.11 |

**動作要件**：Apple Silicon Mac、Xcode 26 以降。ビルドとテストは上の環境でしか行っていません。それより古い macOS や Xcode でのビルド・動作は保証しません。生成されるアプリの最低 OS は macOS 14 としていますが、27.2 未満では試していません。

## テスト済みのゲーム

『ランス10』簡体字中国語版、`Version.txt` は 1.04。ほかの版（日本語版、英語版など）はテストしていません。

| ファイル | SHA-256 |
|---|---|
| `Rance10.ain` | `18dd09207ec62e1543033c4bd7801386132ab1879c82c4425d493f4bb14b9d8f` |

ハッシュが一致しなくても動かないとは限りません。その版は未テストというだけです。

## 必要なもの

- Xcode（コマンドラインツールを含む。`python3` も付属）
- Homebrew：`brew install cmake ninja bison flex pkgconf`。macOS 付属の bison は古いので、ビルドスクリプトは Homebrew 版を使います。
- ANGLE を内蔵したアプリが `/Applications` にあること：Google Chrome、Microsoft Edge、または Electron アプリ（Visual Studio Code など）。`ANGLE_LIB_DIR` に `libEGL.dylib` と `libGLESv2.dylib` のあるフォルダを指定しても構いません。一度取り出した `macos/build/angle` のコピーはその後も使い続けます。取り出し直すときは `ANGLE_RESTAGE=1` を指定してください。
- ネットワーク：初回ビルドで SDL2 2.30.9、FreeType 2.15.0、libjpeg-turbo 3.1.0、libwebp 1.3.2、libpng 1.6.47、libogg 1.3.5、libvorbis 1.3.7、opus 1.5.2、libsndfile（kichikuou 版）、libffi 3.4.6、libdeflate 1.25、cglm 0.9.2 のソースと Khronos のヘッダーをダウンロードします。配布アーカイブはハッシュで検証します。FreeType は git タグから、Khronos のヘッダーはそのメインブランチから取得します。

## ビルド

```sh
GAME_DIR="/path/to/ランス10" macos/build-app.sh
```

- `~/Applications/兰斯10.app` ができます。別の場所に置くときは `APP_OUT_DIR` を指定してください。一時ディレクトリ内で厳格な署名検証後にアトミック配置し、既存の同名アプリはロールバック用に `~/.Trash` へ移動します。
- 初回はすべての依存ライブラリをダウンロードしてビルドするので数分かかります。2 回目以降は C/ObjC ソースの変更を自動検知して必要時のみエンジンを再ビルドします（`--rebuild-native` で強制再ビルド）。
- `GAME_DIR` は `Rance10.exe` のアイコン抽出と、全回想セーブの同梱（下記）に使います。指定しなくてもビルドはできますが、アイコンは AliceHub のものになり、初回起動時にゲームフォルダを選ぶことになります。
- 全回想セーブ：ゲームフォルダに `补丁/rance10全回想存档/SaveData` があれば、進行スロットや設定を除いた 9 ファイルのみの厳格なホワイトリストで同梱し、事前バックアップ付きでメニューから取り込めます。

## 起動と設定

- 初回起動時、既定の場所（`~/Projects/Gal/Rance/Rance10_CN`）にゲームが見つからなければ、ゲームのルートフォルダ（`Rance10.ain` のある階層）を選ぶダイアログが出ます。選んだ場所は記憶されます。
- セーブ・設定・ログ：`~/Library/Application Support/Rance10/`。すべての書き込みをセーブディレクトリ内に隔離し、`tmp → fflush → fsync → rename`＋親ディレクトリ `fsync` でアトミックに保存します。
- ウィンドウ表示中ディスプレイのリフレッシュレートを判定し、120Hz ProMotion 画面では 60fps に固定（取り込んだ PC 版 `GameConfig.asd` による VSync 無効化も防止）。OP ムービーはクリック / Enter / Space / Esc で即時スキップ可能、トラックパッドの二本指スクロールも段階加算で制御します。
- メニュー（簡体字中国語）：
  - 「编辑」（編集）：標準の編集メニュー（ゲーム内入力欄への `⌘V` 貼り付け・マルチバイト文字の安全な Backspace に対応）
  - 「显示与缩放」（表示と拡大縮小）：唯一のフルスクリーン入口（`⌃⌘F`・ノッチ回避）、ウィンドウサイズ（`1920×1080`・`⌘0` 画面最大化フィット含む）、UI フォントとスクロールバー拡大、Retina 2× 文字スーパーサンプリング（既定オン、`3840×2160` 内部 FBO。メニュー／モディファイアの切替スイッチは維持、切替は再起動後反映）、無劣化スクリーンショット（`⇧⌘S`）
  - 「修改器」（モディファイア）：プレイ中のリアルタイム改造パネル（`⌘M`、最小化は `⌥⌘M` へ変更）、ロックの一括解除
  - 「存档与帮助」（セーブとヘルプ）：セーブ・周回・カードエディター（`⇧⌘E` で開閉トグル、CP/勲章/実績など 22 項目・`allStatusPer`・四国配列対応）、ZIP バックアップ、PC 版セーブ取り込み、ホワイトリスト全回想取り込み（終了時の旧メモリ書き戻し防止）、操作ガイド、電子マニュアル、エンジンログ、ゲームフォルダの再指定

## 上流との違い

最初のコミットは AliceHub `2816340` の macOS ビルド対象ファイルを無変更で取り込んだものです（上流 CI 設定を除く）。以降のコミットで上流 AliceHub を `0353203`（PR #191–#207、System 4.0–4.3 ネイティブ Windows PC セーブ対応等）まで取り込み、さらに本移植の変更を重ねています：

- `macos/` を追加：macOS プラットフォーム層、アトミックビルドスクリプト、『ランス10』の AppKit/SwiftUI シェル・改造パネル・セーブ/周回エディター
- `xsystem4/` を変更：macOS 向けビルドとマルチディスプレイ 60fps 制御、Retina 2× スーパーサンプリング、アトミックセーブと元ゲームフォルダ完全読み取り専用化、フォーカス喪失・ダイアログ時のキー解放とバックグラウンド自動フラッシュ、トラックパッド加算、日本語/中国語貼り付け・幅切り詰め、モディファイア連携など

変更をすべて見るには：`git diff $(git rev-list --max-parents=0 HEAD) HEAD`

## AI エージェント向けのメモ

プレイヤーの代わりにビルドするエージェントへ：

1. まずプレイヤーにゲームフォルダのパスを尋ねてください。ゲームファイルをリポジトリにコピーしたりコミットしたりしないでください。
2. 上の SHA-256 で版を確かめ、一致しなければ「この版は未テスト」とプレイヤーに伝えてから進めてください。
3. `GAME_DIR=… macos/build-app.sh` を実行します。`APP_OUT_DIR`（既定は `~/Applications`）にある既存の `兰斯10.app` は置き換えられるので、上書きする前にプレイヤーに確認してください。
4. エラーが出たら、まずスクリプトの出力を読んでください。エンジン本体のビルドログは `macos/build/native/` の下にあります。

## ファイル構成

| パス | 内容 |
|---|---|
| `macos/build-app.sh` | `兰斯10.app` をビルドしてインストール |
| `macos/build-native.sh`、`macos/CMakeLists.txt` | エンジンと依存ライブラリのダウンロードと静的ビルド（バージョンとハッシュは CMakeLists.txt に記載） |
| `macos/stage-angle.sh` | インストール済みアプリから arm64 の ANGLE を取り出し、Khronos ヘッダーを取得 |
| `macos/EnginePlatformMac.m`、`.h` | エンジンの macOS プラットフォーム層：ウィンドウと Retina、60 fps のペース制御、シェルとの橋渡し |
| `macos/App/` | 『ランス10』の AppKit/SwiftUI シェル：メニュー、モディファイアパネル、セーブ・カードエディター |
| `macos/install-full-saves.sh` | コマンドラインから全回想セーブをセーブフォルダに入れる（先に自動バックアップ） |
| `macos/extract_exe_icon.py` | `Rance10.exe` からアイコンを抽出 |
| `xsystem4/` | エンジン（この移植での変更を含む） |
| `cmake/`、`ios/patch-libffi.cmake`、`project/…/ic_launcher.png` | 上流のビルド補助ファイルと予備のアイコン |

## 謝辞

- [TomorrowX6/AliceHub](https://github.com/TomorrowX6/AliceHub)：この移植のベースになったマルチプラットフォームのアリスソフトエンジン集
- [nunuhara/xsystem4](https://github.com/nunuhara/xsystem4) と libsys4：System 4 エンジンのオープンソース実装
- [kichikuou/libsndfile](https://github.com/kichikuou/libsndfile)
- ANGLE（Google）、SDL2、FreeType、libjpeg-turbo、libwebp、libpng、Xiph.Org の ogg / vorbis / opus、libffi、libdeflate、cglm
- 予備フォント：花園明朝 HanaMinA、VL ゴシック（xsystem4 に同梱。ライセンスは `xsystem4/fonts/` を参照）

## ライセンス

[GPL-2.0-or-later](LICENSE)（上流と同じ）。ゲーム本体は対象外です。
