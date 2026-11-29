import AppKit
import SwiftUI

/// 履歴（ライブラリ）の画面。窓は 1 つだけで、2 回目以降の `show()` は同じ窓を前に出す。
@MainActor
final class HistoryController {
    static let shared = HistoryController()

    private var window: HistoryWindow?
    private var model: HistoryModel?

    func show() {
        let window = self.window ?? makeSharedWindow()
        // メニューバー常駐（Dock に出ない）なので、先にアプリを前面にしてから窓を出す。
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// 起動時に 1 回呼ばれる。検索用の OCR など、裏で進める仕事を始める。
    func startBackgroundWork() {
        HistoryIndexer.shared.start()
    }

    private func makeSharedWindow() -> HistoryWindow {
        let model = HistoryModel()
        let window = Self.makeWindow(model: model)
        window.center()
        window.setFrameAutosaveName("KiritoriHistoryWindow")
        self.model = model
        self.window = window
        return window
    }

    /// 窓を作る（画面には出さない）。検証用の命令も同じ作り方を使う。
    static func makeWindow(model: HistoryModel) -> HistoryWindow {
        let host = NSHostingController(rootView: HistoryView(model: model))
        host.sizingOptions = []
        let window = HistoryWindow(contentViewController: host)
        window.title = "履歴"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 680, height: 440)
        window.setContentSize(NSSize(width: 980, height: 640))
        window.keyHandler = { [weak model] event in model?.handleKey(event) ?? false }
        return window
    }
}

/// 一覧のキー操作（Return・⌘C・⌘S・⌘D・⌫・⌘Z・⌘A）を受ける窓。
///
/// 文字を入力している間（検索欄・名前・タグ・読んだ文字の選択）は一覧の操作にしない。
/// このアプリはメインメニューを持たないので、その間の ⌘C・⌘V・⌘X・⌘A・⌘Z はここで標準の動作へ回す。
final class HistoryWindow: NSWindow {
    var keyHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let text = firstResponder as? NSTextView {
            if forwardEditingShortcut(event, to: text) { return true }
            return super.performKeyEquivalent(with: event)
        }
        if keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !(firstResponder is NSTextView), keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    /// 文字入力中の ⌘ ショートカットを、標準の編集操作へ回す。回したら true。
    private func forwardEditingShortcut(_ event: NSEvent, to text: NSTextView) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard flags == .command || flags == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        let editable = text.isEditable
        switch (key, flags.contains(.shift)) {
        case ("c", false):
            // 読んだ文字を選んでいないときは、一覧の「コピー」（画像）に任せる。
            if !editable && text.selectedRange().length == 0 { return keyHandler?(event) == true }
            text.copy(nil)
        case ("x", false) where editable: text.cut(nil)
        case ("v", false) where editable: text.paste(nil)
        case ("a", false): text.selectAll(nil)
        case ("z", false) where editable: text.undoManager?.undo()
        case ("z", true) where editable: text.undoManager?.redo()
        default: return false
        }
        return true
    }
}
