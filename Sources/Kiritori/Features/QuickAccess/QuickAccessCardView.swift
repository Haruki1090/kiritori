import AppKit
import KiritoriCore

/// カードを載せるパネル。前面のアプリを奪わないが、キーは受け取れる（⌘C などのため）。
final class QuickAccessPanel: NSPanel {
    /// キーが来たら呼ぶ。処理したら true。
    var keyHandler: ((NSEvent) -> Bool)?

    // キーウィンドウにはしない。前面のアプリの入力先を奪わないため。
    // ⌘C などは QuickAccessController が一時的なショートカットとして受ける。
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // 処理しないキーは、ビープ音を鳴らさずに捨てる。
        _ = keyHandler?(event)
    }
}

/// 暗い画像の上に重ねる小さな操作ボタン（丸ボタンと「コピー」「保存」）。
/// 画像の上に出るので、ライト／ダークに関わらず同じ暗い半透明＋白の文字にする。
@MainActor
final class HUDButton: NSView {
    var onPress: (() -> Void)?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let symbolName: String?
    private let title: String?
    private var checkWork: DispatchWorkItem?

    /// 丸ボタン。
    init(symbol: String, label: String) {
        symbolName = symbol
        title = nil
        super.init(frame: .zero)
        setUp(label: label)
    }

    /// 文字のボタン。
    init(title: String, symbol: String?) {
        self.title = title
        symbolName = symbol
        super.init(frame: .zero)
        setUp(label: title)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setUp(label: String) {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.borderWidth = 0.5
        iconView.contentTintColor = .white
        iconView.imageScaling = .scaleProportionallyDown
        if let symbolName {
            setSymbol(symbolName)
        }
        addSubview(iconView)
        if let title {
            titleLabel.stringValue = title
            titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
            titleLabel.textColor = .white
            titleLabel.alignment = .center
            addSubview(titleLabel)
        }
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    private func setSymbol(_ name: String) {
        let config = NSImage.SymbolConfiguration(pointSize: title == nil ? 10 : 11, weight: .bold)
        iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        if title == nil {
            iconView.frame = bounds.insetBy(dx: 4, dy: 4)
            titleLabel.frame = .zero
        } else {
            titleLabel.sizeToFit()
            let h = titleLabel.frame.height
            titleLabel.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
            iconView.frame = bounds.insetBy(dx: 4, dy: 4)
        }
    }

    /// 「コピーしました」の合図。タイトルの代わりにチェックを 0.8 秒出す。
    func flashCheck() {
        checkWork?.cancel()
        titleLabel.isHidden = true
        iconView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.titleLabel.isHidden = false
            self.iconView.image = nil
            if let name = self.symbolName, self.title == nil { self.setSymbol(name) }
        }
        checkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    // クリックは自分で受ける（中の画像・ラベルには渡さない）。
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.7
        // ボタンの上で離したときだけ押したことにする。
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            inside = bounds.contains(convert(next.locationInWindow, from: nil))
            alphaValue = inside ? 0.7 : 1
            if next.type == .leftMouseUp { break }
        }
        alphaValue = 1
        if inside { onPress?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}

/// スワイプの進み具合。
enum CardSwipePhase {
    case changed, ended
}

/// サムネイル 1 枚の見た目。角丸 10pt の中に、画像・暗くする膜・操作ボタンを重ねる。
/// 影は窓（パネル）の標準の影に任せる。
@MainActor
final class QuickAccessCardView: NSView, NSDraggingSource {
    enum Action { case copy, save, annotate, pin, close }

    static let maxSize = CGSize(width: 220, height: 150)
    static let minSize = CGSize(width: 120, height: 80)
    static let cornerRadius: CGFloat = 10

    /// 画像の大きさ（pt）から、カードの大きさを決める。最大に収め、最小より小さくはしない。
    static func cardSize(forPointSize size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return minSize }
        let ratio = min(maxSize.width / size.width, maxSize.height / size.height, 1)
        let w = (size.width * ratio).rounded()
        let h = (size.height * ratio).rounded()
        return CGSize(width: max(w, minSize.width), height: max(h, minSize.height))
    }

    let itemID: String
    let pixelSize: (width: Int, height: Int)
    var onAction: ((Action) -> Void)?
    var onHover: ((Bool) -> Void)?
    var onSwipe: ((CardSwipePhase, CGFloat) -> Void)?
    /// ドラッグの結果。落とせたら true。
    var onDragEnded: ((Bool) -> Void)?
    /// スワイプで閉じる方向（-1 なら左、1 なら右）。
    var swipeDirection: CGFloat = -1

    private(set) var isHovering = false

    private let imageView = PassthroughView()
    private let dimView = PassthroughView()
    private let controls = PassthroughView()
    // 操作ボタンは、初めて見せるときに作る（SF Symbols の読み込みが重く、present を待たせないため）。
    private var copyButton: HUDButton!
    private var saveButton: HUDButton!
    private var closeButton: HUDButton!
    private var pinButton: HUDButton!
    private var editButton: HUDButton!
    private let sizeLabel = NSTextField(labelWithString: "")
    private var controlsBuilt = false
    private let image: CGImage
    private var buttons: [HUDButton] { controlsBuilt ? [copyButton, saveButton, closeButton, pinButton, editButton] : [] }

    private var mouseDownEvent: NSEvent?
    private var dragStarted = false
    private var dragFileName = ""
    private var promiseDelegate: FilePromiseDelegate?
    private var swipeTotal: CGFloat = 0
    private var swiping = false

    init(itemID: String, image: CGImage, pixelWidth: Int, pixelHeight: Int, size: CGSize) {
        self.itemID = itemID
        self.image = image
        pixelSize = (pixelWidth, pixelHeight)
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        refreshColors()

        imageView.wantsLayer = true
        imageView.layer?.contents = image
        imageView.layer?.contentsGravity = .resize
        imageView.layer?.magnificationFilter = .trilinear
        imageView.layer?.minificationFilter = .trilinear
        addSubview(imageView)

        dimView.wantsLayer = true
        dimView.layer?.backgroundColor = NSColor.black.cgColor
        dimView.alphaValue = 0
        addSubview(dimView)

        controls.alphaValue = 0
        addSubview(controls)

        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        setAccessibilityLabel("撮影したサムネイル \(pixelWidth) × \(pixelHeight)")
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 操作ボタンを作って載せる。1 度だけ。
    func buildControlsIfNeeded() {
        guard !controlsBuilt else { return }
        controlsBuilt = true
        copyButton = HUDButton(title: "コピー", symbol: nil)
        saveButton = HUDButton(title: "保存", symbol: nil)
        closeButton = HUDButton(symbol: "xmark", label: "閉じる")
        pinButton = HUDButton(symbol: "pin", label: "固定表示")
        editButton = HUDButton(symbol: "pencil", label: "注釈")
        for button in buttons { controls.addSubview(button) }
        sizeLabel.stringValue = "\(pixelSize.width) × \(pixelSize.height)"
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        sizeLabel.textColor = .white
        sizeLabel.alignment = .center
        sizeLabel.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.8)
            s.shadowBlurRadius = 2
            s.shadowOffset = NSSize(width: 0, height: -1)
            return s
        }()
        controls.addSubview(sizeLabel)

        copyButton.onPress = { [weak self] in self?.onAction?(.copy) }
        saveButton.onPress = { [weak self] in self?.onAction?(.save) }
        closeButton.onPress = { [weak self] in self?.onAction?(.close) }
        pinButton.onPress = { [weak self] in self?.onAction?(.pin) }
        editButton.onPress = { [weak self] in self?.onAction?(.annotate) }
        needsLayout = true
    }

    // MARK: 見た目

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    /// 縦横比を保って収めた画像の枠（カード内）。
    var imageRect: NSRect {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0 else { return bounds }
        let ratio = min(bounds.width / w, bounds.height / h)
        let size = NSSize(width: (w * ratio).rounded(), height: (h * ratio).rounded())
        return NSRect(
            x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(),
            width: size.width, height: size.height)
    }

    /// 縮小した画像ができたら差し替える（撮った直後の大きな画像はそのまま載せてある）。
    func replaceImage(_ small: CGImage) {
        imageView.layer?.contents = small
    }

    override func layout() {
        super.layout()
        imageView.frame = imageRect
        dimView.frame = bounds
        controls.frame = bounds
        guard controlsBuilt else { return }

        let b = bounds
        let round: CGFloat = 20, inset: CGFloat = 5
        closeButton.frame = NSRect(x: inset, y: b.height - inset - round, width: round, height: round)
        pinButton.frame = NSRect(x: b.width - inset - round, y: b.height - inset - round, width: round, height: round)
        editButton.frame = NSRect(x: inset, y: inset, width: round, height: round)
        let bw: CGFloat = 64, bh: CGFloat = 22, gap: CGFloat = 6
        let total = bh * 2 + gap
        let x = ((b.width - bw) / 2).rounded()
        let y = ((b.height - total) / 2).rounded()
        saveButton.frame = NSRect(x: x, y: y, width: bw, height: bh)
        copyButton.frame = NSRect(x: x, y: y + bh + gap, width: bw, height: bh)
        sizeLabel.sizeToFit()
        let lh = sizeLabel.frame.height
        sizeLabel.frame = NSRect(x: 0, y: inset + (round - lh) / 2, width: b.width, height: lh)
    }

    /// カーソルを載せた／外した見た目にする。
    func setHovering(_ hovering: Bool, animated: Bool = true) {
        isHovering = hovering
        if hovering { buildControlsIfNeeded() }
        let alpha: CGFloat = hovering ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                dimView.animator().alphaValue = hovering ? 0.4 : 0
                controls.animator().alphaValue = alpha
            }
        } else {
            dimView.alphaValue = hovering ? 0.4 : 0
            controls.alphaValue = alpha
        }
    }

    /// 「コピー」ボタンの位置にチェックを出す。
    func flashCopied() { copyButton?.flashCheck() }

    // MARK: マウス

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
        onHover?(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 操作ボタンは出ている間だけ押せる。それ以外はカード全体が受ける（ドラッグ・ダブルクリック用）。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if isHovering {
            for button in buttons where button.frame.contains(local) { return button }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        dragStarted = false
        if event.clickCount == 2 { onAction?(.annotate) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 4 else { return }
        dragStarted = true
        beginDrag(with: event)
    }

    // MARK: ドラッグ

    private func beginDrag(with event: NSEvent) {
        // ファイルの用意は、落とされたときに待つ（ドラッグの開始を待たせない）。
        let name = Library.shared.item(itemID).map { Library.shared.exportBaseName(for: $0) } ?? "Kiritori"
        let delegate = FilePromiseDelegate(itemID: itemID, fileName: "\(name).png")
        promiseDelegate = delegate
        let provider = NSFilePromiseProvider(fileType: "public.png", delegate: delegate)
        let item = NSDraggingItem(pasteboardWriter: provider)
        let rect = imageRect
        item.setDraggingFrame(rect, contents: NSImage(cgImage: image, size: rect.size))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    {
        .copy
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated {
            promiseDelegate = nil
            if operation != [] { onDragEnded?(true) }
        }
    }

    // MARK: スワイプ

    override func scrollWheel(with event: NSEvent) {
        // トラックパッドの指の動きだけを見る（慣性の部分は無視する）。
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return }
        switch event.phase {
        case .began, .mayBegin:
            swipeTotal = 0
            swiping = false
        case .changed:
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            if !swiping {
                // 縦のスクロールは無視。横が勝っているときだけスワイプとみなす。
                guard abs(dx) > abs(dy) else { return }
                swiping = true
            }
            // 指が動いた向き（ナチュラルスクロールの設定に依らない）。
            swipeTotal += event.isDirectionInvertedFromDevice ? dx : -dx
            onSwipe?(.changed, swipeTotal * swipeDirection)
        case .ended, .cancelled:
            if swiping { onSwipe?(.ended, swipeTotal * swipeDirection) }
            swiping = false
            swipeTotal = 0
        default:
            break
        }
    }
}

/// 自分では何も受けず、見た目だけを持つビュー。
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// ドラッグで落とされたときに、保存を待ってからファイルを渡す。
final class FilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    let itemID: String
    let fileName: String

    init(itemID: String, fileName: String) {
        self.itemID = itemID
        self.fileName = fileName
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        fileName
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { .main }

    func filePromiseProvider(
        _ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void
    ) {
        let id = itemID
        Task { @MainActor in
            await Library.shared.waitUntilSaved(id)
            guard let source = Library.shared.draggableFileURL(for: id) else {
                completionHandler(CocoaError(.fileNoSuchFile))
                return
            }
            do {
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.copyItem(at: source, to: url)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }
}
