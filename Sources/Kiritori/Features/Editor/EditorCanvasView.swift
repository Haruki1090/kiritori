import AppKit
import KiritoriCore

/// キャンバス。上から順に
///   余白（システムの背景色）→ 市松模様（透明のある画像だけ）→ 原本（別のレイヤーに 1 回だけ載せる）
///   → 注釈（描き直すのはここだけ）→ 選択の枠・切り抜き枠（画面の pt で描く）→ 文字の入力欄
/// を重ねる。AppKit の座標は y 上向きのまま使い、原本ピクセル（y 下向き）との変換はここで行う。
@MainActor
final class EditorCanvasView: NSView {
    let model: EditorModel
    /// false にすると、レイヤーを使わず `draw(_:)` だけで描く（窓を出さずに PNG にする検証用）。
    let liveLayers: Bool

    private let checker = CheckerView()
    private let clip = PassThroughView()
    private let baseView: BaseImageView
    private let overlay = OverlayView()
    private let chrome = ChromeView()
    private var textView: EditorTextView?
    /// 前回描いた時点の注釈（変わった注釈の周りだけを描き直すため）。
    private var drawnItems: [UUID: Annotation] = [:]
    private var drawnOrder: [UUID] = []
    private var drawnDisplayRect: CGRect = .zero

    /// 等倍（画面上の pt）を 1 とした拡大率。
    private(set) var zoom: CGFloat = 1
    /// 表示範囲の中心を、キャンバスの中心からずらした量（pt、y 下向き）。
    private var pan: CGPoint = .zero
    /// 窓の大きさに合わせて全体表示している間は true。拡大縮小・スクロールをすると false。
    private(set) var fitMode = true
    var onZoomChange: ((CGFloat) -> Void)?

    static let minZoom: CGFloat = 0.05
    static let maxZoom: CGFloat = 32

    init(model: EditorModel, liveLayers: Bool = true) {
        self.model = model
        self.liveLayers = liveLayers
        self.baseView = BaseImageView(image: model.base, live: liveLayers)
        super.init(frame: .zero)
        if liveLayers {
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }
        checker.canvas = self
        overlay.canvas = self
        chrome.canvas = self
        clip.wantsLayer = liveLayers
        if liveLayers { clip.layer?.masksToBounds = true }
        clip.clipsToBounds = true
        clip.addSubview(baseView)
        addSubview(checker)
        addSubview(clip)
        addSubview(overlay)
        addSubview(chrome)
        checker.isHidden = !model.hasTransparency
        model.observe { [weak self] event in self?.handle(event) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.fill()
    }

    // MARK: 座標

    /// 原本 1px が画面で何 pt か。
    var viewScale: CGFloat { zoom / CGFloat(model.scale) }

    /// 表示範囲（原本ピクセル）が画面のどこに出るか。y 下向き（キャンバスの上端が 0）。
    var displayFrameTop: CGRect {
        let r = model.displayRect
        let s = viewScale
        let w = r.width * s
        let h = r.height * s
        let x = (bounds.width - w) / 2 + pan.x
        let y = (bounds.height - h) / 2 + pan.y
        let backing = window?.backingScaleFactor ?? 2
        return CGRect(x: (x * backing).rounded() / backing, y: (y * backing).rounded() / backing, width: w, height: h)
    }

    /// 原本ピクセル → 画面（y 下向き）
    func viewPointTop(_ p: CGPoint) -> CGPoint {
        let f = displayFrameTop
        let r = model.displayRect
        let s = viewScale
        return CGPoint(x: f.minX + (p.x - r.minX) * s, y: f.minY + (p.y - r.minY) * s)
    }

    /// 画面（y 下向き）→ 原本ピクセル
    func imagePoint(fromTop v: CGPoint) -> CGPoint {
        let f = displayFrameTop
        let r = model.displayRect
        let s = max(viewScale, 0.0001)
        return CGPoint(x: r.minX + (v.x - f.minX) / s, y: r.minY + (v.y - f.minY) / s)
    }

    private func toAppKit(_ top: CGRect) -> CGRect {
        CGRect(x: top.minX, y: bounds.height - top.maxY, width: top.width, height: top.height)
    }

    private func eventPointTop(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    // MARK: レイアウト

    override func layout() {
        super.layout()
        checker.frame = bounds
        overlay.frame = bounds
        chrome.frame = bounds
        if fitMode { applyFit() } else { clampPan() }
        layoutLayers()
    }

    private func applyFit() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let r = model.displayRect
        guard r.width > 0, r.height > 0 else { return }
        let s = min(bounds.width / r.width, bounds.height / r.height)
        zoom = min(max(s * CGFloat(model.scale), Self.minZoom), 1)
        pan = .zero
        onZoomChange?(zoom)
    }

    private func layoutLayers() {
        model.viewScale = viewScale
        let frameTop = displayFrameTop
        let r = model.displayRect
        let s = viewScale
        clip.frame = toAppKit(frameTop)
        // 原本は表示範囲に対する位置に置く（クリップで切り抜き範囲だけが見える）
        baseView.frame = CGRect(
            x: -r.minX * s, y: -(CGFloat(model.base.height) - r.maxY) * s,
            width: CGFloat(model.base.width) * s, height: CGFloat(model.base.height) * s)
        baseView.setFilter(pixelated: zoom >= 2)
        checker.needsDisplay = true
        overlay.needsDisplay = true
        chrome.needsDisplay = true
        drawnItems = Dictionary(model.document.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        drawnOrder = model.document.items.map(\.id)
        drawnDisplayRect = model.displayRect
        layoutTextView()
        window?.invalidateCursorRects(for: self)
    }

    private func clampPan() {
        let f = displayFrameTop
        let slack: CGFloat = 40
        let maxX = max((f.width - bounds.width) / 2 + slack, 0)
        let maxY = max((f.height - bounds.height) / 2 + slack, 0)
        pan.x = f.width <= bounds.width ? 0 : min(max(pan.x, -maxX), maxX)
        pan.y = f.height <= bounds.height ? 0 : min(max(pan.y, -maxY), maxY)
    }

    // MARK: 拡大縮小

    func setZoom(_ newZoom: CGFloat, anchorTop: CGPoint? = nil, keepFit: Bool = false) {
        let anchor = anchorTop ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let imagePt = imagePoint(fromTop: anchor)
        zoom = min(max(newZoom, Self.minZoom), Self.maxZoom)
        fitMode = keepFit
        // 拡大縮小の前後で、アンカーの下にある画素が動かないよう pan を直す
        pan = .zero
        let after = viewPointTop(imagePt)
        pan = CGPoint(x: anchor.x - after.x, y: anchor.y - after.y)
        clampPan()
        layoutLayers()
        onZoomChange?(zoom)
    }

    func zoomIn() { setZoom(zoom * 1.25) }
    func zoomOut() { setZoom(zoom / 1.25) }
    func zoomActual() { setZoom(1) }
    func zoomToFit() {
        fitMode = true
        applyFit()
        layoutLayers()
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), anchorTop: eventPointTop(event))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            setZoom(zoom * (1 + event.scrollingDeltaY * 0.01), anchorTop: eventPointTop(event))
            return
        }
        guard displayFrameTop.width > bounds.width || displayFrameTop.height > bounds.height else { return }
        fitMode = false
        pan.x += event.scrollingDeltaX
        pan.y += event.scrollingDeltaY
        clampPan()
        layoutLayers()
    }

    // MARK: モデルの変化

    private func handle(_ event: EditorModel.Event) {
        switch event {
        case .document:
            documentChanged()
            chrome.needsDisplay = true
        case .selection:
            chrome.needsDisplay = true
        case .tool, .crop:
            if fitMode { applyFit() }
            layoutLayers()
        case .settings:
            chrome.needsDisplay = true
        case .textEdit:
            syncTextView()
            overlay.needsDisplay = true
            chrome.needsDisplay = true
        case .history:
            break
        }
    }

    /// 文書が変わったとき、変わった注釈（前と後の両方）の外枠だけを描き直す。
    /// 全体に効くもの（スポットライト・並び順・切り抜き・入力中の文字）は全部描き直す。
    private func documentChanged() {
        let items = model.document.items
        let order = items.map(\.id)
        let display = model.displayRect
        var fullRedraw = (display != drawnDisplayRect) || (order != drawnOrder) || model.editingID != nil
        if display != drawnDisplayRect {
            drawnDisplayRect = display
            if fitMode { applyFit() }
            layoutLayers()
            fullRedraw = true
        }
        var dirty: CGRect?
        func add(_ annotation: Annotation) {
            if case .spotlight = annotation.shape { fullRedraw = true }
            let b = AnnotationGeometry.bounds(of: annotation)
            dirty = dirty.map { $0.union(b) } ?? b
        }
        var current: [UUID: Annotation] = [:]
        for item in items {
            current[item.id] = item
            if drawnItems[item.id] != item {
                add(item)
                if let old = drawnItems[item.id] { add(old) }
            }
        }
        for (id, old) in drawnItems where current[id] == nil { add(old) }
        drawnItems = current
        drawnOrder = order
        if fullRedraw {
            overlay.needsDisplay = true
        } else if let dirty {
            let a = viewPointTop(CGPoint(x: dirty.minX, y: dirty.minY))
            let b = viewPointTop(CGPoint(x: dirty.maxX, y: dirty.maxY))
            let top = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            overlay.setNeedsDisplay(toAppKit(top.insetBy(dx: -4, dy: -4)))
        }
    }

    // MARK: マウス

    private func modifiers(_ event: NSEvent) -> EditorModel.Modifiers {
        var m: EditorModel.Modifiers = []
        if event.modifierFlags.contains(.shift) { m.insert(.shift) }
        if event.modifierFlags.contains(.option) { m.insert(.option) }
        if event.modifierFlags.contains(.command) { m.insert(.command) }
        return m
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        model.viewScale = viewScale
        model.pointerDown(
            imagePoint(fromTop: eventPointTop(event)), mods: modifiers(event), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        model.pointerDragged(imagePoint(fromTop: eventPointTop(event)), mods: modifiers(event))
    }

    override func mouseUp(with event: NSEvent) {
        model.pointerUp(imagePoint(fromTop: eventPointTop(event)), mods: modifiers(event))
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch model.tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    // MARK: キー

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let key = event.charactersIgnoringModifiers ?? ""
        if flags.isEmpty {
            switch event.keyCode {
            case 36, 76:  // Return, Enter
                if model.tool == .crop { model.confirmCrop(); return }
            case 53:  // Esc
                if model.tool == .crop { model.cancelCrop() } else { model.deselect() }
                return
            case 51, 117:  // ⌫, forward delete
                model.deleteSelection()
                return
            case 123, 124, 125, 126:
                let step: Double = event.modifierFlags.contains(.shift) ? 10 : 1
                switch event.keyCode {
                case 123: model.nudge(dx: -step, dy: 0)
                case 124: model.nudge(dx: step, dy: 0)
                case 125: model.nudge(dx: 0, dy: step)
                default: model.nudge(dx: 0, dy: -step)
                }
                return
            default:
                break
            }
            if let tool = EditorTool.forShortcut(key), key.count == 1 {
                model.setTool(tool)
                return
            }
        }
        super.keyDown(with: event)
    }

    // MARK: 文字の入力欄

    private func syncTextView() {
        guard let edit = model.textEdit else {
            if let view = textView {
                textView = nil
                view.removeFromSuperview()
                window?.makeFirstResponder(self)
            }
            return
        }
        if textView == nil {
            let view = EditorTextView(frame: .zero)
            view.onCancel = { [weak self] in self?.model.commitTextEdit() }
            view.onChange = { [weak self] string in
                self?.model.updateTextString(string)
                self?.layoutTextView(restyle: false)
            }
            view.string = edit.string
            textView = view
            addSubview(view)
            layoutTextView()
            window?.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: (edit.string as NSString).length, length: 0))
        }
        layoutTextView()
    }

    /// 入力欄の位置・大きさ・見た目を、いまの拡大率と設定に合わせる。
    /// `restyle` が false のときは大きさと位置だけ直す（文字を打っている最中に、見た目を全文へ掛け直さない。IME の変換を壊さないため）。
    private func layoutTextView(restyle: Bool = true) {
        guard let view = textView, let edit = model.textEdit else { return }
        let s = viewScale
        let fontSize = max(CGFloat(edit.fontSize) * s, 4)
        let boxed = edit.style == .boxed
        let padX = boxed ? CGFloat(edit.fontSize * 0.45) * s : 0
        let padY = boxed ? CGFloat(edit.fontSize * 0.25) * s : 0
        let lineHeight = CGFloat(AnnotationGeometry.textSize("あ", fontSize: edit.fontSize, style: .plain).height) * s
        let contrast: NSColor = edit.color.isLight ? .black : .white
        let textColor = boxed ? contrast : NSColor(cgColor: edit.color.cgColor) ?? .labelColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        if restyle && !view.hasMarkedText() {
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            view.font = font
            view.textColor = textColor
            view.insertionPointColor = textColor
            view.defaultParagraphStyle = paragraph
            view.typingAttributes = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
            if let storage = view.textStorage {
                storage.addAttributes(
                    [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph],
                    range: NSRange(location: 0, length: storage.length))
            }
            view.textContainerInset = NSSize(width: padX, height: padY)
            view.textContainer?.lineFragmentPadding = 0
            view.drawsBackground = true
            if boxed {
                view.backgroundColor = NSColor(cgColor: edit.color.cgColor) ?? .clear
            } else {
                view.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.35)
            }
        }
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        let used = view.layoutManager?.usedRect(for: view.textContainer!) ?? .zero
        let width = max(used.width + padX * 2 + 6, fontSize * 2)
        let height = max(used.height, lineHeight) + padY * 2
        let origin = viewPointTop(edit.origin)
        view.frame = toAppKit(CGRect(x: origin.x, y: origin.y, width: width, height: height))
    }

    /// いま出ている文字の入力欄（検証用）。
    var activeTextView: EditorTextView? { textView }

    // MARK: 注釈の描画（キャンバスの描き直し 1 回ぶん）

    /// 注釈だけを描く。ctx は AppKit の普通の ctx（y 上向き、原点は左下、単位は pt）で、大きさは `bounds`。
    /// 原本は描かない（別のレイヤーに載っている）。画面の `OverlayView` と、検証用の時間の計測が同じ関数を使う。
    func drawOverlay(in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)  // ここから y 下向きの画面座標
        let frame = displayFrameTop
        let r = model.displayRect
        let s = viewScale
        ctx.clip(to: frame)
        ctx.translateBy(x: frame.minX - r.minX * s, y: frame.minY - r.minY * s)
        ctx.scaleBy(x: s, y: s)  // ここから原本ピクセル
        let backing = window?.backingScaleFactor ?? 2
        // 拡大して見るときはピクセルをぼかさない。縮小のときは速さのため軽い補間で足りる（モザイクは元々ブロック）。
        ctx.interpolationQuality = s * backing >= 2 ? .none : .low
        var skipping: Set<UUID> = []
        if let id = model.editingID { skipping.insert(id) }
        AnnotationRenderer.drawAnnotations(
            model.document, base: model.base, in: ctx, cache: model.effectCache, skipping: skipping)
        ctx.restoreGState()
    }

    // MARK: 選択の枠（画面の pt で描く）

    func drawChrome(in ctx: CGContext) {
        let accent = NSColor.controlAccentColor
        func rectTop(_ r: CGRect) -> CGRect {
            let a = viewPointTop(CGPoint(x: r.minX, y: r.minY))
            let b = viewPointTop(CGPoint(x: r.maxX, y: r.maxY))
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        }
        func dot(_ p: CGPoint, circle: Bool) {
            let v = viewPointTop(p)
            let box = CGRect(x: v.x - 4.5, y: v.y - 4.5, width: 9, height: 9)
            let path = circle ? NSBezierPath(ovalIn: box) : NSBezierPath(roundedRect: box, xRadius: 1.5, yRadius: 1.5)
            NSColor.white.setFill()
            path.fill()
            accent.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }

        if model.tool == .crop {
            let frame = rectTop(model.cropFrame ?? model.fullRect)
            let full = rectTop(model.fullRect)
            // 枠の外は暗く
            NSColor.black.withAlphaComponent(0.55).setFill()
            let dim = NSBezierPath(rect: full)
            dim.append(NSBezierPath(rect: frame))
            dim.windingRule = .evenOdd
            dim.fill()
            NSColor.white.setStroke()
            let outline = NSBezierPath(rect: frame)
            outline.lineWidth = 1.5
            outline.stroke()
            // 三分割の目安線
            NSColor.white.withAlphaComponent(0.45).setStroke()
            let grid = NSBezierPath()
            for i in 1...2 {
                let x = frame.minX + frame.width * CGFloat(i) / 3
                let y = frame.minY + frame.height * CGFloat(i) / 3
                grid.move(to: CGPoint(x: x, y: frame.minY)); grid.line(to: CGPoint(x: x, y: frame.maxY))
                grid.move(to: CGPoint(x: frame.minX, y: y)); grid.line(to: CGPoint(x: frame.maxX, y: y))
            }
            grid.lineWidth = 0.5
            grid.stroke()
            if let rect = model.cropFrame {
                let proxy = Annotation(shape: .rectangle(rect: rect, filled: false), color: .red, lineWidth: 1)
                for handle in AnnotationGeometry.handles(of: proxy) { dot(handle.point, circle: false) }
                let label = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))" as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
                ]
                let size = label.size(withAttributes: attributes)
                let box = CGRect(
                    x: frame.minX, y: max(frame.minY - size.height - 8, 2), width: size.width + 10, height: size.height + 4)
                NSColor.black.withAlphaComponent(0.7).setFill()
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
                label.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2), withAttributes: attributes)
            }
            return
        }

        for item in model.selectedAnnotations {
            let isLinear: Bool
            switch item.shape {
            case .arrow, .line: isLinear = true
            default: isLinear = false
            }
            if !isLinear {
                let box = rectTop(AnnotationGeometry.bounds(of: item)).insetBy(dx: -1, dy: -1)
                accent.setStroke()
                let path = NSBezierPath(rect: box)
                path.lineWidth = 1
                if model.selection.count > 1 || AnnotationGeometry.handles(of: item).isEmpty {
                    path.setLineDash([4, 3], count: 2, phase: 0)
                }
                path.stroke()
            }
        }
        if model.selection.count == 1, let item = model.selectedAnnotations.first {
            let handles = AnnotationGeometry.handles(of: item)
            // 線・矢印は端点と曲線の中点を結ぶ細い線を引いて、つかむ場所が分かるようにする
            for handle in handles { dot(handle.point, circle: handle.id >= 8 || isLine(item)) }
        }
        if let marquee = model.marquee {
            let box = rectTop(marquee)
            accent.withAlphaComponent(0.12).setFill()
            box.fill()
            accent.setStroke()
            let path = NSBezierPath(rect: box)
            path.lineWidth = 1
            path.stroke()
        }
        if let edit = model.textEdit, let view = textView {
            _ = edit
            let box = CGRect(
                x: view.frame.minX, y: bounds.height - view.frame.maxY, width: view.frame.width, height: view.frame.height
            ).insetBy(dx: -3, dy: -3)
            accent.setStroke()
            let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            path.lineWidth = 1
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.stroke()
        }
    }

    private func isLine(_ item: Annotation) -> Bool {
        switch item.shape {
        case .arrow, .line: return true
        default: return false
        }
    }

}

// MARK: - 部品

/// クリックを通す（下にあるキャンバスが受ける）ビュー。原本をクリップする入れ物に使う。
@MainActor
private final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 市松模様（透明のある画像の下）。
@MainActor
private final class CheckerView: NSView {
    weak var canvas: EditorCanvasView?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, !isHidden else { return }
        if canvas.liveLayers { NSGraphicsContext.current?.cgContext.clear(dirtyRect) }
        let frame = canvas.displayFrameTop
        let top = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
        let area = CGRect(x: top.minX, y: bounds.height - top.maxY, width: top.width, height: top.height)
            .intersection(bounds).intersection(dirtyRect)
        guard !area.isEmpty else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let light = dark ? NSColor(white: 0.34, alpha: 1) : NSColor(white: 0.98, alpha: 1)
        let shade = dark ? NSColor(white: 0.26, alpha: 1) : NSColor(white: 0.84, alpha: 1)
        light.setFill()
        area.fill()
        shade.setFill()
        let size: CGFloat = 8
        // 画像の左上を起点に市松を並べる（拡大縮小しても模様は画面の大きさのまま）
        let startX = floor((area.minX - top.minX) / size)
        let endX = ceil((area.maxX - top.minX) / size)
        let topY = bounds.height - top.minY  // 画像の上端（y 上向き）
        let startRow = floor((topY - area.maxY) / size)
        let endRow = ceil((topY - area.minY) / size)
        guard startX < endX, startRow < endRow else { return }
        NSGraphicsContext.current?.cgContext.saveGState()
        NSBezierPath(rect: area).addClip()
        for row in Int(startRow)..<Int(endRow) {
            for col in Int(startX)..<Int(endX) where (row + col) % 2 != 0 {
                CGRect(x: top.minX + CGFloat(col) * size, y: topY - CGFloat(row + 1) * size, width: size, height: size).fill()
            }
        }
        NSGraphicsContext.current?.cgContext.restoreGState()
    }
}

/// 原本。レイヤーの contents に 1 回だけ載せ、拡大縮小・移動は GPU に任せる。
@MainActor
private final class BaseImageView: NSView {
    let image: CGImage
    let live: Bool
    private var pixelated = false

    init(image: CGImage, live: Bool) {
        self.image = image
        self.live = live
        super.init(frame: .zero)
        if live {
            wantsLayer = true
            layer?.contentsGravity = .resize
            layer?.minificationFilter = .trilinear
            layer?.magnificationFilter = .linear
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { live }

    override func updateLayer() {
        layer?.contents = image
    }

    func setFilter(pixelated: Bool) {
        self.pixelated = pixelated
        layer?.magnificationFilter = pixelated ? .nearest : .linear
        needsDisplay = true
    }

    /// レイヤーを使わないとき（検証用）の描き方。
    override func draw(_ dirtyRect: NSRect) {
        guard !live, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = pixelated ? .none : .high
        ctx.draw(image, in: bounds)
        ctx.restoreGState()
    }
}

/// 注釈だけを描くビュー。
@MainActor
private final class OverlayView: NSView {
    weak var canvas: EditorCanvasView?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
        // レイヤーを使うときは、このビュー自身の層に描くので、描き直す範囲は先に透明に戻す（前の絵を残さない）。
        if canvas.liveLayers { ctx.clear(dirtyRect) }
        canvas.drawOverlay(in: ctx)
    }
}

/// 選択のハンドル・切り抜き枠・囲み選択の矩形。
@MainActor
private final class ChromeView: NSView {
    weak var canvas: EditorCanvasView?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
        if canvas.liveLayers { ctx.clear(dirtyRect) }
        // 画面座標（y 下向き）で描く。文字も正しい向きで出るよう、flipped の描画コンテキストに差し替える。
        let saved = NSGraphicsContext.current
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        canvas.drawChrome(in: ctx)
        ctx.restoreGState()
        NSGraphicsContext.current = saved
    }
}

/// 文字の入力欄。Esc で確定する。
@MainActor
final class EditorTextView: NSTextView {
    var onCancel: (() -> Void)?
    var onChange: ((String) -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configure()
    }

    /// 組版の仕組みごと作る（`textContainer: nil` だと組版の仕組みが無い入力欄になってしまう）。
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func configure() {
        isRichText = false
        allowsUndo = true
        isHorizontallyResizable = true
        isVerticallyResizable = true
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func didChangeText() {
        super.didChangeText()
        onChange?(string)
    }
}
