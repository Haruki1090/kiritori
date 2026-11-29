import AppKit
import KiritoriCore

// MARK: - 部品

/// SF Symbols のアイコンボタン。選択中はアクセントカラーで塗る。`draw(_:)` だけで描く（窓を出さずに PNG にできる）。
@MainActor
final class IconButton: NSView {
    var symbol: String { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    var pointSize: CGFloat = 14
    private var hovering = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }

    init(symbol: String, tooltip: String) {
        self.symbol = symbol
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 26))
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
        setAccessibilityRole(.button)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 26) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onClick?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        if isSelected {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else if pressed && isEnabled {
            NSColor.labelColor.withAlphaComponent(0.16).setFill()
            path.fill()
        } else if hovering && isEnabled {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            path.fill()
        }
        guard
            let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: pointSize, weight: .regular).applying(.preferringMonochrome()))
        else { return }
        let color: NSColor = isSelected ? .white : (isEnabled ? .labelColor : .tertiaryLabelColor)
        let size = base.size
        let tinted = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            color.set()
            rect.fill(using: .sourceIn)
            return true
        }
        tinted.draw(
            in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}

/// 文字つきのボタン（「完了」など）。`prominent` ならアクセントカラーで塗る。
@MainActor
final class LabelButton: NSView {
    let title: String
    let prominent: Bool
    var onClick: (() -> Void)?
    private var pressed = false { didSet { needsDisplay = true } }

    init(title: String, prominent: Bool, tooltip: String? = nil) {
        self.title = title
        self.prominent = prominent
        super.init(frame: .zero)
        toolTip = tooltip
        setAccessibilityLabel(title)
        setAccessibilityRole(.button)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        widthAnchor.constraint(equalToConstant: ceil(attributedTitle(.white).size().width) + 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    private func attributedTitle(_ color: NSColor) -> NSAttributedString {
        NSAttributedString(
            string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color])
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        if prominent {
            (pressed ? NSColor.controlAccentColor.blended(withFraction: 0.2, of: .black) ?? .controlAccentColor : .controlAccentColor).setFill()
            path.fill()
        } else {
            NSColor.labelColor.withAlphaComponent(pressed ? 0.18 : 0.08).setFill()
            path.fill()
        }
        let text = attributedTitle(prominent ? .white : .labelColor)
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// 色の選択：プリセット 8 色の丸と、カラーパネルを開く丸。
@MainActor
final class ColorSwatchRow: NSView {
    static let diameter: CGFloat = 18
    static let spacing: CGFloat = 6
    var selectedColor: RGBAColor = .red { didSet { needsDisplay = true } }
    var onPick: ((RGBAColor) -> Void)?
    var onOpenPanel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let count = CGFloat(RGBAColor.presets.count + 1)
        widthAnchor.constraint(equalToConstant: count * Self.diameter + (count - 1) * Self.spacing + 8).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        toolTip = "色"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func swatchRect(_ index: Int) -> NSRect {
        NSRect(
            x: 4 + CGFloat(index) * (Self.diameter + Self.spacing), y: (bounds.height - Self.diameter) / 2,
            width: Self.diameter, height: Self.diameter)
    }

    private var customSelected: Bool { !RGBAColor.presets.contains(selectedColor) }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for (i, color) in RGBAColor.presets.enumerated() where swatchRect(i).insetBy(dx: -3, dy: -3).contains(p) {
            onPick?(color)
            return
        }
        if swatchRect(RGBAColor.presets.count).insetBy(dx: -3, dy: -3).contains(p) { onOpenPanel?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, color) in RGBAColor.presets.enumerated() {
            let rect = swatchRect(i)
            let circle = NSBezierPath(ovalIn: rect)
            NSColor(cgColor: color.cgColor)?.setFill()
            circle.fill()
            // 白や黄色が背景に溶けないよう、細い縁を付ける
            NSColor.labelColor.withAlphaComponent(0.28).setStroke()
            circle.lineWidth = 0.75
            circle.stroke()
            if color == selectedColor {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -3.5, dy: -3.5))
                NSColor.controlAccentColor.setStroke()
                ring.lineWidth = 2
                ring.stroke()
            }
        }
        // カラーパネルを開く丸（色環）
        let rect = swatchRect(RGBAColor.presets.count)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        for step in 0..<12 {
            let wedge = NSBezierPath()
            wedge.move(to: center)
            wedge.appendArc(
                withCenter: center, radius: rect.width / 2, startAngle: CGFloat(step) * 30, endAngle: CGFloat(step + 1) * 30)
            wedge.close()
            NSColor(hue: CGFloat(step) / 12, saturation: 0.85, brightness: 0.95, alpha: 1).setFill()
            wedge.fill()
        }
        if customSelected {
            NSColor(cgColor: selectedColor.cgColor)?.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -3.5, dy: -3.5))
            NSColor.controlAccentColor.setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
        NSColor.labelColor.withAlphaComponent(0.28).setStroke()
        let outline = NSBezierPath(ovalIn: rect)
        outline.lineWidth = 0.75
        outline.stroke()
    }
}

/// 「ドラッグして渡す」の取っ手。つかむと、焼き込んだ画像を一時ファイルに書いて、ファイルとして渡す。
@MainActor
final class DragHandleView: NSView, NSDraggingSource {
    /// 焼き込んで一時ファイルに書き、そのファイルと、ドラッグ中に見せる小さな画像を返す。
    var provider: (() async -> (url: URL, preview: NSImage)?)?
    private var task: Task<Void, Never>?
    private var ready: (url: URL, preview: NSImage)?
    private var lastEvent: NSEvent?
    private var wantsDrag = false
    private var started = false
    private var hovering = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 26))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        toolTip = "ドラッグして渡す（Slack やメールなどへ、画像のファイルとして）"
        setAccessibilityLabel("ドラッグして渡す")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        ready = nil
        started = false
        wantsDrag = false
        lastEvent = event
        task?.cancel()
        // つかんだ時点で裏で焼き込みを始める。ドラッグが始まるころには終わっている。
        task = Task { @MainActor [weak self] in
            guard let self, let provider = self.provider else { return }
            let result = await provider()
            guard !Task.isCancelled else { return }
            self.ready = result
            if self.wantsDrag, let event = self.lastEvent { self.begin(with: event) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        lastEvent = event
        wantsDrag = true
        if ready != nil { begin(with: event) }
    }

    private func begin(with event: NSEvent) {
        guard !started, let ready else { return }
        started = true
        let item = NSDraggingItem(pasteboardWriter: ready.url as NSURL)
        let size = ready.preview.size
        let point = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(
            NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
            contents: ready.preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        guard
            let base = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: 14, weight: .regular).applying(.preferringMonochrome()))
        else { return }
        let size = base.size
        let tinted = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceIn)
            return true
        }
        tinted.draw(
            in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
}

// MARK: - ツールバー

/// 上のツールバー。1 段目：ツール・元に戻す・拡大率・コピー・書き出す・取っ手・完了。2 段目：いまのツール（または選択）に効く設定。
@MainActor
final class EditorToolbarView: NSView {
    static let rowHeight: CGFloat = 34
    static let height: CGFloat = rowHeight * 2 + 1

    let model: EditorModel
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onCopy: (() -> Void)?
    var onExport: (() -> Void)?
    var onDone: (() -> Void)?
    var onZoom: ((ZoomChoice) -> Void)?
    var dragProvider: (() async -> (url: URL, preview: NSImage)?)? {
        didSet { dragHandle.provider = dragProvider }
    }

    enum ZoomChoice {
        case fit
        case value(CGFloat)
    }

    private var toolButtons: [EditorTool: IconButton] = [:]
    private let undoButton = IconButton(symbol: "arrow.uturn.backward", tooltip: "元に戻す（⌘Z）")
    private let redoButton = IconButton(symbol: "arrow.uturn.forward", tooltip: "やり直す（⇧⌘Z）")
    private let zoomButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let copyButton = IconButton(symbol: "doc.on.doc", tooltip: "コピー（⌘C）")
    private let exportButton = IconButton(symbol: "square.and.arrow.up", tooltip: "書き出す…（⇧⌘S）")
    private let dragHandle = DragHandleView()
    private let doneButton = LabelButton(title: "完了", prominent: true, tooltip: "保存してコピーして閉じる（⌘Return）")

    private let colorRow = ColorSwatchRow()
    private let widthControl = NSSegmentedControl(labels: ["細", "中", "太"], trackingMode: .selectOne, target: nil, action: nil)
    private let arrowControl = NSSegmentedControl(
        labels: ["塗り", "線", "両側", "曲線"], trackingMode: .selectOne, target: nil, action: nil)
    private let textStyleControl = NSSegmentedControl(
        labels: ["標準", "縁取り", "背景"], trackingMode: .selectOne, target: nil, action: nil)
    private let textSizeControl = NSSegmentedControl(
        labels: ["14", "18", "24", "36"], trackingMode: .selectOne, target: nil, action: nil)
    private let mosaicSlider = NSSlider(value: 8, minValue: 4, maxValue: 24, target: nil, action: nil)
    private let mosaicValue = NSTextField(labelWithString: "8pt")
    private let blurSlider = NSSlider(value: 8, minValue: 4, maxValue: 24, target: nil, action: nil)
    private let blurValue = NSTextField(labelWithString: "8pt")
    private let hint = NSTextField(labelWithString: "ツールを選んで、画像の上をドラッグします")
    private let cropConfirm = LabelButton(title: "確定", prominent: true, tooltip: "切り抜きを確定（Return）")
    private let cropCancel = LabelButton(title: "取り消し", prominent: false, tooltip: "切り抜きを取り消す（Esc）")
    private let cropClear = LabelButton(title: "切り抜きを解除", prominent: false, tooltip: "切り抜きを元に戻す")

    private var groups: [EditorControl: NSView] = [:]
    private var cropGroup = NSStackView()
    private var colorPanelWork: DispatchWorkItem?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        // ドラッグ中は文書が何度も変わるが、ツールバーに関わる変化は選択・設定・履歴・ツール・切り抜き・入力のときだけ。
        model.observe { [weak self] event in
            if case .document = event { return }
            self?.refresh()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        // 2 段の間の薄い線
        NSColor.separatorColor.withAlphaComponent(0.5).setFill()
        NSRect(x: 12, y: 1 + Self.rowHeight, width: bounds.width - 24, height: 0.5).fill()
    }

    // MARK: 組み立て

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func group(_ title: String?, _ control: NSView, spacing: CGFloat = 6) -> NSStackView {
        let views: [NSView] = title.map { [caption($0), control] } ?? [control]
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.alignment = .centerY
        return stack
    }

    private func configure(_ segmented: NSSegmentedControl, action: Selector, tooltip: String) {
        segmented.controlSize = .small
        segmented.segmentStyle = .rounded
        segmented.target = self
        segmented.action = action
        segmented.toolTip = tooltip
        segmented.font = .systemFont(ofSize: 11)
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.segmentDistribution = .fit
    }

    private func build() {
        // 1 段目：ツール
        let tools = NSStackView()
        tools.orientation = .horizontal
        tools.spacing = 1
        for tool in EditorTool.allCases {
            let button = IconButton(symbol: tool.symbol, tooltip: tool.tooltip)
            button.onClick = { [weak self] in self?.model.setTool(tool) }
            toolButtons[tool] = button
            tools.addArrangedSubview(button)
        }

        undoButton.onClick = { [weak self] in self?.onUndo?() }
        redoButton.onClick = { [weak self] in self?.onRedo?() }
        copyButton.onClick = { [weak self] in self?.onCopy?() }
        exportButton.onClick = { [weak self] in self?.onExport?() }
        doneButton.onClick = { [weak self] in self?.onDone?() }

        zoomButton.controlSize = .small
        zoomButton.font = .systemFont(ofSize: 11)
        zoomButton.translatesAutoresizingMaskIntoConstraints = false
        zoomButton.widthAnchor.constraint(equalToConstant: 66).isActive = true
        zoomButton.toolTip = "拡大率（⌘+ ⌘− ⌘0 ⌘1）"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "100%", action: nil, keyEquivalent: ""))  // 先頭は現在の拡大率の表示用
        let fit = NSMenuItem(title: "全体表示", action: #selector(zoomMenu(_:)), keyEquivalent: "")
        fit.target = self
        fit.tag = -1
        menu.addItem(fit)
        for percent in [25, 50, 100, 200, 400, 800] {
            let item = NSMenuItem(title: "\(percent)%", action: #selector(zoomMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = percent
            menu.addItem(item)
        }
        zoomButton.menu = menu

        let right = NSStackView(views: [undoButton, redoButton, zoomButton, copyButton, exportButton, dragHandle, doneButton])
        right.orientation = .horizontal
        right.spacing = 4
        right.alignment = .centerY
        right.setCustomSpacing(10, after: redoButton)
        right.setCustomSpacing(10, after: zoomButton)
        right.setCustomSpacing(10, after: dragHandle)

        let row1 = NSStackView(views: [tools, NSView(), right])
        row1.orientation = .horizontal
        row1.alignment = .centerY
        row1.spacing = 8
        row1.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        row1.distribution = .fill
        row1.views[1].setContentHuggingPriority(.defaultLow, for: .horizontal)
        right.setContentHuggingPriority(.required, for: .horizontal)
        tools.setContentHuggingPriority(.required, for: .horizontal)

        // 2 段目：設定
        colorRow.onPick = { [weak self] color in self?.model.apply(.color(color)) }
        colorRow.onOpenPanel = { [weak self] in self?.openColorPanel() }

        configure(widthControl, action: #selector(widthChanged(_:)), tooltip: "太さ（2・4・7pt）")
        configure(arrowControl, action: #selector(arrowChanged(_:)), tooltip: "矢印の形")
        configure(textStyleControl, action: #selector(textStyleChanged(_:)), tooltip: "文字のスタイル")
        configure(textSizeControl, action: #selector(textSizeChanged(_:)), tooltip: "文字の大きさ（14・18・24・36pt）")

        for (slider, action, tip) in [
            (mosaicSlider, #selector(mosaicChanged(_:)), "モザイクの粗さ（4〜24pt）"),
            (blurSlider, #selector(blurChanged(_:)), "ぼかしの強さ（4〜24pt）"),
        ] {
            slider.controlSize = .small
            slider.target = self
            slider.action = action
            slider.isContinuous = false  // 離したときに 1 手として反映する
            slider.toolTip = tip
            slider.translatesAutoresizingMaskIntoConstraints = false
            slider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        }
        for label in [mosaicValue, blurValue] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
        }

        groups[.color] = group(nil, colorRow)
        groups[.width] = group("太さ", widthControl)
        groups[.arrowStyle] = group("矢印", arrowControl)
        groups[.textStyle] = group("文字", textStyleControl)
        groups[.textSize] = group("大きさ", textSizeControl)
        groups[.mosaic] = group("粗さ", NSStackView(views: [mosaicSlider, mosaicValue]))
        groups[.blur] = group("強さ", NSStackView(views: [blurSlider, blurValue]))

        cropConfirm.onClick = { [weak self] in self?.model.confirmCrop() }
        cropCancel.onClick = { [weak self] in self?.model.cancelCrop() }
        cropClear.onClick = { [weak self] in self?.model.clearCrop() }
        cropGroup = NSStackView(views: [caption("切り抜き"), cropConfirm, cropCancel, cropClear])
        cropGroup.orientation = .horizontal
        cropGroup.spacing = 8
        cropGroup.alignment = .centerY

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let order: [EditorControl] = [.color, .width, .arrowStyle, .textStyle, .textSize, .mosaic, .blur]
        let settingsViews: [NSView] = order.compactMap { groups[$0] } + [cropGroup, hint]
        // 右側の余りは空のビューが受ける（受けないと、設定の部品が右端へ散る）。
        let filler = NSView()
        filler.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        filler.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in settingsViews { view.setContentHuggingPriority(.defaultHigh, for: .horizontal) }
        let row2 = NSStackView(views: settingsViews + [filler])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.distribution = .fill
        row2.spacing = 18
        row2.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 8)
        row2.detachesHiddenViews = true

        let column = NSStackView(views: [row1, row2])
        column.orientation = .vertical
        column.spacing = 0
        column.alignment = .leading
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            row1.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            row2.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            row1.widthAnchor.constraint(equalTo: column.widthAnchor),
            row2.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
    }

    // MARK: 状態の反映

    func refresh() {
        for (tool, button) in toolButtons { button.isSelected = (tool == model.tool) }
        undoButton.isEnabled = model.canUndo
        redoButton.isEnabled = model.canRedo

        let visible = model.visibleControls
        for (control, view) in groups { view.isHidden = !visible.contains(control) }
        let isCrop = model.tool == .crop
        cropGroup.isHidden = !isCrop
        cropClear.isHidden = model.document.crop == nil
        hint.isHidden = !(visible.isEmpty && !isCrop)

        colorRow.selectedColor = model.displayedColor
        widthControl.selectedSegment = model.displayedWidthIndex
        arrowControl.selectedSegment = ArrowStyle.allCases.firstIndex(of: model.displayedArrowStyle) ?? 0
        textStyleControl.selectedSegment = TextStyle.allCases.firstIndex(of: model.displayedTextStyle) ?? 0
        textSizeControl.selectedSegment = model.displayedTextSizeIndex
        mosaicSlider.doubleValue = model.displayedMosaicPt
        mosaicValue.stringValue = "\(Int(model.displayedMosaicPt.rounded()))pt"
        blurSlider.doubleValue = model.displayedBlurPt
        blurValue.stringValue = "\(Int(model.displayedBlurPt.rounded()))pt"
        needsDisplay = true
    }

    func setZoomLabel(_ zoom: CGFloat) {
        zoomButton.menu?.items.first?.title = "\(Int((zoom * 100).rounded()))%"
        zoomButton.selectItem(at: 0)
        zoomButton.needsDisplay = true
    }

    // MARK: 操作

    @objc private func zoomMenu(_ sender: NSMenuItem) {
        onZoom?(sender.tag < 0 ? .fit : .value(CGFloat(sender.tag) / 100))
    }

    @objc private func widthChanged(_ sender: NSSegmentedControl) { model.apply(.width(sender.selectedSegment)) }
    @objc private func arrowChanged(_ sender: NSSegmentedControl) {
        model.apply(.arrowStyle(ArrowStyle.allCases[sender.selectedSegment]))
    }
    @objc private func textStyleChanged(_ sender: NSSegmentedControl) {
        model.apply(.textStyle(TextStyle.allCases[sender.selectedSegment]))
    }
    @objc private func textSizeChanged(_ sender: NSSegmentedControl) { model.apply(.textSize(sender.selectedSegment)) }
    @objc private func mosaicChanged(_ sender: NSSlider) { model.apply(.mosaic(sender.doubleValue.rounded())) }
    @objc private func blurChanged(_ sender: NSSlider) { model.apply(.blur(sender.doubleValue.rounded())) }

    private func openColorPanel() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        panel.color = NSColor(cgColor: model.displayedColor.cgColor) ?? .systemRed
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        let color = RGBAColor(r: Double(rgb.redComponent), g: Double(rgb.greenComponent), b: Double(rgb.blueComponent), a: Double(rgb.alphaComponent))
        // カラーパネルは動かしている間ずっと通知してくる。1 手にまとめるため、止まってから反映する。
        colorPanelWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.model.apply(.color(color)) }
        colorPanelWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
