# Hexel

**Hexel** は、名作バイナリーエディター Stirling の軽快な操作感をベースに、現代の使いやすさを備えた **Windows / macOS / Linux 対応クロスプラットフォーム バイナリーエディター**（Flutter製）です。

## 主な機能

- **高速・巨大ファイル対応**
  - ページキャッシュ（LRU）＋ Piece Table 方式により、大きなバイナリーファイルも省メモリで即座に開いて編集できます。
  - `OVR`（上書き）／`INS`（挿入）切替、変更箇所の赤文字ハイライト、Undo / Redo、安全な一時ファイル経由保存に対応。
- **日本語 IME 直接入力（UTF-8 / Shift-JIS / ASCII）**
  - 右ペイン（TEXTペイン）で OS の日本語入力（漢字変換）をそのまま使い、選択中の文字コード（UTF-8 / Shift-JIS）のバイト列として直接書き換えられます。
- **10進数アドレス表示 ＆ 可変列幅（1〜64 B/行）**
  - オフセットおよび列ヘッダーを **HEX ↔ DEC（10進数）** でワンクリック切替可能。
  - 1行あたりのバイト数を `1〜64` の範囲で自由に設定可能（`8 / 12 / 16 / 18 / 24 / 32 / 48 / 64` のプリセット搭載。18バイトのIMUセンサーフレームや24バイト固定長レコード解析に便利）。
- **右クリック「10進数表示」インスペクタ（組み込み半端ビット対応）**
  - 任意のバイトを右クリック（Mac は2本指タップ）して **Little / Big Endian × 8 / 16 / 24 / 32 / 64 bit × 符号あり / 符号なし / 浮動小数** でリアルタイムに10進数表示。
  - 下部インスペクタバーの **「前へ (-NB)」「次へ (+NB)」** で指定バイト幅ずつ連続ステップ可能。
  - **有効ビット数（1〜64bit）＆ 右シフト（`>>0〜7`）** に対応し、ADS1294（24bit）・BM1422（12/14bit）・STM IMU（14bit左詰め）などのセンサーデータもそのまま読めます。
- **高度な検索・置換（`Ctrl/Cmd+F`, `Ctrl/Cmd+H`）**
  - 16進数検索（ワイルドカード `??` 対応、例：`4D 5A ?? 00`）
  - 文字列検索（ASCII / UTF-8 / Shift-JIS、大文字小文字無視切替）
  - 単一置換・すべて置換（1回の Undo で復元可能）
- **並列バイナリ比較（Diff）**
  - 2ファイルを左右に並べて同期スクロール・差分色分け表示。
  - 「前の差分／次の差分」ボタンでループジャンプ（大量の差分がある場合は上限100箇所で高速打ち切り）。
  - ウィンドウに **2ファイルを同時ドラッグ＆ドロップ** すると自動で Diff 画面が開きます。

## ダウンロード・初回起動時のご注意

[Releases](../../releases) ページから、お使いの OS 用の ZIP ファイルをダウンロードして解凍してください。

- **Windows (`hexel-windows-x64.zip`)**
  - 解凍して `hexel.exe` を起動します。
  - 初回起動時に Windows SmartScreen（「Windows によって PC が保護されました」）が表示された場合は、**「詳細情報」→「実行」** をクリックしてください。
- **macOS (`hexel-macos.zip`)**
  - 解凍して `Hexel.app` を起動します。
  - 未署名アプリのため初回起動時に「開発元を検証できないため開けません」と表示された場合は、**「システム設定」→「プライバシーとセキュリティ」→「このまま開く」** から起動してください。
- **Linux (`hexel-linux-x64.tar.gz`)**
  - 解凍して `./hexel` を起動します（GTK3 環境が必要です）。
    ```bash
    mkdir hexel && tar -xzf hexel-linux-x64.tar.gz -C hexel
    ./hexel/hexel
    ```

## 主なショートカット

| 操作 | Windows | macOS |
| :--- | :--- | :--- |
| 保存 | `Ctrl + S` | `Cmd + S` |
| 元に戻す / やり直す | `Ctrl + Z` / `Ctrl + Y` | `Cmd + Z` / `Cmd + Shift + Z` |
| 検索 / 置換 | `Ctrl + F` / `Ctrl + H` | `Cmd + F` / `Cmd + H` |
| アドレスへジャンプ | `Ctrl + G` | `Cmd + G` |
| コピー / ペースト | `Ctrl + C` / `Ctrl + V` | `Cmd + C` / `Cmd + V` |
| Hex ↔ Text ペイン切替 | `Tab` | `Tab` |
| 上書き(OVR) ↔ 挿入(INS) | `Insert` | `Insert` |

## 開発・ビルド方法

```bash
flutter pub get
flutter test

# Windows
flutter build windows --release

# macOS
flutter build macos --release

# Linux
flutter build linux --release
```

## リリース手順（GitHub Actions 自動ビルド）

GitHub にプッシュ後、タグを打ってプッシュすると Windows / macOS 両方の ZIP が自動ビルドされ、GitHub Releases に公開されます。

```bash
git tag v0.1.0
git push origin v0.1.0
```

## ライセンス

[MIT License](LICENSE)
