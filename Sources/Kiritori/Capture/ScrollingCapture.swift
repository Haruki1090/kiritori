import AppKit
import ApplicationServices
import KiritoriCore

extension Preferences {
    /// アクセシビリティの許可を一度求めたか（自動スクロール用）。ダイアログは初回だけ出す。
    static var askedAccessibilityForScrolling: Bool {
        get { bool("askedAccessibilityForScrolling", false) }
        set { set(newValue, "askedAccessibilityForScrolling") }
    }
}

/// スクロールキャプチャ 1 回分。範囲を枠で示し、撮りながら繋いで、縦に長い 1 枚にする。
///
/// アクセシビリティの許可があれば自分でスクロールし、無ければ本人がスクロールするのを撮り続ける。
@MainActor
final class ScrollingCaptureSession {
    enum Outcome {
        /// `scale` は画像ピクセル ÷ 画面 pt。`stoppedEarly` は、途中から繋げられずに止めたとき true。
        case finished(image: CGImage, scale: Double, action: PostCaptureAction?, stoppedEarly: Bool)
        case cancelled
        case failed(Error)
    }

    private static let maxPixelHeight = 30000

    private let screen: NSScreen
    /// 画面の左上を原点にした pt。ピクセル境界に合わせてある。
    private let rect: CGRect
    private let action: PostCaptureAction?
    private let scale: CGFloat
    private let automatic: Bool
    private let stitching = Stitching(maxPixelHeight: ScrollingCaptureSession.maxPixelHeight)

    private var completion: ((Outcome) -> Void)?
    private var borderPanel: NSPanel?
    private var controls: ScrollControlPanel?
    private var hotKeys: [UInt32] = []
    private var finishRequested = false
    /// 結果を返し終えた（または取り消した）。進行中の撮影はここを見て抜ける。
    private var ended = false

    init(screen: NSScreen, rect: CGRect, action: PostCaptureAction?) {
        self.screen = screen
        self.action = action
        let scale = screen.backingScaleFactor
        self.scale = scale
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let clipped = rect.intersection(bounds)
        self.rect = CGRect(
            x: (clipped.minX * scale).rounded() / scale, y: (clipped.minY * scale).rounded() / scale,
            width: (clipped.width * scale).rounded() / scale, height: (clipped.height * scale).rounded() / scale)
        self.automatic = AXIsProcessTrusted()
    }

    func start(completion: @escaping (Outcome) -> Void) {
        self.completion = completion
        guard rect.width >= 1, rect.height >= 1 else {
            end(.cancelled)
            return
        }
        if !automatic, !Preferences.askedAccessibilityForScrolling {
            // 許可されても、このセッションは手動のまま進める。
            Preferences.askedAccessibilityForScrolling = true
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        showPanels()
        // サムネイルが Esc などを一時的に取っていることがある。撮影の操作のほうを優先する。
        QuickAccessController.shared.suspendHotKeys()
        hotKeys = [
            HotKeyCenter.shared.registerRaw(keyCode: 53, modifiers: 0) { [weak self] in
                MainActor.assumeIsolated { self?.cancel() }
            },
            HotKeyCenter.shared.registerRaw(keyCode: 36, modifiers: 0) { [weak self] in
                MainActor.assumeIsolated { self?.finish() }
            },
        ].compactMap { $0 }
        Task { @MainActor in await run() }
    }

    /// ここまでの分で仕上げる。
    func finish() {
        guard !ended, !finishRequested else { return }
        finishRequested = true
        // 仕上げの間に前面のアプリの Return や Esc を取り続けないよう、キーは先に返す。
        // パネルは最後の 1 枚を撮り終えるまで残す（消えかけのパネルは「写さない窓」に数えられず、写り込む）。
        releaseHotKeys()
    }

    /// 何も残さずにやめる。
    func cancel() {
        end(.cancelled)
    }

    private var stopping: Bool { ended || finishRequested }

    // MARK: 撮影の進行

    private func run() async {
        do {
            // 範囲選択の窓が画面から消えるのを待つ。
            try await pause(150)
            if automatic, !stopping {
                CGWarpMouseCursorPosition(scrollPoint)
                // カーソルの下の表示（ホバー）が落ち着くのを待つ。
                try await pause(150)
            }
            if ended { return }

            let first = try await capture()
            await add(first)
            var stoppedEarly = false
            if automatic {
                stoppedEarly = try await scrollAutomatically(from: first)
            } else {
                try await followManualScroll()
            }
            if ended { return }

            if finishRequested {
                // 最後に撮ってから「完了」までに進んだ分を足す。
                let last = try await capture()
                if await add(last) == .noMatch { stoppedEarly = true }
            }
            guard let image = await stitching.makeImage() else { throw CaptureError.failed("画像を作れませんでした") }
            if ended { return }
            end(.finished(image: image, scale: Double(scale), action: action, stoppedEarly: stoppedEarly))
        } catch {
            if !ended { end(.failed(error)) }
        }
    }

    /// ページの終わり・高さの上限・「完了」まで送り続ける。途中から繋げられずに止めたら true。
    private func scrollAutomatically(from first: CGImage) async throws -> Bool {
        var step = ScrollStep(viewHeight: Double(rect.height))
        var previous = first
        var unchanged = 0
        while !stopping {
            let sent = Int32(step.points)
            postScroll(sent)
            var frame = try await settledFrame(after: previous)
            previous = frame
            if stopping { break }
            let result = await add(frame, expectedShift: Int((CGFloat(sent) * scale).rounded()))
            // 繋いでいる間に取り消し・完了されていたら、もう何も送らない。
            if stopping { break }
            switch result {
            case .first, .appended:
                unchanged = 0
                let band = await stitching.bandPixelHeight
                step.matched(bandHeight: band.map { Double($0) / Double(scale) })
            case .unchanged:
                unchanged += 1
                // ページの終わり。
                if unchanged >= 2 { return false }
            case .noMatch:
                unchanged = 0
                if !step.missed() { return true }
                if stopping { return false }
                // 送りすぎて重なりが無くなったかもしれないので、戻してから小さく送り直す。
                postScroll(-sent)
                frame = try await settledFrame(after: previous)
                previous = frame
            }
            if await stitching.pixelHeight >= Self.maxPixelHeight { break }
        }
        return false
    }

    private func followManualScroll() async throws {
        while !stopping {
            try await pause(120)
            if stopping { break }
            // 高さの上限に達したら、そこで仕上げる。
            if await stitching.pixelHeight >= Self.maxPixelHeight { break }
            let frame = try await capture()
            if stopping { break }
            switch await add(frame) {
            case .noMatch: controls?.showTooFast()
            case .appended: controls?.showScrollPrompt()
            case .first, .unchanged: break
            }
        }
    }

    /// スクロールの動きが落ち着くまで待つ。60ms ごとに撮り、直前と同じになったらそれを返す（最大 600ms）。
    /// `previous`（スクロールを送る前の 1 枚）と同じ間は、まだ動き出していないかもしれないので待ち続ける。
    private func settledFrame(after previous: CGImage) async throws -> CGImage {
        let start = Date()
        var last: CGImage?
        while true {
            try await pause(60)
            let frame = try await capture()
            if stopping || Date().timeIntervalSince(start) >= 0.6 { return frame }
            if let last, await stitching.isSame(last, frame), await !stitching.isSame(previous, frame) { return frame }
            last = frame
        }
    }

    private func capture() async throws -> CGImage {
        try await ScreenCapturer.shared.captureRegion(screen, rect: rect)
    }

    @discardableResult
    private func add(_ frame: CGImage, expectedShift: Int? = nil) async -> ScrollStitcher.AddResult {
        let result = await stitching.add(frame, expectedShift: expectedShift)
        let height = await stitching.pixelHeight
        controls?.setHeight(height)
        return result
    }

    private func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }

    // MARK: 自動スクロール

    /// 範囲の中心。Quartz の全画面座標。
    private var scrollPoint: CGPoint {
        let origin = screen.cgFrame.origin
        return CGPoint(x: origin.x + rect.midX, y: origin.y + rect.midY)
    }

    /// `step` pt ぶん下へ送る。負なら上へ。
    private func postScroll(_ step: Int32) {
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0)
        else { return }
        event.location = scrollPoint
        // ショートカットの ⇧ などが押されたままだと横スクロールになるので、修飾キーは付けない。
        event.flags = []
        event.post(tap: .cghidEventTap)
    }

    // MARK: 画面に出すもの

    private func showPanels() {
        // Cocoa の座標（左下が原点）での範囲。
        let area = CGRect(
            x: screen.frame.minX + rect.minX, y: screen.frame.maxY - rect.maxY,
            width: rect.width, height: rect.height)

        let border = ScrollBorderView.makePanel(around: area)
        ScreenCapturer.shared.excludeFromCapture(border)
        border.orderFrontRegardless()
        borderPanel = border

        let controls = ScrollControlPanel(
            automatic: automatic,
            onDone: { [weak self] in self?.finish() },
            onCancel: { [weak self] in self?.cancel() })
        controls.setFrameOrigin(
            ScrollControlPanel.origin(
                size: controls.frame.size, area: area, screen: screen.frame, visible: screen.visibleFrame))
        ScreenCapturer.shared.excludeFromCapture(controls)
        controls.orderFrontRegardless()
        self.controls = controls
    }

    private func releaseHotKeys() {
        for token in hotKeys { HotKeyCenter.shared.unregister(token) }
        hotKeys = []
    }

    private func removeUI() {
        releaseHotKeys()
        borderPanel?.orderOut(nil)
        borderPanel = nil
        controls?.orderOut(nil)
        controls = nil
    }

    private func end(_ outcome: Outcome) {
        guard !ended else { return }
        ended = true
        removeUI()
        let completion = completion
        self.completion = nil
        completion?(outcome)
    }
}

/// 繋ぎ合わせと画像の比較を、メインスレッドの外で順番に行う。
private actor Stitching {
    private let stitcher: ScrollStitcher

    init(maxPixelHeight: Int) {
        stitcher = ScrollStitcher(maxPixelHeight: maxPixelHeight)
    }

    var pixelHeight: Int { stitcher.pixelHeight }
    var bandPixelHeight: Int? { stitcher.bandPixelHeight }

    func add(_ frame: CGImage, expectedShift: Int?) -> ScrollStitcher.AddResult {
        stitcher.add(frame, expectedShift: expectedShift)
    }

    func makeImage() -> CGImage? { stitcher.makeImage() }

    func isSame(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height, a.bytesPerRow == b.bytesPerRow,
            let da = a.dataProvider?.data, let db = b.dataProvider?.data,
            let pa = CFDataGetBytePtr(da), let pb = CFDataGetBytePtr(db)
        else { return false }
        let length = a.width * a.bitsPerPixel / 8
        // 行末の詰め物は比べない。
        guard CFDataGetLength(da) >= a.bytesPerRow * (a.height - 1) + length,
            CFDataGetLength(db) >= b.bytesPerRow * (b.height - 1) + length
        else { return false }
        return (0..<a.height).allSatisfy { memcmp(pa + $0 * a.bytesPerRow, pb + $0 * b.bytesPerRow, length) == 0 }
    }
}

// MARK: - 範囲の枠

/// 撮っている範囲の外側を囲む細い線。範囲の内側には描かない。
private final class ScrollBorderView: NSView {
    private static let thickness: CGFloat = 2

    static func makePanel(around area: CGRect) -> NSPanel {
        let frame = area.insetBy(dx: -thickness, dy: -thickness)
        let panel = ScrollPanel(frame: frame)
        panel.ignoresMouseEvents = true
        panel.contentView = ScrollBorderView(frame: NSRect(origin: .zero, size: frame.size))
        return panel
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(rect: bounds.insetBy(dx: Self.thickness, dy: Self.thickness)))
        path.windingRule = .evenOdd
        NSColor.controlAccentColor.setFill()
        path.fill()
    }
}

// MARK: - パネル

/// 前面のアプリの入力先を奪わず、どの Space でも手前に出る透明なパネル。
private class ScrollPanel: NSPanel {
    init(frame: NSRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// キーを持たないパネルでも、1 回目のクリックで押せるボタン。
private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 状態・撮れた高さ・「完了」「やめる」を出す小さなパネル。
private final class ScrollControlPanel: ScrollPanel {
    private let status = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let height = NSTextField(labelWithString: "0 px")
    private let onDone: () -> Void
    private let onCancel: () -> Void
    private let prompt: String

    init(automatic: Bool, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onDone = onDone
        self.onCancel = onCancel
        prompt = automatic ? "自動スクロール中…" : "スクロールしてください"
        super.init(frame: .zero)
        hasShadow = true
        ignoresMouseEvents = false

        status.stringValue = prompt
        status.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.stringValue = automatic ? "" : "（自動スクロールにはアクセシビリティの許可が要ります）"
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.isHidden = automatic
        height.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        height.textColor = .secondaryLabelColor

        let texts = NSStackView(views: [status, detail, height])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2

        let cancel = FirstClickButton(title: "やめる", target: self, action: #selector(cancelPressed))
        cancel.toolTip = "Esc"
        let done = FirstClickButton(title: "完了", target: self, action: #selector(donePressed))
        done.toolTip = "Return"
        done.bezelColor = .controlAccentColor

        let row = NSStackView(views: [texts, cancel, done])
        row.orientation = .horizontal
        row.spacing = 8
        row.setCustomSpacing(16, after: texts)
        row.translatesAutoresizingMaskIntoConstraints = false

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: background.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -10),
            row.heightAnchor.constraint(greaterThanOrEqualTo: texts.heightAnchor),
            // 高さの数字が増えてもパネルの幅が足りるように、文字の欄の最小の幅を決めておく。
            texts.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])
        contentView = background
        setContentSize(background.fittingSize)
    }

    func setHeight(_ pixels: Int) {
        height.stringValue = "\(pixels) px"
    }

    /// 手動で速く送りすぎて、繋がる場所が無いとき。
    func showTooFast() {
        status.stringValue = "ゆっくりスクロールしてください"
    }

    /// 繋がったので、元の文言に戻す。
    func showScrollPrompt() {
        status.stringValue = prompt
    }

    /// 範囲の下。入らなければ上、それも無理なら範囲の内側の下端。座標は左下が原点。
    static func origin(size: CGSize, area: CGRect, screen: CGRect, visible: CGRect) -> CGPoint {
        let gap: CGFloat = 8
        let x = min(max(area.midX - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
        var y = area.minY - gap - size.height
        if y < screen.minY {
            y = area.maxY + gap
            if y + size.height > visible.maxY { y = max(area.minY, screen.minY) + gap }
        }
        return CGPoint(x: x, y: y)
    }

    @objc private func donePressed() { onDone() }
    @objc private func cancelPressed() { onCancel() }
}
