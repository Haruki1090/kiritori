import AppKit
import KiritoriCore

/// `Kiritori --probe editor-eventsim`
/// 本物と同じ窓（レイヤーつき）を画面に出さずに作り、合成した NSEvent をビューと窓のイベント処理へ流して、
/// 「イベントの座標 → 原本のピクセル → 文書」のつながりと、キーの受け口を確かめる。
@MainActor
enum EditorEventSim {
    static func run() async throws {
        let item = try await EditorProbe.addSampleToLibrary(transparent: false)
        guard let controller = EditorWindowController(itemID: item.id, offset: 0) else {
            throw EditorProbeError("エディタの窓を作れません")
        }
        let model = controller.model
        let canvas = controller.canvas
        let window = controller.window
        model.settings = .initial
        model.persistsSettings = false
        window.contentView?.layoutSubtreeIfNeeded()
        window.makeFirstResponder(canvas)

        var failures = 0
        func check(_ ok: Bool, _ name: String, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "OK" : "NG") \(name)\(detail.isEmpty ? "" : "  \(detail)")")
        }

        /// 原本ピクセルの点を、窓の座標（左下原点）に直す。
        func windowPoint(_ imagePoint: CGPoint) -> CGPoint {
            let top = canvas.viewPointTop(imagePoint)
            return canvas.convert(CGPoint(x: top.x, y: canvas.bounds.height - top.y), to: nil)
        }
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: windowPoint(p), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        /// 画面に出ていない窓は sendEvent でマウスを配らないので、窓と同じ手順（当たり判定 → そのビューへ）で配る。
        /// 押した点で当たったビューが、離すまでのイベントを受ける（本物と同じ）。
        var mouseTarget: NSView?
        func send(_ event: NSEvent) {
            if event.type == .leftMouseDown {
                mouseTarget = window.contentView?.hitTest(event.locationInWindow)
                mouseTarget?.mouseDown(with: event)
            } else if event.type == .leftMouseDragged {
                mouseTarget?.mouseDragged(with: event)
            } else if event.type == .leftMouseUp {
                mouseTarget?.mouseUp(with: event)
                mouseTarget = nil
            }
        }
        func drag(from a: CGPoint, to b: CGPoint, flags: NSEvent.ModifierFlags = []) {
            send(mouse(.leftMouseDown, a, flags: flags))
            send(mouse(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), flags: flags))
            send(mouse(.leftMouseDragged, b, flags: flags))
            send(mouse(.leftMouseUp, b, flags: flags))
        }
        let hit = window.contentView?.hitTest(windowPoint(CGPoint(x: 300, y: 200)))
        check(hit === canvas, "キャンバスの上の点は、当たり判定でキャンバスに届く", "hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil")")
        func key(_ chars: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)!
        }
        func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat) -> Bool {
            abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance && abs(a.maxX - b.maxX) <= tolerance
                && abs(a.maxY - b.maxY) <= tolerance
        }

        // 表示の倍率が 1 でないと、1 画面ピクセルが原本の何ピクセルかに当たる。その分の誤差は許す。
        let tolerance = max(1, 1 / max(canvas.viewScale, 0.0001)) + 0.5
        print("viewScale=\(canvas.viewScale) 許す誤差=\(tolerance)px  canvas=\(canvas.bounds.size)")

        // 1) キーでツールを切り替える（R = 四角）。窓の keyDown から入れる。
        window.sendEvent(key("r", code: 15))
        check(model.tool == .rectangle, "R キーで四角ツール", "tool=\(model.tool)")

        // 2) ドラッグで四角を描く。
        let before = model.document.items.count
        drag(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 700, y: 500))
        var made: CGRect?
        if let last = model.document.items.last, case .rectangle(let rect, _) = last.shape { made = rect }
        check(
            model.document.items.count == before + 1 && made.map { near($0, CGRect(x: 300, y: 200, width: 400, height: 300), tolerance) } == true,
            "ドラッグで四角ができ、位置が原本のピクセルと合う", "rect=\(made.map { "\($0)" } ?? "なし")")
        check(model.selection.count == 1, "描いた直後は選択されている")

        // 3) ⇧ で正方形。
        drag(from: CGPoint(x: 900, y: 300), to: CGPoint(x: 1100, y: 380), flags: .shift)
        var square: CGRect?
        if let last = model.document.items.last, case .rectangle(let rect, _) = last.shape { square = rect }
        check(square.map { abs($0.width - $0.height) < 0.01 && abs($0.width - 200) <= tolerance } == true, "⇧ で正方形", "rect=\(square.map { "\($0)" } ?? "なし")")

        // 4) 矢印キーで 1px、⇧ で 10px 動く。
        window.sendEvent(key("\u{F703}", code: 124))
        window.sendEvent(key("\u{F701}", code: 125, flags: .shift))
        var moved: CGRect?
        if let last = model.document.items.last, case .rectangle(let rect, _) = last.shape { moved = rect }
        var nudged = false
        if let moved, let square {
            let dx: CGFloat = moved.minX - square.minX
            let dy: CGFloat = moved.minY - square.minY
            nudged = abs(dx - 1) < 0.01 && abs(dy - 10) < 0.01
        }
        check(nudged, "→ で 1px、⇧↓ で 10px 動く", "rect=\(moved.map { "\($0)" } ?? "なし")")

        // 5) ⌫ で選択を削除、⌘Z で戻る、⇧⌘Z でやり直す（窓の performKeyEquivalent から）。
        let count = model.document.items.count
        window.sendEvent(key("\u{7F}", code: 51))
        check(model.document.items.count == count - 1, "⌫ で選択を削除")
        _ = window.performKeyEquivalent(with: key("z", code: 6, flags: .command))
        check(model.document.items.count == count, "⌘Z で戻る")
        _ = window.performKeyEquivalent(with: key("z", code: 6, flags: [.command, .shift]))
        check(model.document.items.count == count - 1, "⇧⌘Z でやり直す")

        // 6) モザイクをドラッグで作る。
        window.sendEvent(key("m", code: 46))
        drag(from: CGPoint(x: 480, y: 420), to: CGPoint(x: 940, y: 470))
        var mosaic: CGRect?
        if let last = model.document.items.last, case .pixelate(let rect, _) = last.shape { mosaic = rect }
        check(mosaic.map { near($0, CGRect(x: 480, y: 420, width: 460, height: 50), tolerance) } == true, "M キー → ドラッグでモザイク", "rect=\(mosaic.map { "\($0)" } ?? "なし")")

        // 7) 選択ツールで、四角の線の上をクリックすると選べる。ドラッグで動く。
        window.sendEvent(key("v", code: 9))
        send(mouse(.leftMouseDown, CGPoint(x: 300, y: 350)))
        send(mouse(.leftMouseUp, CGPoint(x: 300, y: 350)))
        let picked = model.selection.first.flatMap { id in model.document.items.first { $0.id == id } }
        var pickedIsRect = false
        if let picked, case .rectangle = picked.shape { pickedIsRect = true }
        check(pickedIsRect, "V キー → 四角の線の上をクリックで選択")
        // 辺の真ん中（300, 350）はハンドルなので、そこを掴むと変形になる。ハンドルから外れた線の上を掴む。
        drag(from: CGPoint(x: 300, y: 270), to: CGPoint(x: 340, y: 300))
        var dragged: CGRect?
        if let id = model.selection.first, let a = model.document.items.first(where: { $0.id == id }), case .rectangle(let rect, _) = a.shape {
            dragged = rect
        }
        check(dragged.map { near($0, CGRect(x: 340, y: 230, width: 400, height: 300), tolerance * 2) } == true, "ドラッグで動かす", "rect=\(dragged.map { "\($0)" } ?? "なし")")
        // 左の辺の真ん中のハンドルを掴むと、左の辺だけが動く（変形）。
        drag(from: CGPoint(x: 340, y: 380), to: CGPoint(x: 380, y: 420))
        var resized: CGRect?
        if let id = model.selection.first, let a = model.document.items.first(where: { $0.id == id }), case .rectangle(let rect, _) = a.shape {
            resized = rect
        }
        check(resized.map { near($0, CGRect(x: 380, y: 230, width: 360, height: 300), tolerance * 2) } == true, "ハンドルで変形", "rect=\(resized.map { "\($0)" } ?? "なし")")

        // 8) ⌘A で全選択、Esc で解除。
        _ = window.performKeyEquivalent(with: key("a", code: 0, flags: .command))
        check(model.selection.count == model.document.items.count, "⌘A で全選択", "\(model.selection.count)/\(model.document.items.count)")
        window.sendEvent(key("\u{1B}", code: 53))
        check(model.selection.isEmpty, "Esc で選択解除")

        // 9) 文字：クリックで入力欄が出て、打った文字が確定で注釈になる。
        window.sendEvent(key("t", code: 17))
        send(mouse(.leftMouseDown, CGPoint(x: 200, y: 800)))
        send(mouse(.leftMouseUp, CGPoint(x: 200, y: 800)))
        let field = window.firstResponder as? NSTextView
        check(field != nil && model.textEdit != nil, "T キー → クリックで入力欄が出て、入力先になる")
        field?.insertText("確認 ABC", replacementRange: NSRange(location: NSNotFound, length: 0))
        // 入力中は 1 文字のショートカットを効かせない（窓の keyDown は入力欄へ流れる）。
        let toolBefore = model.tool
        window.sendEvent(key("r", code: 15))
        check(model.tool == toolBefore, "文字の入力中は 1 文字のショートカットが効かない", "tool=\(model.tool)")
        model.commitTextEdit()
        var text: String?
        if let last = model.document.items.last, case .text(_, let string, _, _) = last.shape { text = string }
        check(text?.hasPrefix("確認 ABC") == true, "確定で文字の注釈になる", "string=\(text ?? "なし")")

        // 10) 切り抜き：C → ドラッグ → Return で確定。
        window.sendEvent(key("c", code: 8))
        drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 1300, y: 900))
        window.sendEvent(key("\r", code: 36))
        check(
            model.document.crop.map { near($0, CGRect(x: 100, y: 100, width: 1200, height: 800), tolerance * 2) } == true,
            "C キー → ドラッグ → Return で切り抜き", "crop=\(model.document.crop.map { "\($0)" } ?? "なし")")

        // 11) 保存の途中で編集しても、JSON と画像は「保存を頼んだ時点の同じ文書」から作られ、後の編集は変更ありのまま残る。
        let store = Library.shared.store
        let snapshot = model.document
        let saving = controller.save()
        window.sendEvent(key("r", code: 15))
        drag(from: CGPoint(x: 1000, y: 600), to: CGPoint(x: 1200, y: 760))
        check(model.document != snapshot, "保存の途中で編集が進む")
        _ = await saving.value
        await Library.shared.waitUntilSaved(item.id)
        var diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
        check(diskDocument == snapshot, "ディスクの注釈は、保存を頼んだ時点の文書")
        if let disk = ImageCodec.load(store.renderedURL(item.id)), let expected = AnnotationRenderer.render(snapshot, base: model.base) {
            let diff = EditorProbe.pixelDifference(disk, expected)
            check(diff.count == 0, "ディスクの画像も、同じ文書を焼き込んだもの", "違うピクセル \(diff.count)")
        } else {
            check(false, "ディスクの画像を読めない")
        }
        check(model.isDirty, "保存のあとに足した編集は、変更ありのまま残る")

        // 12) 続けて 2 回保存を頼んでも、後のものが残る。終了前の保存（saveAll）で全部書かれる。
        controller.save()
        window.sendEvent(key("\u{7F}", code: 51))
        let latest = model.document
        await EditorController.shared.saveAll()
        await controller.saveIfNeeded()
        await Library.shared.waitUntilSaved(item.id)
        diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
        check(diskDocument == latest && !model.isDirty, "続けて保存しても、最後の文書がディスクに残り、変更なしになる")
        check(Library.shared.item(item.id)?.hasAnnotations == true, "一覧の印も注釈ありになる")

        // 13) 書き込みに失敗したら「保存済み」にしない。ライブラリは新しいほうを持ち続け、書けるようになったら保存し直せる。
        Toast.headless = true
        let itemDir = store.renderedURL(item.id).deletingLastPathComponent()
        window.sendEvent(key("r", code: 15))
        drag(from: CGPoint(x: 200, y: 600), to: CGPoint(x: 400, y: 700))
        let unsavedDocument = model.document
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: itemDir.path)
        let failed = await controller.save().value
        check(!failed.ok && model.isDirty, "書けなかったら、変更ありのまま（保存済みにしない）")
        if let shown = Library.shared.image(for: item.id), let expected = AnnotationRenderer.render(unsavedDocument, base: model.base) {
            check(EditorProbe.pixelDifference(shown, expected).count == 0, "書けなくても、ライブラリが渡す画像は新しい文書のもの")
        } else {
            check(false, "ライブラリの画像を取れない")
        }
        check(
            (Library.shared.annotationsData(for: item.id)).flatMap { try? AnnotationDocument.decode($0) } == unsavedDocument,
            "書けなくても、開き直すと新しい文書が読める")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: itemDir.path)
        let recovered = await controller.saveIfNeeded()
        diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
        check(recovered && !model.isDirty && diskDocument == unsavedDocument && !Library.shared.hasUnsavedData, "書けるようになってから保存し直すと、ディスクに残る")

        // 14) 文字を入力している途中で終了・クローズしても、その文字が保存される。
        window.sendEvent(key("t", code: 17))
        send(mouse(.leftMouseDown, CGPoint(x: 600, y: 300)))
        send(mouse(.leftMouseUp, CGPoint(x: 600, y: 300)))
        (window.firstResponder as? NSTextView)?.insertText("入力の途中", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(model.textEdit != nil && !model.isDirty, "文字の入力中は、まだ文書に入っていない")
        let closedOK = await controller.saveIfNeeded()
        diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
        let hasText = diskDocument?.items.contains { if case .text(_, let string, _, _) = $0.shape { return string == "入力の途中" } else { return false } } ?? false
        check(closedOK && hasText, "入力の途中の文字も、確定して保存される")

        // 15) 閉じる（⌘W・閉じるボタン）：書けなかったら閉じずに編集を持ち続け、書けたら閉じる。
        EditorController.headless = true
        var closed = false
        controller.onClosed = { _ in closed = true }
        func waitUntil(_ seconds: Double, _ condition: () -> Bool) async {
            var waited = 0.0
            while !condition() && waited < seconds {
                try? await Task.sleep(nanoseconds: 50_000_000)
                waited += 0.05
            }
        }
        window.sendEvent(key("r", code: 15))
        drag(from: CGPoint(x: 1300, y: 100), to: CGPoint(x: 1500, y: 220))
        let beforeClose = model.document
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: itemDir.path)
        check(controller.windowShouldClose(window) == false, "閉じる操作は、保存が終わるまで窓の中身を捨てない")
        await waitUntil(5) { Toast.messages.filter { $0.contains("注釈を保存できませんでした") }.count >= 2 }
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(!closed && model.isDirty && model.document == beforeClose, "書けなかったら閉じず、編集を持ったままにする")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: itemDir.path)
        // 閉じる操作の途中で文字の入力を始めても、その文字まで保存してから閉じる。
        _ = controller.windowShouldClose(window)
        await waitUntil(5) { closed }
        diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
        check(closed && diskDocument == beforeClose && !Library.shared.hasUnsavedData, "書けるようになってから閉じると、保存されて閉じる")

        // 16) 保存に失敗したまま閉じられた件を開き直すと、編集しなくても保存し直す対象になる。
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: itemDir.path)
        var writeResult: Bool?
        var changed = beforeClose
        changed.items.removeLast()
        Library.shared.saveAnnotations(id: item.id, json: try? changed.encoded(), rendered: AnnotationRenderer.render(changed, base: model.base)) {
            writeResult = $0
        }
        await Library.shared.waitUntilSaved(item.id)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: itemDir.path)
        if let reopened = EditorWindowController(itemID: item.id, offset: 0) {
            reopened.model.persistsSettings = false
            check(writeResult == false && reopened.model.document == changed && reopened.model.isDirty, "開き直すと新しい文書が出て、保存し直す対象になっている")
            let resaved = await reopened.saveIfNeeded()
            diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
            check(resaved && diskDocument == changed && !Library.shared.hasUnsavedData, "編集しなくても、閉じるときの保存でディスクに書かれる")

            // 17) 閉じる → 保存の途中で開き直す → 編集して保存 → 元に戻す → もう一度閉じる。
            //     最初の「閉じる」は無効になり、2 回目が最後の文書まで保存してから閉じる。
            var closedAgain = 0
            reopened.onClosed = { _ in closedAgain += 1 }
            func drawRect(_ a: CGPoint, _ b: CGPoint) {
                reopened.model.setTool(.rectangle)
                reopened.model.pointerDown(a, mods: [], clickCount: 1)
                reopened.model.pointerDragged(b, mods: [])
                reopened.model.pointerUp(b, mods: [])
            }
            drawRect(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 260))
            let first = reopened.model.document
            _ = reopened.windowShouldClose(reopened.window)
            reopened.show()
            drawRect(CGPoint(x: 500, y: 100), CGPoint(x: 700, y: 260))
            reopened.save()
            reopened.model.undo()
            _ = reopened.windowShouldClose(reopened.window)
            await waitUntil(5) { closedAgain > 0 }
            try? await Task.sleep(nanoseconds: 300_000_000)
            await Library.shared.waitUntilSaved(item.id)
            diskDocument = try? AnnotationDocument.decode(Data(contentsOf: store.annotationsURL(item.id)))
            check(
                closedAgain == 1 && reopened.model.document == first && diskDocument == first && !reopened.model.isDirty,
                "開き直してからの閉じる操作は、最後の文書まで保存して 1 回だけ閉じる", "閉じた回数 \(closedAgain)")
        } else {
            check(false, "開き直せない")
        }

        print(failures == 0 ? "editor-eventsim: すべて OK" : "editor-eventsim: \(failures) 件 NG")
        if failures > 0 { exit(1) }
        if failures > 0 { exit(1) }
    }
}
