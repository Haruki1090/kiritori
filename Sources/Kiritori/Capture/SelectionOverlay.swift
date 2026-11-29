import AppKit
import QuartzCore

/// 撮影の瞬間に止めた画面 1 枚。範囲選択はこの画像の上で行い、切り抜きもここから取る。
struct FrozenScreen {
    let screen: NSScreen
    let image: CGImage
    /// 画像ピクセル ÷ 画面 pt。
    var scale: CGFloat { CGFloat(image.width) / screen.frame.width }
}

enum SelectionMode {
    case area
    case window
}

enum SelectionOutcome {
    /// 矩形は、その画面の左上を原点にした pt。
    case area(FrozenScreen, CGRect)
    case window(WindowInfo, FrozenScreen)
    case fullscreen(FrozenScreen)
    case cancelled
}

/// アプリを前面にせずにキー入力を受けるためのパネル。
/// 前面のアプリを切り替えないので、撮られる側のウィンドウの見た目が変わらない。
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 範囲選択 1 回分。画面ごとにパネルを 1 枚出す。
@MainActor
final class SelectionSession {
    private let frozen: [FrozenScreen]
    private(set) var mode: SelectionMode
    private let windows: [WindowInfo]
    private let hint: String
    private let completion: (SelectionOutcome) -> Void

    private var panels: [OverlayPanel] = []
    private var views: [SelectionView] = []
    private var keyMonitor: Any?
    private var escapeToken: UInt32?
    private var finished = false
    fileprivate var spaceHeld = false
    /// ショートカットを押したときから押しっぱなしの ⇧・⌥。
    /// 一度離すまでは「正方形」「中心から」の指定として扱わない（⌥⇧4 を押した指が残っていても、普通の範囲になる）。
    private var heldSinceStart: NSEvent.ModifierFlags = []

    /// いま押されている修飾キーから、最初から押しっぱなしのものを除いたもの。離されたキーは、次からは普通に効く。
    fileprivate func liveFlags(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        heldSinceStart.formIntersection(flags)
        return flags.subtracting(heldSinceStart)
    }

    /// 検証用。ショートカットの修飾キーが押されたまま始まった状態を作る／離した状態にする。
    func simulateHeldModifiers(_ flags: NSEvent.ModifierFlags) { heldSinceStart = flags }
    func simulateModifiersChanged(_ flags: NSEvent.ModifierFlags) { _ = liveFlags(flags) }

    /// 計測用：届いたマウス移動イベントの数。
    fileprivate var movedEvents = 0
    /// 計測用：画面の更新ごとの見張りで、カーソルの飾りを動かした回数。
    fileprivate var polledUpdates = 0

    init(
        frozen: [FrozenScreen], mode: SelectionMode, windows: [WindowInfo], hint: String,
        completion: @escaping (SelectionOutcome) -> Void
    ) {
        self.frozen = frozen
        self.mode = mode
        self.windows = windows
        self.hint = hint
        self.completion = completion
    }

    /// `headless` が true なら窓を画面に出さず、キーも取らない（検証用。`simulateDrag` と組で使う）。
    func start(headless: Bool = false) {
        let mouse = NSEvent.mouseLocation
        var keyPanel: OverlayPanel?
        for shot in frozen {
            let frame = shot.screen.frame
            let panel = OverlayPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isOpaque = true
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.acceptsMouseMovedEvents = true
            panel.isMovable = false

            let view = SelectionView(
                frame: NSRect(origin: .zero, size: frame.size), session: self, frozen: shot,
                windows: windows, hint: hint)
            panel.contentView = view
            panel.setFrame(frame, display: !headless)
            if !headless { panel.orderFrontRegardless() }
            panels.append(panel)
            views.append(view)
            if NSMouseInRect(mouse, frame, false) { keyPanel = panel }
        }
        if headless {
            for view in views { view.modeChanged(mode) }
            return
        }
        heldSinceStart = NSEvent.modifierFlags.intersection([.shift, .option])
        let target = keyPanel ?? panels.first
        target?.makeKeyAndOrderFront(nil)
        if let view = target?.contentView { target?.makeFirstResponder(view) }
        for view in views { view.modeChanged(mode) }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
        // パネルがキー入力を取れない状況でも Esc で必ず抜けられるようにする。
        // サムネイルが Esc などを一時的に取っていることがある。選択のほうを優先する。
        QuickAccessController.shared.suspendHotKeys()
        escapeToken = HotKeyCenter.shared.registerRaw(keyCode: 53, modifiers: 0) { [weak self] in
            self?.cancel()
        }
        applyDebugState()
        logEventState(target)
    }

    /// 計測用（`KIRITORI_DEBUG_EVENTS=1`）。窓がキーを受ける状態か、マウスの動きが届いているかを標準エラーに出す。
    private func logEventState(_ target: NSWindow?) {
        guard ProcessInfo.processInfo.environment["KIRITORI_DEBUG_EVENTS"] != nil else { return }
        let origin = NSEvent.mouseLocation
        for delay in [0.0, 0.5, 1.5, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak target] in
                guard let self, !self.finished else { return }
                let now = NSEvent.mouseLocation
                let line = "selection-debug t=\(delay) appActive=\(NSApp.isActive) panelKey=\(target?.isKeyWindow ?? false) "
                    + "movedEvents=\(self.movedEvents) polled=\(self.polledUpdates) pointerMoved=\(now != origin)\n"
                FileHandle.standardError.write(Data(line.utf8))
            }
        }
    }

    /// 見た目の確認用。環境変数で、カーソル位置や選択範囲を置いた状態を作る（主画面の左下原点 pt）。
    ///   KIRITORI_DEBUG_HOVER=x,y   KIRITORI_DEBUG_SELECTION=x,y,w,h
    private func applyDebugState() {
        let env = ProcessInfo.processInfo.environment
        func numbers(_ key: String) -> [CGFloat]? {
            env[key]?.split(separator: ",").compactMap { Double($0).map { CGFloat($0) } }
        }
        guard let view = views.first else { return }
        if let v = numbers("KIRITORI_DEBUG_SELECTION"), v.count == 4 {
            view.debugSelect(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]))
        }
        if let v = numbers("KIRITORI_DEBUG_HOVER"), v.count == 2 {
            view.debugHover(CGPoint(x: v[0], y: v[1]))
        }
    }

    func cancel() {
        finish(.cancelled)
    }

    /// 検証用。最初の画面のビューに、押す・動かす・離すのイベントを本物と同じ経路で流す。
    /// 座標はその画面の左上を原点にした pt。
    func simulateDrag(from: CGPoint, to: CGPoint, flags: NSEvent.ModifierFlags = []) {
        guard let view = views.first, let window = view.window else { return }
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: p.x, y: view.bounds.height - p.y), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)
        }
        if let down = event(.leftMouseDown, from) { view.mouseDown(with: down) }
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        for p in [mid, to] {
            if let drag = event(.leftMouseDragged, p) { view.mouseDragged(with: drag) }
        }
        if let up = event(.leftMouseUp, to) { view.mouseUp(with: up) }
    }

    /// 検証用。ウィンドウ選択で、その点（画面の左上原点 pt）をクリックする。
    func simulateClick(at point: CGPoint) {
        guard let view = views.first, let window = view.window else { return }
        let location = CGPoint(x: point.x, y: view.bounds.height - point.y)
        if let move = NSEvent.mouseEvent(
            with: .mouseMoved, location: location, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        {
            view.mouseMoved(with: move)
        }
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        {
            view.mouseDown(with: down)
        }
    }

    fileprivate func finish(_ outcome: SelectionOutcome) {
        guard !finished else { return }
        finished = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let escapeToken { HotKeyCenter.shared.unregister(escapeToken) }
        escapeToken = nil
        for view in views { view.stopFollowingPointer() }
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        views.removeAll()
        completion(outcome)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let dragging = views.contains { $0.isDragging }
        switch (event.type, event.keyCode) {
        case (.keyDown, 53):  // Esc
            cancel()
            return true
        case (.keyDown, 49):  // Space
            if dragging {
                spaceHeld = true
            } else if !event.isARepeat {
                mode = (mode == .area) ? .window : .area
                for view in views { view.modeChanged(mode) }
            }
            return true
        case (.keyUp, 49):
            spaceHeld = false
            return true
        case (.keyDown, 3):  // F: カーソルのある画面をそのまま撮る
            guard !dragging else { return true }
            let mouse = NSEvent.mouseLocation
            if let shot = frozen.first(where: { NSMouseInRect(mouse, $0.screen.frame, false) }) ?? frozen.first {
                finish(.fullscreen(shot))
            }
            return true
        default:
            return event.type == .keyDown  // ほかのキーは下のアプリへ流さない
        }
    }
}

// MARK: - 画面 1 枚ぶんのビュー

private final class SelectionView: NSView {
    private weak var session: SelectionSession?
    private let frozen: FrozenScreen
    private let windows: [WindowInfo]
    private var mode: SelectionMode = .area

    private let imageLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let windowLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let crossLayer = CAShapeLayer()
    private let sizeBadge = BadgeLayer()
    private let hintBadge = BadgeLayer()
    private let loupe = LoupeLayer()

    private var anchor: CGPoint?
    private var lastDragPoint: CGPoint?
    private var selection: CGRect?
    private var hoveredWindow: WindowInfo?
    var isDragging: Bool { anchor != nil }

    private var scale: CGFloat { frozen.scale }

    init(frame: NSRect, session: SelectionSession, frozen: FrozenScreen, windows: [WindowInfo], hint: String) {
        self.session = session
        self.frozen = frozen
        self.windows = windows
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        setupLayers(hint: hint)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) は使わない") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: mode == .area ? .crosshair : .pointingHand)
    }

    private func setupLayers(hint: String) {
        guard let root = layer else { return }
        let backing = frozen.screen.backingScaleFactor

        imageLayer.frame = bounds
        imageLayer.contents = frozen.image
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .nearest
        root.addSublayer(imageLayer)

        dimLayer.frame = bounds
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
        root.addSublayer(dimLayer)

        windowLayer.frame = bounds
        windowLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        windowLayer.strokeColor = NSColor.controlAccentColor.cgColor
        windowLayer.lineWidth = 2
        root.addSublayer(windowLayer)

        borderLayer.frame = bounds
        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.white.cgColor
        borderLayer.lineWidth = 1
        borderLayer.shadowColor = NSColor.black.cgColor
        borderLayer.shadowOpacity = 0.6
        borderLayer.shadowRadius = 1.5
        borderLayer.shadowOffset = .zero
        root.addSublayer(borderLayer)

        crossLayer.frame = bounds
        crossLayer.fillColor = nil
        crossLayer.strokeColor = NSColor.white.cgColor
        crossLayer.lineWidth = 1 / backing
        crossLayer.compositingFilter = "differenceBlendMode"
        root.addSublayer(crossLayer)

        sizeBadge.configure(backing: backing)
        sizeBadge.isHidden = true
        root.addSublayer(sizeBadge)

        hintBadge.configure(backing: backing)
        hintBadge.setText(hint)
        hintBadge.position = CGPoint(x: bounds.midX, y: 64)
        root.addSublayer(hintBadge)

        loupe.configure(image: frozen.image, backing: backing)
        loupe.isHidden = true
        root.addSublayer(loupe)
    }

    func modeChanged(_ newMode: SelectionMode) {
        mode = newMode
        anchor = nil
        selection = nil
        hoveredWindow = nil
        window?.invalidateCursorRects(for: self)
        if let window {
            let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(p) { updateHover(at: p) } else { clearHover() }
        }
        redraw()
    }

    // MARK: マウス

    /// 画面の更新ごとにポインタの位置を見て、十字とルーペを追従させる。
    ///
    /// マウス移動のイベントだけに頼らない。ショートカットで呼ばれたときはアプリが前面でないので、
    /// 最初のクリックまで移動のイベントが届かないことがある（十字が付いてこない）。
    private var pointerLink: CADisplayLink?
    private var lastPointer: CGPoint?
    private var pointerInside = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopFollowingPointer()
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(followPointer))
        link.add(to: .main, forMode: .common)
        pointerLink = link
    }

    func stopFollowingPointer() {
        pointerLink?.invalidate()
        pointerLink = nil
    }

    @objc private func followPointer() {
        // 押しっぱなしだった修飾キーが離されたことを、マウスが動いていなくても拾う。
        _ = session?.liveFlags(NSEvent.modifierFlags)
        guard let window, window.isVisible, !isDragging else { return }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard bounds.contains(p) else {
            if pointerInside {
                pointerInside = false
                lastPointer = nil
                clearHover()
            }
            return
        }
        // カーソルが入ってきた画面のパネルでキー入力を受ける。
        if !pointerInside, !window.isKeyWindow { window.makeKey() }
        pointerInside = true
        guard p != lastPointer else { return }
        lastPointer = p
        session?.polledUpdates += 1
        updateHover(at: p)
    }

    override func mouseMoved(with event: NSEvent) {
        session?.movedEvents += 1
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        // カーソルが入ってきた画面のパネルでキー入力を受ける。
        window?.makeKey()
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if !isDragging { clearHover() }
    }

    override func mouseDown(with event: NSEvent) {
        let p = snap(convert(event.locationInWindow, from: nil))
        hintBadge.isHidden = true
        switch mode {
        case .area:
            anchor = p
            lastDragPoint = p
            selection = nil
            redraw()
        case .window:
            if let hoveredWindow { session?.finish(.window(hoveredWindow, frozen)) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard mode == .area, var start = anchor else { return }
        let p = snap(clamp(convert(event.locationInWindow, from: nil)))
        if session?.spaceHeld == true, let last = lastDragPoint {
            // Space を押している間は、大きさを保ったまま選択を動かす。
            start.x += p.x - last.x
            start.y += p.y - last.y
            anchor = start
        }
        lastDragPoint = p
        selection = makeRect(from: start, to: p, flags: session?.liveFlags(event.modifierFlags) ?? event.modifierFlags)
        updateCursorDecor(at: p)
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        guard mode == .area, anchor != nil else { return }
        anchor = nil
        lastDragPoint = nil
        guard let rect = selection, rect.width >= 3, rect.height >= 3 else {
            selection = nil
            redraw()
            return
        }
        // ビューは左下原点。画面の左上を原点にした矩形へ直して渡す。
        let topLeft = CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        session?.finish(.area(frozen, topLeft))
    }

    override func rightMouseDown(with event: NSEvent) {
        session?.cancel()
    }

    func debugHover(_ p: CGPoint) {
        updateHover(at: p)
    }

    func debugSelect(_ rect: CGRect) {
        hintBadge.isHidden = true
        selection = rect
        redraw()
    }

    // MARK: 計算

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    /// 画面のピクセル境界に合わせる。
    private func snap(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * scale).rounded() / scale, y: (p.y * scale).rounded() / scale)
    }

    private func makeRect(from a: CGPoint, to b: CGPoint, flags: NSEvent.ModifierFlags) -> CGRect {
        var dx = b.x - a.x
        var dy = b.y - a.y
        if flags.contains(.shift) {  // 正方形
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        let rect: CGRect
        if flags.contains(.option) {  // 中心から広げる
            rect = CGRect(x: a.x - abs(dx), y: a.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
        } else {
            rect = CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
        }
        return rect.intersection(bounds)
    }

    /// ビュー座標（左下原点）を Quartz の全画面座標（左上原点）へ。
    private func globalPoint(_ p: CGPoint) -> CGPoint {
        let origin = frozen.screen.cgFrame.origin
        return CGPoint(x: origin.x + p.x, y: origin.y + (bounds.height - p.y))
    }

    /// Quartz の全画面座標の矩形を、このビューの座標へ。
    private func localRect(_ r: CGRect) -> CGRect {
        let origin = frozen.screen.cgFrame.origin
        return CGRect(
            x: r.minX - origin.x, y: bounds.height - (r.minY - origin.y) - r.height,
            width: r.width, height: r.height)
    }

    // MARK: 表示

    private func updateHover(at point: CGPoint) {
        let p = clamp(point)
        switch mode {
        case .area:
            updateCursorDecor(at: p)
        case .window:
            let g = globalPoint(p)
            hoveredWindow = windows.first { $0.frame.contains(g) }
        }
        redraw()
    }

    private func clearHover() {
        hoveredWindow = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crossLayer.path = nil
        loupe.isHidden = true
        CATransaction.commit()
        redraw()
    }

    /// 十字線とルーペをカーソルに合わせる。
    private func updateCursorDecor(at p: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isDragging {
            crossLayer.path = nil
        } else {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: p.y))
            path.addLine(to: CGPoint(x: bounds.width, y: p.y))
            path.move(to: CGPoint(x: p.x, y: 0))
            path.addLine(to: CGPoint(x: p.x, y: bounds.height))
            crossLayer.path = path
        }
        if Preferences.showMagnifier {
            let px = min(max(Int(p.x * scale), 0), frozen.image.width - 1)
            let py = min(max(Int((bounds.height - p.y) * scale), 0), frozen.image.height - 1)
            loupe.update(pixelX: px, pixelY: py)
            // 既定はカーソルの右下。画面の端では反対側へ逃がす。
            let size = LoupeLayer.totalSize
            var origin = CGPoint(x: p.x + 20, y: p.y - 20 - size.height)
            if origin.x + size.width > bounds.width - 4 { origin.x = p.x - 20 - size.width }
            if origin.y < 4 { origin.y = p.y + 20 }
            loupe.frame = CGRect(origin: origin, size: size)
            loupe.isHidden = false
        } else {
            loupe.isHidden = true
        }
        CATransaction.commit()
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        switch mode {
        case .area:
            windowLayer.path = nil
            if let rect = selection, rect.width > 0, rect.height > 0 {
                let path = CGMutablePath()
                path.addRect(bounds)
                path.addRect(rect)
                dimLayer.path = path
                borderLayer.path = CGPath(rect: rect, transform: nil)
                let w = Int((rect.width * scale).rounded())
                let h = Int((rect.height * scale).rounded())
                sizeBadge.setText("\(w) × \(h)")
                place(badge: sizeBadge, under: rect)
                sizeBadge.isHidden = false
            } else {
                dimLayer.path = nil
                borderLayer.path = nil
                sizeBadge.isHidden = true
            }
        case .window:
            crossLayer.path = nil
            loupe.isHidden = true
            borderLayer.path = nil
            if let info = hoveredWindow {
                let rect = localRect(info.frame).intersection(bounds)
                let path = CGMutablePath()
                path.addRect(bounds)
                path.addRect(rect)
                dimLayer.path = path
                windowLayer.path = CGPath(rect: rect, transform: nil)
                let w = Int((info.frame.width * scale).rounded())
                let h = Int((info.frame.height * scale).rounded())
                let name = info.appName.map { "\($0)  " } ?? ""
                sizeBadge.setText("\(name)\(w) × \(h)")
                sizeBadge.position = CGPoint(x: rect.midX, y: rect.midY)
                sizeBadge.isHidden = false
            } else {
                dimLayer.path = CGPath(rect: bounds, transform: nil)
                windowLayer.path = nil
                sizeBadge.isHidden = true
            }
        }
    }

    /// 寸法の表示を選択範囲の右下の外側へ置く。画面からはみ出すなら内側へ。
    private func place(badge: BadgeLayer, under rect: CGRect) {
        let size = badge.bounds.size
        var x = rect.maxX - size.width / 2
        var y = rect.minY - 8 - size.height / 2
        if y - size.height / 2 < 4 { y = rect.minY + 8 + size.height / 2 }
        x = min(max(x, size.width / 2 + 4), bounds.width - size.width / 2 - 4)
        badge.position = CGPoint(x: x, y: y)
    }
}

// MARK: - 部品

/// 黒地の角丸に白い文字を載せた小さな表示。
private final class BadgeLayer: CALayer {
    private let textLayer = CATextLayer()
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    func configure(backing: CGFloat) {
        backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        cornerRadius = 6
        textLayer.contentsScale = backing
        textLayer.font = Self.font
        textLayer.fontSize = Self.font.pointSize
        textLayer.foregroundColor = NSColor.white.cgColor
        textLayer.alignmentMode = .center
        addSublayer(textLayer)
    }

    func setText(_ text: String) {
        let size = (text as NSString).size(withAttributes: [.font: Self.font])
        let textSize = CGSize(width: ceil(size.width), height: ceil(size.height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(x: 0, y: 0, width: textSize.width + 16, height: textSize.height + 8)
        textLayer.frame = CGRect(x: 8, y: 4, width: textSize.width, height: textSize.height)
        textLayer.string = text
        CATransaction.commit()
    }
}

/// カーソルの周りを拡大して見せるルーペ。下に座標と色を出す。
private final class LoupeLayer: CALayer {
    static let diameter: CGFloat = 126
    static let pixels = 15  // 拡大して見せる範囲（奇数。中央の 1 ピクセルがカーソル位置）
    static let labelHeight: CGFloat = 24
    static var totalSize: CGSize { CGSize(width: diameter, height: diameter + labelHeight + 4) }

    private let clip = CALayer()
    private let content = CALayer()
    private let reticle = CAShapeLayer()
    private let label = BadgeLayer()
    private var image: CGImage?
    private let sampler = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)

    func configure(image: CGImage, backing: CGFloat) {
        self.image = image
        let d = Self.diameter
        clip.frame = CGRect(x: 0, y: Self.labelHeight + 4, width: d, height: d)
        clip.cornerRadius = d / 2
        clip.masksToBounds = true
        clip.borderColor = NSColor.white.cgColor
        clip.borderWidth = 2
        clip.backgroundColor = NSColor.black.cgColor
        addSublayer(clip)

        content.frame = clip.bounds
        content.contents = image
        content.contentsGravity = .resize
        content.magnificationFilter = .nearest
        clip.addSublayer(content)

        let cell = d / CGFloat(Self.pixels)
        let box = CGRect(x: (d - cell) / 2, y: (d - cell) / 2, width: cell, height: cell)
        reticle.path = CGPath(rect: box, transform: nil)
        reticle.fillColor = nil
        reticle.strokeColor = NSColor.white.cgColor
        reticle.lineWidth = 1
        reticle.shadowColor = NSColor.black.cgColor
        reticle.shadowOpacity = 1
        reticle.shadowRadius = 0.5
        reticle.shadowOffset = .zero
        clip.addSublayer(reticle)

        label.configure(backing: backing)
        addSublayer(label)

        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.35
        shadowRadius = 6
        shadowOffset = CGSize(width: 0, height: -2)
    }

    /// 画像の左上を原点にしたピクセル位置を中心に表示する。
    func update(pixelX: Int, pixelY: Int) {
        guard let image else { return }
        let n = CGFloat(Self.pixels)
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let half = CGFloat(Self.pixels / 2)
        // contentsRect の y は画像の下が原点（--probe contents-rect で確認済み）。
        content.contentsRect = CGRect(
            x: (CGFloat(pixelX) - half) / w, y: (h - CGFloat(pixelY) - 1 - half) / h, width: n / w, height: n / h)
        label.setText("\(pixelX), \(pixelY)   \(hexColor(pixelX: pixelX, pixelY: pixelY))")
        label.position = CGPoint(x: Self.diameter / 2, y: Self.labelHeight / 2)
    }

    private func hexColor(pixelX: Int, pixelY: Int) -> String {
        guard let image, let sampler,
            let pixel = image.cropping(to: CGRect(x: pixelX, y: pixelY, width: 1, height: 1))
        else { return "" }
        sampler.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        sampler.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let data = sampler.data else { return "" }
        let p = data.bindMemory(to: UInt8.self, capacity: 4)
        return String(format: "#%02X%02X%02X", p[0], p[1], p[2])
    }
}
