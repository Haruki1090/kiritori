import AppKit
import KiritoriCore

/// 注釈エディタの入口。件ごとに窓を 1 つ持つ。
@MainActor
final class EditorController {
    static let shared = EditorController()

    private var windows: [String: EditorWindowController] = [:]
    /// 閉じたあとも裏で続いている保存。同じ件を開き直すときは、これが終わってから読む。
    private var saving: [String: Task<Void, Never>] = [:]

    /// ライブラリの 1 件をエディタで開く。同じ件が開いていれば、その窓を前に出す。
    func open(itemID: String) {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = windows[itemID] {
            existing.show()
            return
        }
        guard let controller = EditorWindowController(itemID: itemID, offset: windows.count) else { return }
        controller.onClosed = { [weak self] id in self?.windows[id] = nil }
        windows[itemID] = controller
        controller.show()
    }

    /// 開いている窓の変更と、閉じたあとに進んでいる保存を、全部ライブラリへ渡し終わるまで待つ（アプリの終了前に呼ぶ）。
    /// 全部ディスクへ書けていれば true。
    @discardableResult
    func saveAll() async -> Bool {
        var ok = true
        for controller in Array(windows.values) where await !controller.saveIfNeeded() { ok = false }
        for task in Array(saving.values) { await task.value }
        return ok
    }

    /// 検証用。開いている全部の窓で、マウスの処理と同じ入口から四角を 1 つ描く（保存はしない）。
    func debugDrawRectangle() {
        for controller in windows.values {
            let model = controller.model
            model.setTool(.rectangle)
            model.pointerDown(CGPoint(x: 40, y: 40), mods: [], clickCount: 1)
            model.pointerDragged(CGPoint(x: 200, y: 160), mods: [])
            model.pointerUp(CGPoint(x: 200, y: 160), mods: [])
        }
    }

    /// 検証用。開いている全部の窓を、閉じるボタンと同じ経路で閉じる。
    func debugCloseAll() {
        for controller in windows.values { controller.window.performClose(nil) }
    }

    /// true の間は、窓を画面へ出し直さない（検証用）。
    static var headless = false

    /// 窓を閉じたあとの保存を登録する。
    func track(saving task: Task<Void, Never>, itemID: String) {
        saving[itemID] = task
        Task { @MainActor in
            await task.value
            if self.saving[itemID] == task { self.saving[itemID] = nil }
        }
    }
}

/// エディタの窓。キーは、メニューの無いアプリでも効くよう、ここで受ける。
@MainActor
final class EditorWindow: NSWindow {
    weak var controller: EditorWindowController?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let controller, controller.handleKeyEquivalent(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // ツールバーの部品が先頭の応答者でも、ショートカットのキーはキャンバスへ渡す
        if let canvas = controller?.canvas, firstResponder !== canvas, !(firstResponder is NSTextView) {
            canvas.keyDown(with: event)
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let itemID: String
    let record: ShotRecord
    let model: EditorModel
    let canvas: EditorCanvasView
    let toolbar: EditorToolbarView
    let window: EditorWindow
    var onClosed: ((String) -> Void)?
    private var closing = false
    /// 閉じる操作の通し番号。開き直されたら進めて、古い「保存してから閉じる」を無効にする。
    private var closeGeneration = 0

    init?(itemID: String, offset: Int, liveLayers: Bool = true) {
        guard let record = Library.shared.item(itemID), let base = Library.shared.originalImage(for: itemID) else {
            Toast.show("エディタを開けませんでした", symbol: "exclamationmark.triangle.fill")
            return nil
        }
        var document = AnnotationDocument(canvasSize: CGSize(width: base.width, height: base.height))
        if let data = Library.shared.annotationsData(for: itemID) {
            do {
                document = try AnnotationDocument.decode(data)
                document.canvasSize = CGSize(width: base.width, height: base.height)
            } catch AnnotationDocumentError.unsupportedVersion {
                // 開くと上書きして失われるので、開かない
                Toast.show("新しい版で保存された注釈なので開けません", symbol: "exclamationmark.triangle.fill")
                return nil
            } catch {
                NSLog("Kiritori: 注釈を読めないので空で開きます: \(error)")
            }
        }
        self.itemID = itemID
        self.record = record
        model = EditorModel(
            itemID: itemID, base: base, scale: record.scale, document: document, settings: Preferences.editorToolSettings)
        // 前回の保存が書けていない（メモリにしか無い）なら、編集しなくても閉じるときに保存し直す。
        if Library.shared.hasMemoryOnlyState(itemID) { model.markNeedsSave() }
        canvas = EditorCanvasView(model: model, liveLayers: liveLayers)
        toolbar = EditorToolbarView(model: model)

        let size = Self.contentSize(model: model)
        window = EditorWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()
        window.controller = self
        window.title = (record.title?.isEmpty == false ? record.title : nil) ?? "注釈"
        window.contentMinSize = NSSize(width: 760, height: 480)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = Self.makeContent(toolbar: toolbar, canvas: canvas)
        position(offset: offset)
        wire()
    }

    /// 窓の中身の大きさ。画像が等倍で収まればその大きさ＋ツールバー、画面の 85% を超えるなら収まるよう縮める。最小 760×480。
    static func contentSize(model: EditorModel, screen: NSScreen? = nil) -> NSSize {
        let r = model.displayRect
        let pt = CGSize(width: r.width / CGFloat(model.scale), height: r.height / CGFloat(model.scale))
        let visible = (screen ?? NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxWidth = visible.width * 0.85
        let maxHeight = visible.height * 0.85
        let toolbarHeight = EditorToolbarView.height
        let factor = min(1, maxWidth / max(pt.width, 1), (maxHeight - toolbarHeight) / max(pt.height, 1))
        let canvasWidth = (pt.width * factor).rounded()
        let canvasHeight = (pt.height * factor).rounded()
        return NSSize(width: max(760, canvasWidth), height: max(480, canvasHeight + toolbarHeight))
    }

    static func makeContent(toolbar: EditorToolbarView, canvas: EditorCanvasView) -> NSView {
        let content = NSView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        canvas.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(canvas)
        content.addSubview(toolbar)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: content.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: EditorToolbarView.height),
            canvas.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return content
    }

    private func position(offset: Int) {
        let screen = NSScreen.underMouse ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = window.frame
        let shift = CGFloat(offset % 8) * 24
        window.setFrameOrigin(
            NSPoint(x: visible.midX - frame.width / 2 + shift, y: visible.midY - frame.height / 2 - shift))
    }

    private func wire() {
        toolbar.onUndo = { [weak self] in self?.model.undo() }
        toolbar.onRedo = { [weak self] in self?.model.redo() }
        toolbar.onCopy = { [weak self] in self?.copyImage() }
        toolbar.onExport = { [weak self] in self?.exportImage() }
        toolbar.onDone = { [weak self] in self?.done() }
        toolbar.onZoom = { [weak self] choice in
            switch choice {
            case .fit: self?.canvas.zoomToFit()
            case .value(let z): self?.canvas.setZoom(z)
            }
        }
        toolbar.dragProvider = { [weak self] in await self?.prepareDragFile() }
        canvas.onZoomChange = { [weak self] zoom in self?.toolbar.setZoomLabel(zoom) }
        toolbar.setZoomLabel(canvas.zoom)
    }

    func show() {
        // 閉じる途中（保存待ち）に開き直されたら、閉じるのをやめる。
        closing = false
        closeGeneration += 1
        guard !EditorController.headless else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: キー

    /// ⌘ つきのキー。入力欄にいるときは、文字の編集に使うものを先に入力欄へ渡す。
    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return false }
        let shift = flags.contains(.shift)
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()

        if let field = window.firstResponder as? EditorTextView {
            switch key {
            case "c": field.copy(nil); return true
            case "x": field.cut(nil); return true
            case "v": field.paste(nil); return true
            case "a": field.selectAll(nil); return true
            case "z":
                if shift { field.undoManager?.redo() } else { field.undoManager?.undo() }
                return true
            default: break
            }
        }
        switch key {
        case "z":
            if shift { model.redo() } else { model.undo() }
        case "c": copyImage()
        case "s":
            if shift { exportImage() } else { saveNow() }
        case "w": window.performClose(nil)
        case "a": model.selectAll()
        case "d": model.duplicateSelection()
        case "]": model.bringToFront()
        case "[": model.sendToBack()
        case "=", "+": canvas.zoomIn()
        case "-": canvas.zoomOut()
        case "0": canvas.zoomToFit()
        case "1": canvas.zoomActual()
        case "\r", "\u{3}": done()
        default: return false
        }
        return true
    }

    // MARK: 出口

    private func baseName() -> String { Library.shared.exportBaseName(for: record) }

    /// 保存 1 回の結果。`ok` はディスクへ書けたか。`image` は焼き込んだ画像（注釈も切り抜きも無いときは nil）。
    struct SaveResult {
        var ok: Bool
        var image: CGImage?
    }

    /// 保存は 1 本ずつ順に進める（後から頼んだ保存が先に終わって、古い画像で上書きされないように）。
    private var saveChain: Task<SaveResult, Never>?

    /// いまの文書を保存する。JSON と焼き込んだ画像は、呼んだ時点の同じ文書から作る。
    /// 注釈も切り抜きも無ければ、原本に戻す。ディスクへ書き終わるまでを 1 回の保存とし、書けたときだけ「保存済み」にする。
    @discardableResult
    func save() -> Task<SaveResult, Never> {
        model.commitTextEdit()
        let document = model.document
        let previous = saveChain
        let task = Task { @MainActor [model, itemID] () -> SaveResult in
            _ = await previous?.value
            var json: Data?
            var rendered: CGImage?
            if !(document.items.isEmpty && document.crop == nil) {
                guard let image = await model.bakedImageAsync(document), let data = try? document.encoded() else {
                    NSLog("Kiritori: 注釈を焼き込めなかったので保存しませんでした")
                    Toast.show("注釈を保存できませんでした", symbol: "exclamationmark.triangle.fill", seconds: 3)
                    return SaveResult(ok: false, image: nil)
                }
                json = data
                rendered = image
            }
            let ok = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                Library.shared.saveAnnotations(id: itemID, json: json, rendered: rendered) { continuation.resume(returning: $0) }
            }
            if ok { model.markSaved(document) }
            return SaveResult(ok: ok, image: rendered)
        }
        saveChain = task
        // 焼き込みの途中でも、履歴やサムネイルからの受け渡しがこの保存の終わりを待てるようにする。
        Library.shared.noteSaving(itemID, Task { @MainActor in _ = await task.value })
        return task
    }

    /// 変更があれば保存して、ディスクへ書き終わるまで待つ。全部書けていれば true。
    @discardableResult
    func saveIfNeeded() async -> Bool {
        // 入力中の文字は、確定してから変更の有無を見る。
        model.commitTextEdit()
        // 進んでいる保存が終わってから見る。先に見ると、「保存を頼む → 元に戻す」の直後は
        // 変更なしに見えて、古いほうの保存だけがディスクに残ってしまう。
        _ = await saveChain?.value
        if model.isDirty { return await save().value.ok }
        return true
    }

    /// 保存（⌘S）。窓は開いたまま。
    func saveNow() {
        let task = save()
        Task { @MainActor in
            // 書けなかったときは、保存の側が知らせている。
            if await task.value.ok { Toast.show("保存しました", symbol: "checkmark.circle.fill") }
        }
    }

    func copyImage() {
        model.commitTextEdit()
        let scale = model.scale
        Task { @MainActor in
            guard let image = await model.bakedImageAsync() else {
                Toast.show("コピーできませんでした", symbol: "exclamationmark.triangle.fill")
                return
            }
            Clipboard.copy(image: image, scale: scale)
            Toast.show("コピーしました", symbol: "doc.on.clipboard.fill")
        }
    }

    /// 書き出す…：保存パネルで場所と形式（PNG／JPEG）を選ぶ。
    func exportImage() {
        model.commitTextEdit()
        let panel = NSSavePanel()
        let initial = Preferences.exportFormat
        panel.directoryURL = Preferences.exportFolder
        panel.canCreateDirectories = true
        panel.title = "書き出す"
        panel.nameFieldStringValue = "\(baseName()).\(initial.fileExtension)"
        panel.allowedContentTypes = [initial == .png ? .png : .jpeg]
        panel.allowsOtherFileTypes = false

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["PNG", "JPEG"])
        popup.selectItem(at: initial == .png ? 0 : 1)
        let label = NSTextField(labelWithString: "形式:")
        let accessory = NSStackView(views: [label, popup])
        accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        panel.accessoryView = accessory
        let formatChooser = FormatChooser(panel: panel)
        popup.target = formatChooser
        popup.action = #selector(FormatChooser.changed(_:))

        let scale = model.scale
        panel.beginSheetModal(for: window) { [weak self] response in
            _ = formatChooser  // パネルが閉じるまで生かしておく
            guard response == .OK, let url = panel.url, let self else { return }
            let format: ImageFormat = popup.indexOfSelectedItem == 1 ? .jpeg : .png
            Task { @MainActor in
                guard let image = await self.model.bakedImageAsync() else {
                    Toast.show("書き出せませんでした", symbol: "exclamationmark.triangle.fill")
                    return
                }
                let result = await Task.detached(priority: .userInitiated) { () -> Bool in
                    (try? ImageCodec.write(image, to: url, format: format, scale: scale)) != nil
                }.value
                if result {
                    Toast.show("\(url.lastPathComponent) を書き出しました", symbol: "square.and.arrow.down.fill")
                } else {
                    Toast.show("書き出せませんでした", symbol: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    /// 変更が無くなるまで保存する（保存している間に足された編集や、入力の途中の文字も含める）。全部書けたら true。
    private func saveUntilClean() async -> Bool {
        var ok = await saveIfNeeded()
        while ok && (model.textEdit != nil || model.isDirty) { ok = await saveIfNeeded() }
        return ok
    }

    /// 窓を隠して保存し、書けたら閉じる。書けなかったら窓を戻して、編集を持ったままにする。
    /// `copy` が true なら、保存した画像をクリップボードへ入れる（完了）。
    private func closeAfterSaving(copy: Bool) {
        guard !closing else { return }
        closing = true
        closeGeneration += 1
        let generation = closeGeneration
        model.commitTextEdit()
        window.orderOut(nil)
        let scale = model.scale
        let itemID = itemID
        Task { @MainActor in
            let ok = await saveUntilClean()
            if ok && copy, let image = Library.shared.image(for: itemID) {
                Clipboard.copy(image: image, scale: scale)
                Toast.show("コピーしました", symbol: "doc.on.clipboard.fill")
            }
            // 待っている間に開き直されていたら、この「閉じる」は無効（そのあとの閉じる操作が自分で保存を待つ）。
            guard closing, generation == closeGeneration else { return }
            if ok {
                window.close()
            } else {
                closing = false
                if !EditorController.headless { window.makeKeyAndOrderFront(nil) }
            }
        }
    }

    /// 完了（⌘Return）：保存 → コピー → 窓を閉じる。
    func done() {
        closeAfterSaving(copy: true)
    }

    /// 取っ手をつかんだときに呼ばれる。焼き込んだ画像を一時ファイルに書いて返す。
    private func prepareDragFile() async -> (url: URL, preview: NSImage)? {
        model.commitTextEdit()
        guard let image = await model.bakedImageAsync() else { return nil }
        let name = baseName()
        let scale = model.scale
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Kiritori-editor-drag/\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("\(name).png")
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try ImageCodec.write(image, to: url, format: .png, scale: scale)
                return true
            } catch {
                return false
            }
        }.value
        guard written else { return nil }
        let thumb = ImageCodec.scaled(image, maxPixel: Int(160 * scale))
        let preview = NSImage(cgImage: thumb, size: NSSize(width: Double(thumb.width) / scale, height: Double(thumb.height) / scale))
        return (url, preview)
    }

    // MARK: 窓

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 変更があれば黙って保存してから閉じる（原本は残り、注釈は後から直せる）。
        // 保存が書けるまで窓の中身は捨てない。見た目はすぐ消し、書けなかったときだけ戻す。
        closeAfterSaving(copy: false)
        return false
    }

    func windowWillClose(_ notification: Notification) {
        NSColorPanel.shared.orderOut(nil)
        onClosed?(itemID)
    }
}

/// 書き出しの保存パネルで、形式の選択に合わせて拡張子を直す。
@MainActor
private final class FormatChooser: NSObject {
    let panel: NSSavePanel
    init(panel: NSSavePanel) { self.panel = panel }

    @objc func changed(_ sender: NSPopUpButton) {
        let format: ImageFormat = sender.indexOfSelectedItem == 1 ? .jpeg : .png
        panel.allowedContentTypes = [format == .png ? .png : .jpeg]
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base).\(format.fileExtension)"
    }
}
