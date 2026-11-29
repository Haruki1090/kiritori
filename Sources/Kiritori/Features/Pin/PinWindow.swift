import AppKit
import KiritoriCore

/// 固定表示の窓。前面のアプリを奪わないが、キーは受け取れる（矢印・Esc・⌘C など）。
final class PinPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        _ = keyHandler?(event)
    }
}

/// 固定表示 1 枚の見た目と操作。角丸 6pt の画像。影は窓（パネル）の標準の影に任せる。
@MainActor
final class PinContentView: NSView {
    static let cornerRadius: CGFloat = 6

    weak var owner: PinWindow?
    private let lockBadge = PassthroughView()
    private let lockIcon = NSImageView()
    private(set) var isLocked = false
    private var dragStartMouse = NSPoint.zero
    private var dragStartOrigin = NSPoint.zero

    init(image: CGImage, size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .trilinear
        layer?.minificationFilter = .trilinear

        // ロック中の目印（錠のバッジ）。
        lockBadge.wantsLayer = true
        lockBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        lockBadge.layer?.cornerRadius = 11
        lockBadge.isHidden = true
        lockIcon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "ロック中")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        lockIcon.contentTintColor = .white
        lockBadge.addSubview(lockIcon)
        addSubview(lockBadge)
        refreshBorder()
        setAccessibilityLabel("固定表示した画像")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBorder()
    }

    /// 通常は細い枠線。ロック中はアクセントカラーの太めの枠線にして、見て分かるようにする。
    private func refreshBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderWidth = isLocked ? 2 : 0.5
            layer?.borderColor = (isLocked ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        }
    }

    func setImage(_ image: CGImage) {
        layer?.contents = image
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        lockBadge.isHidden = !locked
        refreshBorder()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        lockBadge.frame = NSRect(x: bounds.maxX - 28, y: bounds.maxY - 28, width: 22, height: 22)
        lockIcon.frame = lockBadge.bounds.insetBy(dx: 4, dy: 4)
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: マウス

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        if event.clickCount == 2 {
            owner?.annotate()
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let now = NSEvent.mouseLocation
        window.setFrameOrigin(
            NSPoint(x: dragStartOrigin.x + now.x - dragStartMouse.x, y: dragStartOrigin.y + now.y - dragStartMouse.y))
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        NSMenu.popUpContextMenu(owner.makeMenu(), with: event, for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        if event.modifierFlags.contains(.option) {
            // ⌥ を押しながらは不透明度。⌥ で縦が横に入れ替わる装置もあるので、大きいほうを使う。
            let d = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
            owner?.adjustOpacity(by: d * (precise ? 0.004 : 0.04))
        } else {
            owner?.adjustZoom(by: exp(event.scrollingDeltaY * (precise ? 0.004 : 0.04)))
        }
    }

    override func magnify(with event: NSEvent) {
        owner?.adjustZoom(by: 1 + event.magnification)
    }
}

/// 固定表示の 1 枚。大きさ・不透明度・ロックの状態を持つ。
@MainActor
final class PinWindow: NSObject {
    static let zoomRange: ClosedRange<CGFloat> = 0.1...4
    static let opacityRange: ClosedRange<CGFloat> = 0.2...1

    let itemID: String
    let panel: PinPanel
    let view: PinContentView
    var onClose: ((PinWindow) -> Void)?

    private var pointSize: CGSize
    private let scale: Double
    private(set) var zoom: CGFloat
    private(set) var isLocked = false

    init(record: ShotRecord, image: CGImage, screen: NSScreen?) {
        itemID = record.id
        pointSize = record.pointSize
        scale = record.scale
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // 画面上の大きさ。画面の 80% を超えるなら収まるよう縮める。
        let w = max(1, pointSize.width), h = max(1, pointSize.height)
        let fit = min(1, visible.width * 0.8 / w, visible.height * 0.8 / h)
        zoom = min(max(fit, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let size = NSSize(width: (w * zoom).rounded(), height: (h * zoom).rounded())

        view = PinContentView(image: image, size: size)
        let frame = NSRect(
            x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
        panel = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = view
        view.owner = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
    }

    func show() {
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func close() {
        panel.orderOut(nil)
        onClose?(self)
    }

    /// ライブラリの画像が替わった（注釈を保存した・外した）ときに、表示を新しい画像に差し替える。
    /// 古いまま残すと、モザイクを掛けたあとも掛ける前の画像が画面に出続けてしまう。
    func reload() {
        guard let image = Library.shared.image(for: itemID) else { return }
        view.setImage(image)
        let size = CGSize(width: Double(image.width) / max(scale, 1), height: Double(image.height) / max(scale, 1))
        guard size != pointSize else { return }
        // 切り抜きで大きさが変わった。中心を保って合わせる。
        pointSize = size
        let old = panel.frame
        let frameSize = NSSize(width: max(1, (size.width * zoom).rounded()), height: max(1, (size.height * zoom).rounded()))
        panel.setFrame(
            NSRect(x: old.midX - frameSize.width / 2, y: old.midY - frameSize.height / 2, width: frameSize.width, height: frameSize.height),
            display: true)
        panel.invalidateShadow()
    }

    // MARK: 大きさ・不透明度・ロック

    /// 中心を保ったまま、`factor` 倍にする（10%〜400%）。
    func adjustZoom(by factor: CGFloat) {
        setZoom(zoom * factor)
    }

    func setZoom(_ value: CGFloat) {
        let new = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        guard new != zoom else { return }
        zoom = new
        let old = panel.frame
        let size = NSSize(width: max(1, (pointSize.width * new).rounded()), height: max(1, (pointSize.height * new).rounded()))
        let frame = NSRect(
            x: old.midX - size.width / 2, y: old.midY - size.height / 2, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    func adjustOpacity(by delta: CGFloat) {
        setOpacity(panel.alphaValue + delta)
    }

    func setOpacity(_ value: CGFloat) {
        panel.alphaValue = min(max(value, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        panel.ignoresMouseEvents = locked
        view.setLocked(locked)
    }

    func nudge(dx: CGFloat, dy: CGFloat) {
        var origin = panel.frame.origin
        origin.x += dx
        origin.y += dy
        panel.setFrameOrigin(origin)
    }

    // MARK: キー

    /// 処理したら true。
    private func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if mods.isEmpty || mods == .shift {
            let step: CGFloat = mods == .shift ? 10 : 1
            switch event.keyCode {
            case 123: nudge(dx: -step, dy: 0); return true  // ←
            case 124: nudge(dx: step, dy: 0); return true  // →
            case 125: nudge(dx: 0, dy: -step); return true  // ↓
            case 126: nudge(dx: 0, dy: step); return true  // ↑
            case 53 where mods.isEmpty: close(); return true  // Esc
            default: return false
            }
        }
        if mods == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "w": close(); return true
            case "c": copyImage(); return true
            default: return false
            }
        }
        return false
    }

    // MARK: 操作

    @objc func copyImage() {
        let id = itemID
        let scale = scale
        Task { @MainActor in
            // 注釈を保存している途中なら、終わるのを待ってから渡す。
            guard let image = await Library.shared.settledImage(for: id) else { return }
            Clipboard.copy(image: image, scale: scale)
            Toast.show("コピーしました", symbol: "doc.on.clipboard.fill")
        }
    }

    @objc func saveImage() {
        let id = itemID
        Task { @MainActor in
            if let url = await Library.shared.export(id) {
                Toast.show("\(url.lastPathComponent) を保存しました", symbol: "square.and.arrow.down.fill")
            } else {
                Toast.show("保存できませんでした", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    @objc func annotate() {
        EditorController.shared.open(itemID: itemID)
    }

    @objc private func chooseOpacity(_ sender: NSMenuItem) {
        setOpacity(CGFloat(sender.tag) / 100)
    }

    @objc func resetSize() {
        setZoom(1)
    }

    @objc private func toggleLock() {
        setLocked(!isLocked)
    }

    @objc private func closeThis() {
        close()
    }

    @objc private func closeEverything() {
        PinController.shared.closeAll()
    }

    /// 右クリックのメニュー。
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, symbol: String? = nil, to target: NSMenu? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            (target ?? menu).addItem(item)
            return item
        }
        _ = add("コピー", #selector(copyImage), symbol: "doc.on.doc")
        _ = add("保存", #selector(saveImage), symbol: "square.and.arrow.down")
        _ = add("注釈", #selector(annotate), symbol: "pencil")
        menu.addItem(.separator())

        let opacityItem = NSMenuItem(title: "不透明度", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for percent in [100, 75, 50, 25] {
            let item = add("\(percent)%", #selector(chooseOpacity(_:)), to: opacityMenu)
            item.tag = percent
            item.state = abs(panel.alphaValue * 100 - CGFloat(percent)) < 1 ? .on : .off
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)
        _ = add("実寸に戻す", #selector(resetSize), symbol: "arrow.up.left.and.down.right.magnifyingglass")
        let lock = add("ロック（クリックを下へ通す）", #selector(toggleLock), symbol: "lock")
        lock.state = isLocked ? .on : .off
        menu.addItem(.separator())
        _ = add("閉じる", #selector(closeThis), symbol: "xmark")
        _ = add("すべて閉じる", #selector(closeEverything))
        return menu
    }
}
