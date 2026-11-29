# Kiritori

個人用の macOS スクリーンショットツール。メニューバーに常駐し、撮る → 隅にサムネイル → 注釈・モザイク → 履歴で管理、までを 1 つのアプリで行う。配布はしない。

- macOS 15 以降、Swift 6 ツールチェーン（言語モードは Swift 5）
- 外部ライブラリなし（ScreenCaptureKit・AppKit・Vision・Accelerate だけ）
- 公開されている製品ページから機能の一覧と操作の流れを観察して、白紙から書いた。他製品のコード・画像・名前は使っていない

## ビルドと起動

```sh
bash scripts/build.sh            # build/Kiritori.app を作って署名する
bash scripts/build.sh --install  # ~/Applications/Kiritori.app に置く
open ~/Applications/Kiritori.app
```

初回の撮影で「画面収録」の許可を求められる。システム設定 → プライバシーとセキュリティ → 画面収録とシステムオーディオ録音 で Kiritori をオンにして、アプリを起動し直す。

署名にはキーチェーンの Apple Development 証明書を使う（無ければ ad-hoc）。ad-hoc だとビルドし直すたびに画面収録の許可が外れる。

## ショートカット（既定）

| 操作 | キー |
| --- | --- |
| 範囲を撮影 | ⌃⇧4 |
| ウィンドウを撮影 | ⌃⇧5 |
| 全画面を撮影 | ⌃⇧3 |
| 前回と同じ範囲を撮影 | ⌃⇧6 |
| 文字を読み取る（OCR） | ⌃⇧2 |
| 履歴を開く | ⌃⇧1 |

設定 → ショートカット で変えられる。システムの ⌘⇧3／4／5 を使いたい場合は、システム設定 → キーボード → キーボードショートカット → スクリーンショット で先にシステム側を外す。

範囲選択の間：ドラッグで範囲、⇧ で正方形、⌥ で中心から、Space を押しながらで移動、Space（ドラッグしていないとき）でウィンドウ選択へ切り替え、F で全画面、Esc か右クリックで取り消し。

## できること

- **撮影**：範囲・ウィンドウ（影つき）・全画面・前回の範囲。画面を止めてから選ぶので、メニューやホバーの表示もそのまま撮れる。ルーペと寸法の表示つき
- **サムネイル**：撮った直後に画面の隅へ出る。ドラッグで他のアプリへ渡す、コピー、保存、注釈、固定表示。カーソルを載せている間は ⌘C／⌘S／⌘E／⌘P／⌘W／Esc が効く
- **固定表示**：画像を最前面に浮かべる。スクロールで拡大縮小、⌥＋スクロールで不透明度、矢印キーで移動、ロックするとクリックが下へ通る
- **注釈エディタ**：矢印（4 種）・線・四角・塗り四角・楕円・ペン・蛍光ペン・文字・番号・モザイク・ぼかし・スポットライト・切り抜き。原本は残り、注釈は後から直せる
- **履歴**：日付ごとの一覧、検索（名前・アプリ・ウィンドウ名・タグ・画像内の文字）、種類とお気に入りでの絞り込み、名前とタグの編集、削除と ⌘Z での復帰
- **OCR**：選んだ範囲の文字をクリップボードへ（日本語・英語）。履歴の画像も裏で読んで検索できるようにする
- **設定**：撮影後の動作、書き出し先と形式、ウィンドウの影、サムネイルの位置と自動で閉じる秒数、履歴を残す日数、ショートカット

### 保存のしかた

- エディタの窓を閉じる（⌘W・閉じるボタン）と、変更を黙って保存してから閉じる。完了（⌘Return）は保存してコピーしてから閉じる。入力の途中の文字も確定して保存する。
- 保存に失敗したとき（空き容量が無い、など）は画面の下に知らせが出て、窓は閉じずに編集を持ったままになる。ディスクには前の状態がそのまま残る。
- 失敗したあとも、アプリが動いている間は新しいほう（モザイクをかけたあと）をコピー・ドラッグ・固定表示・履歴の表示に使う。書けるようになってから保存し直せば、ディスクにも残る。
- アプリを終了するときは、開いているエディタの注釈を保存し、書き込みが終わるのを待ってから終わる。書けていないものが残っていれば、終了する前に確認が出る。
- 注釈の保存は「別名で全部書く → 確定の印（`annotations.commit`）→ 名前を付け替える → 印を消す」の順。注釈を全部外すときは「外す印（`annotations.remove`）→ 消す → 印を消す」の順。途中で止まっても（失敗・強制終了）、次に起動したとき、または次に保存するときに残りを済ませる。

入れていないもの：スクロールキャプチャ、画面の録画・GIF、クラウドへのアップロード、背景づけ、セルフタイマー。

### モザイクについて

モザイクは、範囲をブロックに分けて各ブロックを平均色 1 色で塗る。原本の画素は書き出した画像に残らない。ただし、粗さが細かい・文字が大きい・候補が少ない（数字だけ、など）ときは、平均色から元の文字を推測される余地がある。確実に隠したいものは塗り四角で覆う。

ライブラリには注釈前の原本（`original.png`）が残る。他人に渡すのは書き出した画像のほうにする。

## URL スキーム

```
kiritori://capture-area[?x=&y=&width=&height=&display=&action=]
kiritori://capture-window[?action=]
kiritori://capture-fullscreen[?action=]
kiritori://capture-previous-area[?action=]
kiritori://capture-text
kiritori://open-annotate[?filepath=]
kiritori://open-from-clipboard
kiritori://pin[?filepath=]
kiritori://add-quick-access-overlay?filepath=
kiritori://open-history
kiritori://restore-recently-closed
kiritori://open-settings
kiritori://cancel
```

`open-annotate?id=<id>` でライブラリの件を開ける。`action` は `copy`／`save`／`annotate`／`pin`。矩形は、その画面の左上を原点にした pt。前面のアプリを変えずに呼ぶなら `open -g "kiritori://…"`。

## データの置き場所

```
~/Library/Application Support/Kiritori/
  items/<id>/original.png      撮ったままの画像
  items/<id>/meta.json         日時・種類・アプリ名・タグ・OCR の文字など
  items/<id>/thumb.jpg         一覧用の縮小画像
  items/<id>/annotations.json  注釈（あれば）
  items/<id>/rendered.png      注釈を焼き込んだ画像（あれば）
  items/<id>/annotations.commit, annotations.remove, *.tmp.*   保存の途中だけ現れる（残っていたら次の起動で片づく）
  trash/<id>/                  削除したもの（しばらく残る）
~/Library/Logs/Kiritori/perf.log   撮影にかかった時間の記録
```

## 開発

```sh
swift build
swift test

# 画面に何も出さない確認。本物のライブラリに触らないよう、置き場所を別にして実行する。
export KIRITORI_DATA_ROOT=/tmp/kiritori-verify
BIN="$(swift build --show-bin-path)/Kiritori"
"$BIN" --probe selection-sim      # 範囲選択：ドラッグ・⇧・⌥・画面の端・ウィンドウ選択と、切り抜きの位置
"$BIN" --probe library-race       # 保存の順序、書き込みの失敗、モザイクを作れないときの扱い
"$BIN" --probe editor-selftest    # エディタのモデル（描く・動かす・変形・履歴・設定）
"$BIN" --probe editor-eventsim    # エディタに合成したマウス・キーのイベントを流す。保存の途中の編集も
"$BIN" --probe editor-roundtrip /tmp/kiritori-verify/rt.png   # 保存 → 開き直し → 焼き込みが一致するか
"$BIN" --probe seed-library 12 && "$BIN" --probe history-eventsim   # 履歴のキー操作（削除・復帰・お気に入り・コピー）
```

どの命令も、NG が 1 つでもあるか、知らない名前なら 0 以外で終わる。`--probe` の命令は `Sources/Kiritori/App/Probe.swift` と各機能の `…Probe.swift` にある。`KIRITORI_DATA_ROOT=<フォルダ>` を付けると、本物のライブラリに触らない。構成と決まりごとは `docs/CONTRACT.md`。
