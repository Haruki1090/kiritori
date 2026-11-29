import AppKit
import KiritoriCore

/// `Kiritori --probe history-eventsim`（先に `seed-library` で件を入れておく）
/// 本物と同じ作りの窓を画面に出さずに作り、合成したキーのイベントを窓の入口（sendEvent）から流して、
/// 一覧のキー操作がライブラリまで届くことを確かめる。
@MainActor
enum HistoryEventSim {
    static func run() async throws {
        let library = Library.shared
        guard library.items.count >= 3 else {
            throw HistoryProbe.ProbeError(description: "先に seed-library で 3 件以上入れてください")
        }
        let model = HistoryModel()
        let window = HistoryController.makeWindow(model: model)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)

        var failures = 0
        func check(_ ok: Bool, _ name: String, _ detail: String = "") {
            if !ok { failures += 1 }
            print("\(ok ? "OK" : "NG") \(name)\(detail.isEmpty ? "" : "  \(detail)")")
        }
        func key(_ chars: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)!
        }
        /// ⌘ つきは performKeyEquivalent、それ以外は sendEvent（先頭の応答者 → 窓の keyDown）。本物の配られ方と同じ。
        func press(_ chars: String, code: UInt16, flags: NSEvent.ModifierFlags = []) async throws {
            let event = key(chars, code: code, flags: flags)
            if flags.contains(.command) {
                _ = window.performKeyEquivalent(with: event)
            } else {
                window.sendEvent(event)
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }

        let total = model.visible.count
        check(total == library.items.count && total >= 3, "一覧にライブラリの全件が出る", "\(total)/\(library.items.count)")
        let first = model.visible[0]
        let second = model.visible[1]

        // ⌘A
        try await press("a", code: 0, flags: .command)
        check(model.selection.count == total, "⌘A で全選択", "\(model.selection.count)/\(total)")

        // 1 件を選んで ⌘D（お気に入り）
        model.select([first.id])
        try await press("d", code: 2, flags: .command)
        check(library.item(first.id)?.favorite == !first.favorite, "⌘D でお気に入りが切り替わる")
        try await press("d", code: 2, flags: .command)
        check(library.item(first.id)?.favorite == first.favorite, "もう一度 ⌘D で戻る")

        // ⌘クリック相当で 2 件選んで ⌫
        model.click(second.id, modifiers: .command)
        check(model.selection == [first.id, second.id], "⌘クリックで 2 件選択")
        try await press("\u{7F}", code: 51)
        let store = library.store
        let trashed = [first.id, second.id].allSatisfy {
            FileManager.default.fileExists(atPath: store.root.appendingPathComponent("trash/\($0)/original.png").path)
        }
        check(library.items.count == total - 2 && model.visible.count == total - 2 && trashed, "⌫ で 2 件がゴミ箱へ移る", "残り \(library.items.count)")

        // ⌘Z で 2 件とも戻る
        try await press("z", code: 6, flags: .command)
        let back = [first.id, second.id].allSatisfy {
            library.item($0) != nil && FileManager.default.fileExists(atPath: store.originalURL($0).path)
        }
        check(library.items.count == total && model.visible.count == total && back, "⌘Z で 2 件とも戻る", "件数 \(library.items.count)")
        check(model.visible.first?.id == first.id, "戻したあとも新しい順のまま")

        // ⌘C：画像がクリップボードに載る
        // 持ち主のクリップボードを壊さないよう、中身を退避して最後に戻す。
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (NSPasteboard.general.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        model.select([first.id])
        NSPasteboard.general.clearContents()
        try await press("c", code: 8, flags: .command)
        try await Task.sleep(nanoseconds: 300_000_000)
        let types = NSPasteboard.general.types ?? []
        check(types.contains(.png) || types.contains(.tiff), "⌘C で画像がクリップボードに載る", "types=\(types.map(\.rawValue))")
        NSPasteboard.general.clearContents()
        let restored: [NSPasteboardItem] = saved.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { NSPasteboard.general.writeObjects(restored) }

        // 検索で絞ると、選択も見えている件だけになる
        model.selectAll()
        model.query = "zzqxj-no-hit"
        check(model.visible.isEmpty && model.selection.isEmpty, "当たらない語で 0 件になり、選択も外れる")
        model.query = ""
        check(model.visible.count == total, "語を消すと全件に戻る")

        // 名前の編集中は ⌫ で件が消えない
        model.select([first.id])
        model.editing = HistoryModel.EditRequest(itemID: first.id, field: .title, initial: "x")
        try await press("\u{7F}", code: 51)
        check(library.items.count == total, "名前の編集中は ⌫ で件が消えない")
        model.editing = nil

        print(failures == 0 ? "history-eventsim: すべて OK" : "history-eventsim: \(failures) 件 NG")
        if failures > 0 { exit(1) }
        if failures > 0 { exit(1) }
    }
}
