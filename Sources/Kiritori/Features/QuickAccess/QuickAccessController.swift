import AppKit
import Carbon.HIToolbox
import Combine
import KiritoriCore

/// 画面に出ているカード 1 枚ぶんの状態。
@MainActor
final class QuickAccessCard {
    let id: String
    let panel: QuickAccessPanel
    let view: QuickAccessCardView
    let size: CGSize
    let displayID: CGDirectDisplayID
    var isHovering = false
    var isClosing = false
    var autoCloseWork: DispatchWorkItem?
    /// 自動で閉じるまでの残り秒数と、数え始めた時刻。
    var remaining: TimeInterval = 0
    var countingSince: Date?
    /// カーソルが載っている間だけ登録するショートカットの番号。
    var hotKeyTokens: [UInt32] = []
    /// ショートカットを登録している間、カーソルがまだ上にあるかを見張る。
    var hoverWatch: Timer?

    init(id: String, panel: QuickAccessPanel, view: QuickAccessCardView, size: CGSize, displayID: CGDirectDisplayID) {
        self.id = id
        self.panel = panel
        self.view = view
        self.size = size
        self.displayID = displayID
    }
}

/// 撮った直後に画面の隅へ出すサムネイル。
@MainActor
final class QuickAccessController {
    static let shared = QuickAccessController()

    static let maxCards = 5
    static let rememberedClosed = 10
    static let screenInset: CGFloat = 16
    static let gap: CGFloat = 8
    static let slideDuration: TimeInterval = 0.2

    /// 検証用。true の間は窓を画面に出さない（`quickaccess-timing` が使う）。
    static var headless = false

    /// 新しいものが先頭（隅にいちばん近い）。
    private(set) var cards: [QuickAccessCard] = []
    private var recentlyClosed: [String] = []
    private var subscriptions = Set<AnyCancellable>()

    private init() {
        // ライブラリから消えた件のカードは閉じる。
        Library.shared.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                let alive = Set(items.map(\.id))
                MainActor.assumeIsolated { self?.closeCards(notIn: alive) }
            }
            .store(in: &subscriptions)
        // 注釈を保存したら、出ているカードの絵も新しい画像にする（モザイク前の絵を残さない）。
        NotificationCenter.default.publisher(for: Library.imageDidChange)
            .sink { [weak self] note in
                let id = note.userInfo?["id"] as? String
                MainActor.assumeIsolated {
                    guard let self, let id, let card = self.cards.first(where: { $0.id == id }),
                        let image = Library.shared.image(for: id)
                    else { return }
                    card.view.replaceImage(ImageCodec.scaled(image, maxPixel: 640))
                }
            }
            .store(in: &subscriptions)
        // 隅の設定が変わったら並べ直す。
        NotificationCenter.default.publisher(for: Preferences.didChange)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.layout(animated: true) } }
            .store(in: &subscriptions)
    }

    // MARK: 準備

    private var prewarmed = false

    /// 最初の 1 枚を出すときに AppKit の初回の読み込み（窓・ビュー・SF Symbols）で待たされないよう、
    /// 画面に出さない見本を 1 つ作って捨てる。起動後の手の空いたときに 1 回呼んでおくとよい（呼ばなくても動く）。
    func prewarm() {
        guard !prewarmed else { return }
        prewarmed = true
        guard
            let ctx = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let image = ctx.makeImage()
        else { return }
        let size = QuickAccessCardView.minSize
        let view = QuickAccessCardView(itemID: "", image: image, pixelWidth: 1, pixelHeight: 1, size: size)
        view.buildControlsIfNeeded()
        let panel = QuickAccessPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.contentView = view
        _ = NSScreen.underMouse
    }

    // MARK: 出す

    /// ライブラリの 1 件をサムネイルとして出す。撮影の直後にメインスレッドで呼ばれるので、すぐ返す。
    func present(itemID: String) {
        present(itemID: itemID, preferThumbnailFile: false)
    }

    private func present(itemID: String, preferThumbnailFile: Bool) {
        guard let record = Library.shared.item(itemID) else { return }
        // すでに出ていれば、隅にいちばん近い位置へ移すだけ。
        if let index = cards.firstIndex(where: { $0.id == itemID }) {
            let card = cards.remove(at: index)
            cards.insert(card, at: 0)
            layout(animated: true)
            return
        }
        guard let image = cardImage(for: itemID, preferThumbnailFile: preferThumbnailFile) else { return }

        let screen = NSScreen.underMouse ?? NSScreen.main
        let size = QuickAccessCardView.cardSize(forPointSize: record.pointSize)
        let card = makeCard(record: record, image: image, size: size, screen: screen)
        cards.insert(card, at: 0)

        // 6 枚目が来たら、いちばん古いものを閉じる。
        while cards.filter({ !$0.isClosing }).count > Self.maxCards, let oldest = cards.last(where: { !$0.isClosing }) {
            close(oldest)
        }

        if Self.headless {
            layout(animated: false)
        } else {
            // 画面の端の側から滑り込ませる。先に置き場所を決めてから出す。
            let target = targetFrames()[ObjectIdentifier(card)] ?? NSRect(origin: .zero, size: size)
            var start = target
            let toLeft = Self.isLeft(Preferences.overlayCorner)
            start.origin.x += (toLeft ? -1 : 1) * (size.width + Self.screenInset)
            card.panel.setFrame(start, display: false)
            card.panel.alphaValue = 0
            card.panel.orderFrontRegardless()
            layout(animated: true)
        }
        scheduleAutoClose(card, seconds: nil)

        // 操作ボタンは、窓が出たあとの手の空いたときに作っておく（初めてカーソルを載せたときに待たせない）。
        let controlsView = card.view
        DispatchQueue.main.async { MainActor.assumeIsolated { controlsView.buildControlsIfNeeded() } }

        // 撮った直後の画像は大きいので、見せている間に小さくして差し替える（メインを待たせない）。
        let view = card.view
        DispatchQueue.global(qos: .userInitiated).async {
            let small = ImageCodec.scaled(image, maxPixel: 640)
            guard small !== image else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { view.replaceImage(small) } }
        }
    }

    /// 直前に閉じたカードを 1 枚ずつもう一度出す（10 件まで覚える。ライブラリにまだある件だけ）。
    func restoreRecentlyClosed() {
        let alive = Set(Library.shared.items.map(\.id))
        let shown = Set(cards.map(\.id))
        recentlyClosed.removeAll { !alive.contains($0) }
        guard let id = recentlyClosed.first(where: { !shown.contains($0) }) else {
            Toast.show("戻せるサムネイルがありません", symbol: "exclamationmark.circle")
            return
        }
        recentlyClosed.removeAll { $0 == id }
        present(itemID: id, preferThumbnailFile: true)
    }

    /// カードに載せる画像。撮った直後はメモリから返るので、ファイルは待たない。
    /// 閉じたあとの復元は、ディスクの大きな原本を読まずに縮小画像（thumb.jpg）を使う。
    private func cardImage(for id: String, preferThumbnailFile: Bool) -> CGImage? {
        if preferThumbnailFile, !Library.shared.isSaving(id), !Library.shared.hasMemoryOnlyState(id),
            let thumb = ImageCodec.load(Library.shared.store.thumbURL(id))
        {
            return thumb
        }
        return Library.shared.image(for: id)
    }

    private func makeCard(record: ShotRecord, image: CGImage, size: CGSize, screen: NSScreen?) -> QuickAccessCard {
        let view = QuickAccessCardView(
            itemID: record.id, image: image, pixelWidth: record.pixelWidth, pixelHeight: record.pixelHeight, size: size)
        let panel = QuickAccessPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = view
        ScreenCapturer.shared.excludeFromCapture(panel)

        let card = QuickAccessCard(
            id: record.id, panel: panel, view: view, size: size, displayID: screen?.displayID ?? 0)
        view.swipeDirection = Self.isLeft(Preferences.overlayCorner) ? -1 : 1
        view.onAction = { [weak self, weak card] action in
            guard let self, let card else { return }
            self.perform(action, on: card)
        }
        view.onHover = { [weak self, weak card] hovering in
            guard let self, let card else { return }
            self.hoverChanged(card, hovering)
        }
        view.onSwipe = { [weak self, weak card] phase, amount in
            guard let self, let card else { return }
            self.swipe(card, phase: phase, amount: amount)
        }
        view.onDragEnded = { [weak self, weak card] dropped in
            guard dropped, let self, let card else { return }
            self.close(card)
        }
        panel.keyHandler = { [weak self, weak card] event in
            guard let self, let card else { return false }
            return self.handleKey(event, on: card)
        }
        return card
    }

    // MARK: 並べる

    static func isLeft(_ corner: OverlayCorner) -> Bool { corner == .bottomLeft || corner == .topLeft }
    static func isBottom(_ corner: OverlayCorner) -> Bool { corner == .bottomLeft || corner == .bottomRight }

    /// 各カードの置き場所（画面ごとに、隅から 8pt 間隔で積む）。閉じかけのものは含めない。
    func targetFrames() -> [ObjectIdentifier: NSRect] {
        let corner = Preferences.overlayCorner
        let left = Self.isLeft(corner), bottom = Self.isBottom(corner)
        var frames: [ObjectIdentifier: NSRect] = [:]
        var cursors: [CGDirectDisplayID: CGFloat] = [:]
        for card in cards where !card.isClosing {
            let screen = NSScreen.withDisplayID(card.displayID) ?? NSScreen.main
            let area = (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
                .insetBy(dx: Self.screenInset, dy: Self.screenInset)
            let key = screen?.displayID ?? 0
            let cursor = cursors[key] ?? (bottom ? area.minY : area.maxY)
            let x = left ? area.minX : area.maxX - card.size.width
            let y = bottom ? cursor : cursor - card.size.height
            frames[ObjectIdentifier(card)] = NSRect(x: x, y: y, width: card.size.width, height: card.size.height)
            cursors[key] = bottom ? cursor + card.size.height + Self.gap : cursor - card.size.height - Self.gap
        }
        return frames
    }

    func layout(animated: Bool) {
        let frames = targetFrames()
        let direction: CGFloat = Self.isLeft(Preferences.overlayCorner) ? -1 : 1
        for card in cards { card.view.swipeDirection = direction }
        let animate = animated && !Self.headless
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Self.slideDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                for card in cards where !card.isClosing {
                    guard let frame = frames[ObjectIdentifier(card)] else { continue }
                    card.panel.animator().setFrame(frame, display: true)
                    card.panel.animator().alphaValue = 1
                }
            }
        } else {
            for card in cards where !card.isClosing {
                guard let frame = frames[ObjectIdentifier(card)] else { continue }
                card.panel.setFrame(frame, display: false)
                card.panel.alphaValue = 1
            }
        }
    }

    // MARK: 閉じる

    func close(_ card: QuickAccessCard, remember: Bool = true) {
        guard !card.isClosing else { return }
        card.isClosing = true
        card.autoCloseWork?.cancel()
        unregisterHotKeys(for: card)
        if remember {
            recentlyClosed.removeAll { $0 == card.id }
            recentlyClosed.insert(card.id, at: 0)
            if recentlyClosed.count > Self.rememberedClosed {
                recentlyClosed.removeLast(recentlyClosed.count - Self.rememberedClosed)
            }
        }
        cards.removeAll { $0 === card }
        layout(animated: true)
        fadeOut(card)
    }

    private func fadeOut(_ card: QuickAccessCard) {
        let panel = card.panel
        if Self.headless || !panel.isVisible {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 0
            },
            completionHandler: {
                panel.orderOut(nil)
            })
    }

    private func closeCards(notIn alive: Set<String>) {
        for card in cards where !alive.contains(card.id) {
            close(card, remember: false)
        }
        recentlyClosed.removeAll { !alive.contains($0) }
    }

    // MARK: 自動で閉じる

    private func scheduleAutoClose(_ card: QuickAccessCard, seconds: TimeInterval?) {
        card.autoCloseWork?.cancel()
        let configured = TimeInterval(Preferences.overlayAutoCloseSeconds)
        guard configured >= 1 else { return }
        let wait = max(1, seconds ?? configured)
        card.remaining = wait
        card.countingSince = Date()
        let work = DispatchWorkItem { [weak self, weak card] in
            guard let self, let card else { return }
            MainActor.assumeIsolated { self.close(card) }
        }
        card.autoCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func hoverChanged(_ card: QuickAccessCard, _ hovering: Bool) {
        card.isHovering = hovering
        if hovering {
            // カーソルが載っている間は数えない。
            if let since = card.countingSince {
                card.remaining = max(1, card.remaining - Date().timeIntervalSince(since))
            }
            card.autoCloseWork?.cancel()
            card.countingSince = nil
            if !Self.headless { registerHotKeys(for: card) }
        } else {
            unregisterHotKeys(for: card)
            if card.autoCloseWork != nil, !card.isClosing { scheduleAutoClose(card, seconds: card.remaining) }
        }
    }

    /// カーソルが載っている間だけ、⌘C などをこのカードの操作として受ける。
    /// パネルをキーウィンドウにすると前面のアプリの入力先を奪ってしまうので、
    /// 一時的なグローバルショートカットとして登録し、カーソルが離れたら外す。
    private func registerHotKeys(for card: QuickAccessCard) {
        unregisterHotKeys(for: card)
        let command = UInt32(cmdKey)
        let bindings: [(UInt32, UInt32, QuickAccessCardView.Action)] = [
            (53, 0, .close),  // Esc
            (13, command, .close),  // ⌘W
            (8, command, .copy),  // ⌘C
            (1, command, .save),  // ⌘S
            (14, command, .annotate),  // ⌘E
            (35, command, .pin),  // ⌘P
        ]
        for (keyCode, modifiers, action) in bindings {
            let token = HotKeyCenter.shared.registerRaw(keyCode: keyCode, modifiers: modifiers) { [weak self, weak card] in
                guard let self, let card, card.isHovering, !card.isClosing else { return }
                self.perform(action, on: card)
            }
            if let token { card.hotKeyTokens.append(token) }
        }
        // カーソルが離れた通知が来ないことがある（カードが動いた、Space を切り替えた、など）。
        // 登録が残ると前面のアプリで ⌘C が効かなくなるので、実際の位置を見て外す。
        card.hoverWatch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak card] _ in
            MainActor.assumeIsolated {
                guard let self, let card else { return }
                let inside = card.panel.isVisible && card.panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
                if !inside { self.unregisterHotKeys(for: card) }
            }
        }
    }

    /// カードの一時ショートカットを全部外す。範囲選択を始めるときに呼ぶ
    /// （カーソルがカードの上にあるまま選択を始めても、Esc や ⌘C をカードが取らないように）。
    func suspendHotKeys() {
        for card in cards { unregisterHotKeys(for: card) }
    }

    private func unregisterHotKeys(for card: QuickAccessCard) {
        card.hoverWatch?.invalidate()
        card.hoverWatch = nil
        for token in card.hotKeyTokens { HotKeyCenter.shared.unregister(token) }
        card.hotKeyTokens.removeAll()
    }

    // MARK: 操作

    private func perform(_ action: QuickAccessCardView.Action, on card: QuickAccessCard) {
        let id = card.id
        switch action {
        case .copy:
            Task { @MainActor [weak card] in
                // 注釈を保存している途中なら、終わるのを待ってから渡す。
                guard let image = await Library.shared.settledImage(for: id), let item = Library.shared.item(id) else {
                    Toast.show("コピーできませんでした", symbol: "exclamationmark.triangle.fill")
                    return
                }
                Clipboard.copy(image: image, scale: item.scale)
                card?.view.flashCopied()
            }
        case .save:
            Task { @MainActor [weak self, weak card] in
                guard let url = await Library.shared.export(id) else {
                    Toast.show("保存できませんでした", symbol: "exclamationmark.triangle.fill")
                    return
                }
                Toast.show("\(url.lastPathComponent) を保存しました", symbol: "square.and.arrow.down.fill")
                if let self, let card { self.close(card) }
            }
        case .annotate:
            EditorController.shared.open(itemID: id)
            close(card)
        case .pin:
            PinController.shared.pin(itemID: id)
            close(card)
        case .close:
            close(card)
        }
    }

    /// カーソルが載っている間のキー。処理したら true。
    private func handleKey(_ event: NSEvent, on card: QuickAccessCard) -> Bool {
        guard card.isHovering, !card.isClosing else { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if mods.isEmpty, event.keyCode == 53 {  // Esc
            perform(.close, on: card)
            return true
        }
        guard mods == .command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "c": perform(.copy, on: card)
        case "s": perform(.save, on: card)
        case "e": perform(.annotate, on: card)
        case "p": perform(.pin, on: card)
        case "w": perform(.close, on: card)
        default: return false
        }
        return true
    }

    // MARK: スワイプ

    /// 指に合わせてカードを画面の端のほうへ動かす。十分動かして離したら閉じる。
    private func swipe(_ card: QuickAccessCard, phase: CardSwipePhase, amount: CGFloat) {
        guard !card.isClosing, let home = targetFrames()[ObjectIdentifier(card)] else { return }
        let toLeft = Self.isLeft(Preferences.overlayCorner)
        let travel = max(0, amount)  // 端へ向かう分だけ（逆向きは動かさない）
        let sign: CGFloat = toLeft ? -1 : 1
        switch phase {
        case .changed:
            var f = home
            f.origin.x += sign * travel
            card.panel.setFrame(f, display: true)
            card.panel.alphaValue = max(0.3, 1 - travel / 240)
        case .ended:
            if travel >= 60 {
                close(card)  // 動かした位置からフェードして消える
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.15
                    card.panel.animator().setFrame(home, display: true)
                    card.panel.animator().alphaValue = 1
                }
            }
        }
    }
}
