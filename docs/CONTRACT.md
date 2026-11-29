# Kiritori 実装の共通ルール

Kiritori は個人用の macOS スクリーンショットツール（メニューバー常駐）。撮る → 隅にサムネイル → 注釈・モザイク → 履歴で管理、までを 1 つのアプリで行う。配布はしない。

## 構成

```
Package.swift                 SwiftPM。言語モードは Swift 5、macOS 15 以降
Sources/KiritoriCore/         AppKit に依存しない部分（モデル・ライブラリ・注釈の描画）。swift test の対象
Sources/Kiritori/App/         起動・メニューバー・ショートカット・設定値・ライブラリの窓口
Sources/Kiritori/Capture/     撮影（ScreenCaptureKit）と範囲選択
Sources/Kiritori/Features/    機能ごとのフォルダ（Editor / QuickAccess / Pin / History / Settings）
Tests/KiritoriCoreTests/      Swift Testing（import Testing）
scripts/build.sh              Kiritori.app を組み立てて署名する
```

## 決まりごと

- 外部ライブラリは入れない。Apple のフレームワークだけを使う。
- UI は `@MainActor`。重い処理（画像の符号化・OCR・ファイル）はメインスレッドで行わない。操作への反応は 1 フレーム（16ms）以内を目安にする。
- 画面に出す文言とコードのコメントは日本語。識別子は英語。
- 見た目は macOS 標準に合わせる：システムの素材（NSVisualEffectView）・SF Symbols・アクセントカラー・ライト／ダーク両対応・標準のコントロール。独自の色や影を足すのは、標準では出せないときだけ。
- 自分のフォルダの外のファイルは変えない。足りない API があれば、自分のフォルダに `extension` で書く。それで足りなければ報告に書く。
- 設定値を足すときは、自分のフォルダで `extension Preferences` を書き、`Preferences.defaults`・`Preferences.bool(_:_:)`・`Preferences.set(_:_:)` を使う。

## 座標（注釈）

注釈の座標と大きさ（線の太さ・文字の大きさ・モザイクのブロック）は、**原本画像のピクセル**で持つ。原点は画像の左上、y は下向き。画面の倍率（Retina の 2x など）には依存させない。

## 使える窓口

| 名前 | 場所 | 内容 |
| --- | --- | --- |
| `Library.shared` | App/Library.swift | 一覧（`items`、新しい順、`@Published`）、`add`・`image(for:)`・`originalImage(for:)`・`thumbnail(for:)`・`update`・`delete`・`restoreLastDeleted`・`saveAnnotations`・`annotationsData(for:)`・`export`・`draggableFileURL(for:)`・`waitUntilSaved` |
| `ShotRecord` | KiritoriCore/Models.swift | ライブラリの 1 件。`pointSize` は画面上の大きさ |
| `LibraryStore` | KiritoriCore/LibraryStore.swift | ディスク上の形（冒頭のコメントが契約） |
| `Preferences` | App/Preferences.swift | 設定値。変わると `Preferences.didChange` が通知される |
| `Clipboard` | App/Clipboard.swift | `copy(image:scale:)`・`copy(text:)`・`image()` |
| `Toast.show(_:symbol:seconds:)` | Features/Toast.swift | 画面下の短い通知 |
| `OCRService.recognize(_:)` | Features/OCRService.swift | 画像から文字を読む（async） |
| `Snapshot.write(_:to:)` | App/Snapshot.swift | ビューを画面に出さずに PNG にする |
| `ScreenCapturer.shared.excludeFromCapture(_:)` | Capture/ScreenCapturer.swift | その窓を撮影に写さない |
| `EditorController` / `QuickAccessController` / `PinController` / `HistoryController` / `SettingsController` | Features/*/ | 各機能の入口。`.shared` と、今あるメソッドの名前・引数は変えない（足すのはよい） |

撮った直後は画像がまだディスクに無いことがある。画像は `Library.shared.image(for:)` で取り、ファイルが要るとき（書き出し・ドラッグ）は先に `await Library.shared.waitUntilSaved(id)` を待つ。

## 確かめ方

持ち主がこの Mac を使っている最中なので、**画面に窓を出す確認はしない**（アプリを普通に起動しない、`open` しない、窓を `orderFront` しない）。次の 3 つで確かめる。

1. `swift build` が通る（警告は増やしてよいが、エラーは 0）。
2. `swift test` が通る。
3. 見た目は、画面に出さない検証用の命令で PNG に書いて、自分で画像を開いて確かめる。命令は自分の機能の `…Probe.run(_:)`（`Kiritori --probe <名前> …` から呼ばれる）に足す。実行は
   `swift build && "$(swift build --show-bin-path)/Kiritori" --probe <名前> <引数>`。
   出力は `build/verify/` に置く。データは `KIRITORI_DATA_ROOT=build/verify/data` を付けて、本物のライブラリに触らない。
   窓が要るなら、`NSWindow` を作るだけにして画面には出さず、`Snapshot.write(window.contentView!, to:)` で書く。

画面に出さないと確かめられない動き（ドラッグ、ホバー、キー入力、アニメーション）は、確かめていないこととして報告に書く。
