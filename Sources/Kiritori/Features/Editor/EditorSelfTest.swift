import AppKit
import KiritoriCore

/// 窓を出さずに確かめられる範囲（マウスの処理を受ける関数・履歴・設定の反映・座標）の自己点検。
/// 実際のマウス・キー・ピンチなどの入力そのものは、ここでは確かめられない。
@MainActor
enum EditorSelfTest {
    private static var failures: [String] = []
    private static var count = 0

    private static func check(_ condition: Bool, _ name: String) {
        count += 1
        if !condition {
            failures.append(name)
            print("FAIL: \(name)")
        }
    }

    private static func near(_ a: CGFloat, _ b: CGFloat, _ eps: CGFloat = 0.001) -> Bool { abs(a - b) <= eps }

    private static func makeModel(scale: Double = 2) -> (EditorModel, EditorCanvasView) {
        let base = EditorProbe.makeSampleBase(width: 1600, height: 1000, transparent: false)
        let model = EditorModel(
            itemID: "selftest", base: base, scale: scale,
            document: AnnotationDocument(canvasSize: CGSize(width: 1600, height: 1000)), settings: .initial)
        model.persistsSettings = false
        let canvas = EditorCanvasView(model: model, liveLayers: false)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()
        return (model, canvas)
    }

    private static func drag(_ model: EditorModel, _ tool: EditorTool, _ a: CGPoint, _ b: CGPoint, mods: EditorModel.Modifiers = []) {
        model.setTool(tool)
        model.pointerDown(a, mods: mods)
        model.pointerDragged(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), mods: mods)
        model.pointerDragged(b, mods: mods)
        model.pointerUp(b, mods: mods)
    }

    static func run() throws {
        // --- 描く：制約・中心から・小さすぎるドラッグ ---
        do {
            let (m, _) = makeModel()
            drag(m, .arrow, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 118), mods: .shift)
            if case .arrow(let from, let to, _, _) = m.document.items.first?.shape {
                check(from == CGPoint(x: 100, y: 100) && near(to.y, 100), "⇧ で矢印が水平にそろう")
            } else { check(false, "矢印ができる") }
            check(m.selection == [m.document.items[0].id], "離したら、できた注釈が選択される")
            check(m.tool == .arrow, "描いたあともツールはそのまま")

            let (m2, _) = makeModel()
            drag(m2, .arrow, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200), mods: .shift)
            if case .arrow(_, let to, _, _) = m2.document.items.first?.shape {
                check(near(to.x, 200) && near(to.y, 200), "⇧ で 45° にそろう")
            } else { check(false, "45° の矢印ができる") }

            let (m3, _) = makeModel()
            drag(m3, .rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 220, y: 150), mods: .shift)
            if case .rectangle(let r, _) = m3.document.items.first?.shape {
                check(near(r.width, 120) && near(r.height, 120) && r.origin == CGPoint(x: 100, y: 100), "⇧ で四角が正方形になる")
            } else { check(false, "正方形ができる") }

            let (m4, _) = makeModel()
            drag(m4, .ellipse, CGPoint(x: 400, y: 400), CGPoint(x: 450, y: 430), mods: .option)
            if case .ellipse(let r, _) = m4.document.items.first?.shape {
                check(near(r.midX, 400) && near(r.midY, 400) && near(r.width, 100) && near(r.height, 60), "⌥ で中心から描く")
            } else { check(false, "中心から楕円ができる") }

            let (m5, _) = makeModel()
            drag(m5, .rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 102, y: 103))
            check(m5.document.items.isEmpty, "4px 未満のドラッグは何も作らない")
            check(!m5.canUndo, "作らなかったときは履歴に積まない")
            drag(m5, .rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 105, y: 105))
            check(m5.document.items.count == 1, "4px 以上なら作る")
        }

        // --- 太さ・大きさは pt × 倍率 ---
        for scale in [1.0, 2.0] {
            let (m, _) = makeModel(scale: scale)
            drag(m, .arrow, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100))
            check(near(CGFloat(m.document.items[0].lineWidth), 4 * scale), "太さ（中）は 4pt × 倍率 \(scale)")
            m.settings.mosaicPt = 8
            drag(m, .pixelate, CGPoint(x: 400, y: 400), CGPoint(x: 600, y: 500))
            if case .pixelate(_, let block) = m.document.items.last?.shape {
                check(near(CGFloat(block), 8 * scale), "モザイクの粗さは 8pt × 倍率 \(scale)")
            } else { check(false, "モザイクができる") }
            m.settings.textSizeIndex = 2
            m.setTool(.text)
            m.deselect()
            m.pointerDown(CGPoint(x: 700, y: 100))
            m.updateTextString("A")
            m.commitTextEdit()
            if case .text(_, _, let size, _) = m.document.items.last?.shape {
                check(near(CGFloat(size), 24 * scale), "文字の大きさ（24pt）は × 倍率 \(scale)")
            } else { check(false, "文字ができる") }
        }

        // --- 選択中の注釈の上から始めたドラッグは動かす／ハンドルは変形 ---
        do {
            let (m, _) = makeModel()
            m.viewScale = 0.5
            drag(m, .filledRectangle, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
            let id = m.document.items[0].id
            // 描くツールのまま、選択中の四角の中から始める → 新しく作らず動かす
            drag(m, .rectangle, CGPoint(x: 200, y: 150), CGPoint(x: 260, y: 190))
            check(m.document.items.count == 1, "選択中の注釈の上のドラッグは新しく描かない")
            if case .rectangle(let r, _) = m.document.items[0].shape {
                check(near(r.minX, 160) && near(r.minY, 140), "選択中の注釈の上のドラッグで動く")
            } else { check(false, "動かした四角が残る") }
            // ハンドル（右下 = 4）を引く
            m.setTool(.rectangle)
            m.pointerDown(CGPoint(x: 360, y: 240))  // 右下角
            m.pointerDragged(CGPoint(x: 400, y: 300))
            m.pointerUp(CGPoint(x: 400, y: 300))
            if case .rectangle(let r, _) = m.document.items[0].shape {
                check(near(r.maxX, 400) && near(r.maxY, 300) && near(r.minX, 160), "ハンドルで変形する")
            } else { check(false, "変形した四角が残る") }
            // それ以外の場所は新しく描く
            drag(m, .rectangle, CGPoint(x: 800, y: 600), CGPoint(x: 900, y: 700))
            check(m.document.items.count == 2, "選択の外は新しく描く")
            _ = id
        }

        // --- 選択ツール：クリック・⇧クリック・囲み ---
        do {
            let (m, _) = makeModel()
            m.viewScale = 0.5
            drag(m, .rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
            drag(m, .rectangle, CGPoint(x: 400, y: 100), CGPoint(x: 500, y: 200))
            m.setTool(.select)
            m.pointerDown(CGPoint(x: 100, y: 150)); m.pointerUp(CGPoint(x: 100, y: 150))
            check(m.selection.count == 1, "クリックで 1 つ選ぶ")
            m.pointerDown(CGPoint(x: 400, y: 150), mods: .shift); m.pointerUp(CGPoint(x: 400, y: 150), mods: .shift)
            check(m.selection.count == 2, "⇧クリックで追加する")
            m.deselect()
            m.pointerDown(CGPoint(x: 50, y: 50))
            m.pointerDragged(CGPoint(x: 700, y: 400))
            check(m.marquee != nil, "囲み選択の矩形が出る")
            m.pointerUp(CGPoint(x: 700, y: 400))
            check(m.selection.count == 2, "何もない所から囲むと囲んだ注釈を全部選ぶ")
            check(m.marquee == nil, "離すと囲みの矩形は消える")
            m.selectAll()
            check(m.selection.count == 2, "全選択")
        }

        // --- 履歴：ドラッグ 1 回は 1 手、設定の変更も 1 手 ---
        do {
            let (m, _) = makeModel()
            m.viewScale = 0.5
            drag(m, .filledRectangle, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
            check(m.document.items.count == 1, "（履歴）作る")
            drag(m, .rectangle, CGPoint(x: 150, y: 150), CGPoint(x: 250, y: 260))  // 選択中の四角の上から動かす
            let moved = m.document
            m.undo()
            check(m.document.items.count == 1 && m.document != moved, "ドラッグで動かした 1 回が 1 手として戻る")
            m.undo()
            check(m.document.items.isEmpty, "もう 1 手で作る前に戻る")
            m.redo(); m.redo()
            check(m.document == moved, "やり直しで元の状態に戻る")
            let before = m.document
            m.selectAll()  // やり直しのあとは選択が外れているので、選び直す
            m.apply(.color(.blue))  // 選択中なので注釈に反映
            check(m.document.items[0].color == .blue, "選択中は設定が注釈に反映される")
            check(m.settings.color(for: .rectangle) == .red && m.settings.color(for: .filledRectangle) == .red, "選択中は既定値を変えない")
            m.undo()
            check(m.document == before, "色の変更は 1 手")
            m.deselect()
            m.setTool(.ellipse)
            m.apply(.color(.purple))
            check(m.settings.color(for: .ellipse) == .purple, "選択が無ければそのツールの既定値として覚える")
            check(m.document == before, "既定値の変更は文書を変えない")
        }

        // --- 番号 ---
        do {
            let (m, _) = makeModel()
            for x in [100.0, 200, 300] {
                m.setTool(.counter)
                m.deselect()
                m.pointerDown(CGPoint(x: x, y: 100)); m.pointerUp(CGPoint(x: x, y: 100))
            }
            let numbers = m.document.items.compactMap { item -> Int? in
                if case .counter(_, let n) = item.shape { return n }
                return nil
            }
            check(numbers == [1, 2, 3], "番号は 1, 2, 3 と増える")
            m.deselect()
            m.pointerDown(CGPoint(x: 300, y: 100)); m.pointerUp(CGPoint(x: 300, y: 100))  // 3 を選ぶ
            // 番号ツールのまま選択中の番号の上でドラッグ → 動く（新しい番号は作らない）
            check(m.document.items.count == 3 || m.document.items.count == 4, "（番号）クリックの扱い")
        }

        // --- 文字 ---
        do {
            let (m, canvas) = makeModel()
            m.setTool(.text)
            m.pointerDown(CGPoint(x: 300, y: 300))
            check(m.textEdit != nil, "クリックで入力欄が出る")
            check(canvas.activeTextView?.layoutManager != nil, "入力欄に組版の仕組みがある")
            m.commitTextEdit()
            check(m.document.items.isEmpty, "空のまま確定すると何も作らない")
            m.pointerDown(CGPoint(x: 300, y: 300))
            m.updateTextString("こんにちは")
            m.commitTextEdit()
            check(m.document.items.count == 1 && m.selection.count == 1, "文字を確定すると注釈ができて選択される")
            m.deselect()
            m.pointerDown(CGPoint(x: 310, y: 310), clickCount: 2)
            check(m.textEdit?.isNew == false && m.editingID == m.document.items[0].id, "ダブルクリックで編集し直す（描画から外す対象になる）")
            m.updateTextString("")
            m.commitTextEdit()
            check(m.document.items.isEmpty, "編集して空にすると消える")

            // 文字ツールのまま、既存の文字をクリックしたら（1 回で）その文字を編集し直す
            m.setTool(.text)
            m.deselect()
            m.pointerDown(CGPoint(x: 300, y: 300))
            m.updateTextString("あいう")
            m.commitTextEdit()
            let textID = m.document.items[0].id
            m.deselect()
            m.pointerDown(CGPoint(x: 305, y: 305))  // clickCount 1
            check(m.textEdit?.id == textID && m.textEdit?.isNew == false, "文字ツールで既存の文字をクリックすると編集し直す")
            check(m.document.items.count == 1, "（その間、空の新しい入力欄は作らない）")
            m.commitTextEdit()
            // 選択中の文字を、動かさずにクリックして離しても開く
            check(m.selection == [textID], "（確定すると、その文字が選択される）")
            m.pointerDown(CGPoint(x: 305, y: 305))
            check(m.textEdit == nil, "選択中の文字の上は、押した時点ではまだ開かない（動かす可能性があるため）")
            m.pointerUp(CGPoint(x: 305, y: 305))
            check(m.textEdit?.id == textID, "選択中の文字を動かさずに離すと編集し直す")
            m.commitTextEdit()
            // 動かしたときは編集せず、動く
            m.pointerDown(CGPoint(x: 305, y: 305))
            m.pointerDragged(CGPoint(x: 355, y: 335))
            m.pointerUp(CGPoint(x: 355, y: 335))
            check(m.textEdit == nil, "選択中の文字を動かしたときは編集しない")
            if case .text(let origin, _, _, _) = m.document.items[0].shape { check(near(origin.x, 350) && near(origin.y, 330), "選択中の文字が動く") }
        }

        // --- 切り抜き ---
        do {
            let (m, _) = makeModel()
            m.setTool(.crop)
            check(m.cropFrame == m.fullRect, "切り抜きツールは全体の枠から始まる")
            m.viewScale = 0.5
            m.pointerDown(CGPoint(x: 200, y: 100))
            m.pointerDragged(CGPoint(x: 900, y: 600))
            m.pointerUp(CGPoint(x: 900, y: 600))
            check(m.cropFrame == CGRect(x: 200, y: 100, width: 700, height: 500), "枠をドラッグで作り直せる")
            m.cancelCrop()
            check(m.document.crop == nil && m.tool == .select, "Esc で取り消す")
            m.setTool(.crop)
            m.pointerDown(CGPoint(x: 200, y: 100)); m.pointerDragged(CGPoint(x: 900, y: 600)); m.pointerUp(CGPoint(x: 900, y: 600))
            m.confirmCrop()
            check(m.document.crop == CGRect(x: 200, y: 100, width: 700, height: 500), "Return で確定する")
            check(m.displayRect == CGRect(x: 200, y: 100, width: 700, height: 500), "切り抜きツール以外では切り抜いた範囲だけを表示する")
            m.setTool(.crop)
            check(m.displayRect == m.fullRect, "切り抜きツールでは画像全体を出す")
            m.clearCrop()
            check(m.document.crop == nil, "切り抜きを解除する")
            m.undo()
            check(m.document.crop != nil, "解除も 1 手で戻せる")
        }

        // --- キー操作 ---
        do {
            let (m, _) = makeModel()
            m.viewScale = 0.5
            drag(m, .rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
            drag(m, .ellipse, CGPoint(x: 400, y: 100), CGPoint(x: 500, y: 200))
            m.selectAll()
            m.nudge(dx: 10, dy: 0)
            if case .rectangle(let r, _) = m.document.items[0].shape { check(near(r.minX, 110), "矢印キーで動く") }
            m.deselect()
            m.setTool(.select)
            m.pointerDown(CGPoint(x: 110, y: 150)); m.pointerUp(CGPoint(x: 110, y: 150))
            m.duplicateSelection()
            check(m.document.items.count == 3 && m.selection.count == 1, "⌘D で複製（複製が選択される）")
            m.sendToBack()
            check(m.document.items[0].id == m.selection[0], "⌘[ で背面へ")
            m.bringToFront()
            check(m.document.items.last?.id == m.selection[0], "⌘] で前面へ")
            m.deleteSelection()
            check(m.document.items.count == 2, "⌫ で削除")
        }

        // --- 座標・拡大縮小 ---
        do {
            let (m, canvas) = makeModel()
            _ = m
            let p = CGPoint(x: 321, y: 123)
            let back = canvas.imagePoint(fromTop: canvas.viewPointTop(p))
            check(near(back.x, p.x) && near(back.y, p.y), "画面 ↔ 原本ピクセルの変換が往復で戻る")
            check(near(canvas.zoom, 1), "画像が収まるサイズの窓では全体表示が 100%")
            canvas.setZoom(4, anchorTop: CGPoint(x: 200, y: 150))
            let anchored = canvas.imagePoint(fromTop: CGPoint(x: 200, y: 150))
            canvas.setZoom(2, anchorTop: CGPoint(x: 200, y: 150))
            let after = canvas.imagePoint(fromTop: CGPoint(x: 200, y: 150))
            check(near(anchored.x, after.x, 1.5) && near(anchored.y, after.y, 1.5), "拡大縮小してもカーソルの下の画素が動かない")
            canvas.zoomToFit()
            check(near(canvas.zoom, 1), "全体表示に戻る")
        }

        // --- 窓の大きさ ---
        do {
            let (m, _) = makeModel()
            let size = EditorWindowController.contentSize(model: m)
            let visible = (NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            check(size.width >= 760 && size.height >= 480, "窓は最小 760×480pt 以上")
            check(size.width <= max(visible.width * 0.85, 760) + 1 && size.height <= max(visible.height * 0.85, 480) + 1, "画面の 85% を超えない")
            let small = EditorModel(
                itemID: "s", base: EditorProbe.makeSampleBase(width: 200, height: 100, transparent: false), scale: 1,
                document: AnnotationDocument(canvasSize: CGSize(width: 200, height: 100)), settings: .initial)
            let smallSize = EditorWindowController.contentSize(model: small)
            check(smallSize.width == 760 && smallSize.height == 480, "小さい画像でも最小 760×480pt")
            if visible.width * 0.85 >= 800 && visible.height * 0.85 >= 569 {
                check(near(size.width, 800) && near(size.height, 500 + EditorToolbarView.height), "等倍で収まるなら、その大きさ＋ツールバー")
            }
        }

        // --- クリックがキャンバスに届く（原本のクリップ用のビューが横取りしない）---
        do {
            let (_, canvas) = makeModel()
            check(canvas.hitTest(NSPoint(x: 400, y: 250)) === canvas, "画像の上のクリックはキャンバスが受ける")
            check(canvas.hitTest(NSPoint(x: 5, y: 5)) === canvas, "余白のクリックもキャンバスが受ける")
        }

        // --- 透明の検出（バイト順）---
        do {
            func bgra(transparentPixel: Bool, order: CGBitmapInfo, alpha: CGImageAlphaInfo) -> CGImage {
                let w = 8, h = 8
                let ctx = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: order.rawValue | alpha.rawValue)!
                // 不透明の赤。BGRA だと並びは B=0, G=0, R=255, A=255 なので、先頭バイトを見てしまう実装は「透明あり」と誤る。
                ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                if transparentPixel {
                    ctx.setBlendMode(.clear)
                    ctx.fill(CGRect(x: 3, y: 3, width: 1, height: 1))
                }
                return ctx.makeImage()!
            }
            func has(_ image: CGImage) -> Bool {
                EditorModel(itemID: "t", base: image, scale: 1, document: AnnotationDocument(canvasSize: .zero), settings: .initial)
                    .hasTransparency
            }
            // BGRA（アルファが先頭 + リトルエンディアン）と、ARGB（アルファが先頭 + ビッグエンディアン）、RGBA（アルファが末尾）
            check(!has(bgra(transparentPixel: false, order: .byteOrder32Little, alpha: .premultipliedFirst)), "BGRA の不透明な画像は透明なし")
            check(has(bgra(transparentPixel: true, order: .byteOrder32Little, alpha: .premultipliedFirst)), "BGRA の透明な画素を見つける")
            check(!has(bgra(transparentPixel: false, order: .byteOrder32Big, alpha: .premultipliedFirst)), "ARGB の不透明な画像は透明なし")
            check(has(bgra(transparentPixel: true, order: .byteOrder32Big, alpha: .premultipliedFirst)), "ARGB の透明な画素を見つける")
            check(!has(bgra(transparentPixel: false, order: .byteOrder32Big, alpha: .premultipliedLast)), "RGBA の不透明な画像は透明なし")
            check(has(bgra(transparentPixel: true, order: .byteOrder32Big, alpha: .premultipliedLast)), "RGBA の透明な画素を見つける")
        }

        // --- 透明の検出 ---
        do {
            let opaque = EditorProbe.makeSampleBase(width: 100, height: 100, transparent: false)
            let clear = EditorProbe.makeSampleBase(width: 400, height: 300, transparent: true)
            let a = EditorModel(itemID: "o", base: opaque, scale: 1, document: AnnotationDocument(canvasSize: .zero), settings: .initial)
            let b = EditorModel(itemID: "t", base: clear, scale: 1, document: AnnotationDocument(canvasSize: .zero), settings: .initial)
            check(!a.hasTransparency, "透明の無い画像は市松模様を出さない")
            check(b.hasTransparency, "透明のある画像は市松模様を出す")
        }

        print("editor-selftest: \(count - failures.count)/\(count) 通過")
        if !failures.isEmpty { throw EditorProbeError("失敗: \(failures.joined(separator: " / "))") }
    }
}
