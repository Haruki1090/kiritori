import AppKit
import KiritoriCore

/// エディタ 1 件ぶんの状態と操作。画面（NSView）には依存しない。
/// 座標はすべて原本のピクセル・左上原点・y 下向き。マウスの処理は「押した点・動かした点・離した点」を
/// 受け取る `pointerDown` / `pointerDragged` / `pointerUp` に集めてあり、検証用の命令からも同じ関数で呼ぶ。
@MainActor
final class EditorModel {
    struct Modifiers: OptionSet {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let command = Modifiers(rawValue: 4)
    }

    enum Event {
        case document, selection, tool, settings, textEdit, crop, history
    }

    /// 文字の入力中の状態。確定するまでは文書には入らない（既存の文字を直すときは `skipping` で描画から外す）。
    struct TextEdit {
        var id: UUID
        var origin: CGPoint
        var string: String
        var color: RGBAColor
        var fontSize: Double
        var style: TextStyle
        var lineWidth: Double
        var isNew: Bool
    }

    enum SettingChange {
        case color(RGBAColor)
        case width(Int)
        case arrowStyle(ArrowStyle)
        case textStyle(TextStyle)
        case textSize(Int)
        case mosaic(Double)
        case blur(Double)
    }

    private enum Drag {
        case none
        case creating(start: CGPoint, id: UUID, tool: EditorTool, points: [CGPoint], created: Bool)
        case moving(start: CGPoint, originals: [UUID: Annotation])
        case resizing(handle: Handle, original: Annotation)
        case marquee(start: CGPoint, base: [UUID])
        case cropNew(start: CGPoint, before: CGRect)
        case cropResize(handle: Handle, original: CGRect)
    }

    /// 小さすぎるドラッグ（原本ピクセル）。これ未満なら何も作らない。
    static let minimumDrag: CGFloat = 4

    let itemID: String
    let base: CGImage
    /// 画面の倍率（Retina なら 2）。pt の値にこれを掛けるとピクセルになる。
    let scale: Double
    let effectCache = EffectCache()
    let hasTransparency: Bool

    private(set) var document: AnnotationDocument {
        didSet { notify(.document) }
    }
    private(set) var savedDocument: AnnotationDocument
    private var undoStack: [AnnotationDocument] = []
    private var redoStack: [AnnotationDocument] = []
    private(set) var selection: [UUID] = [] {
        didSet { notify(.selection) }
    }
    private(set) var tool: EditorTool = .select
    private(set) var textEdit: TextEdit?
    /// 切り抜きツール中の枠（原本ピクセル）。
    private(set) var cropFrame: CGRect?
    /// 囲み選択の矩形。
    private(set) var marquee: CGRect?
    var settings: EditorToolSettings
    /// false なら設定の変更を Preferences に書かない（検証用）。
    var persistsSettings = true
    /// 画面の拡大率（原本 1px が何 pt か）。当たり判定の余裕とハンドルの大きさに使う。
    var viewScale: CGFloat = 1

    private var drag: Drag = .none
    private var transactionBase: AnnotationDocument?
    private var observers: [(Event) -> Void] = []

    init(itemID: String, base: CGImage, scale: Double, document: AnnotationDocument, settings: EditorToolSettings) {
        self.itemID = itemID
        self.base = base
        self.scale = max(scale, 0.1)
        self.document = document
        self.savedDocument = document
        self.settings = settings
        self.hasTransparency = Self.detectTransparency(base)
    }

    func observe(_ handler: @escaping (Event) -> Void) { observers.append(handler) }
    private func notify(_ event: Event) { for o in observers { o(event) } }

    // MARK: 表示範囲

    var fullRect: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }
    /// 画面に出す範囲。切り抜きツール以外では、切り抜いた範囲だけ。
    var displayRect: CGRect {
        if tool == .crop { return fullRect }
        return document.crop.map { $0.intersection(fullRect) }.flatMap { $0.isEmpty ? nil : $0 } ?? fullRect
    }

    var isDirty: Bool { needsSave || document != savedDocument }
    /// 文書は開いたときのままでも、ディスクに書けていない（前回の保存が失敗した）とき true。
    private(set) var needsSave = false
    func markNeedsSave() { needsSave = true }
    /// `saved` は、実際に保存した時点の文書。保存している間に編集が進んでいれば、変更ありのままになる。
    func markSaved(_ saved: AnnotationDocument? = nil) {
        savedDocument = saved ?? document
        needsSave = false
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var editingID: UUID? { textEdit?.id }
    var hasContent: Bool { !document.items.isEmpty || document.crop != nil }

    private static func detectTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, let data = image.dataProvider?.data,
            let bytes = CFDataGetBytePtr(data)
        else { return true }
        // アルファの位置は、アルファの並び（先頭／末尾）とバイト順で決まる。
        // 例：BGRA（premultipliedFirst + 32bit リトルエンディアン、撮影直後の画像に多い）は 4 バイト目、ARGB は 1 バイト目。
        let alphaFirst = image.alphaInfo == .premultipliedFirst || image.alphaInfo == .first
        let little = image.bitmapInfo.contains(.byteOrder32Little)
        let offset = (alphaFirst != little) ? 0 : 3
        let rowBytes = image.bytesPerRow
        for y in 0..<image.height {
            var q = bytes + y * rowBytes + offset
            for _ in 0..<image.width {
                if q.pointee != 255 { return true }
                q += 4
            }
        }
        return false
    }

    // MARK: 文書の変更と履歴

    /// 1 手として履歴に積む変更。
    private func performChange(_ body: (inout AnnotationDocument) -> Void) {
        var next = document
        body(&next)
        guard next != document else { return }
        undoStack.append(document)
        redoStack.removeAll()
        document = next
        notify(.history)
    }

    private func beginTransaction() { transactionBase = document }

    private func endTransaction() {
        defer { transactionBase = nil }
        guard let base = transactionBase, base != document else { return }
        undoStack.append(base)
        redoStack.removeAll()
        notify(.history)
    }

    /// 進行中のドラッグの変更を捨てて、始める前に戻す。
    private func abortTransaction() {
        if let base = transactionBase { document = base }
        transactionBase = nil
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
        pruneSelection()
        notify(.history)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        pruneSelection()
        notify(.history)
    }

    private func pruneSelection() {
        let ids = Set(document.items.map(\.id))
        let kept = selection.filter { ids.contains($0) }
        if kept != selection { selection = kept }
    }

    private func annotation(_ id: UUID) -> Annotation? { document.items.first { $0.id == id } }

    private func replace(_ annotation: Annotation) {
        guard let index = document.items.firstIndex(where: { $0.id == annotation.id }) else { return }
        document.items[index] = annotation
    }

    var selectedAnnotations: [Annotation] { selection.compactMap(annotation) }

    // MARK: ツール

    func setTool(_ newTool: EditorTool) {
        guard newTool != tool else { return }
        commitTextEdit()
        abortDrag()
        let old = tool
        tool = newTool
        if old == .crop { cropFrame = nil }
        if newTool == .crop {
            selection = []
            cropFrame = document.crop ?? fullRect
        }
        notify(.tool)
        notify(.crop)
        notify(.settings)
    }

    private func abortDrag() {
        if case .none = drag { return }
        abortTransaction()
        drag = .none
        marquee = nil
    }

    // MARK: マウス（押す・動かす・離す）

    private var tolerance: Double { 6 / Double(max(viewScale, 0.001)) }
    private var handleRadius: Double { 8 / Double(max(viewScale, 0.001)) }

    func pointerDown(_ p: CGPoint, mods: Modifiers = [], clickCount: Int = 1) {
        commitTextEdit()
        abortDrag()
        if tool == .crop {
            cropDown(p)
            return
        }
        // 文字のダブルクリックで編集し直す
        if clickCount >= 2, let hit = topmostHit(at: p), case .text = hit.shape {
            beginTextEditing(existing: hit)
            return
        }
        // 選択中の注釈のハンドル
        if selection.count == 1, let selected = annotation(selection[0]),
            let handle = AnnotationGeometry.handles(of: selected).first(where: {
                hypot($0.point.x - p.x, $0.point.y - p.y) <= handleRadius
            })
        {
            beginTransaction()
            drag = .resizing(handle: handle, original: selected)
            return
        }
        let hit = topmostHit(at: p)
        switch tool {
        case .select:
            if let hit {
                if mods.contains(.shift) {
                    if selection.contains(hit.id) {
                        selection.removeAll { $0 == hit.id }
                        return
                    }
                    selection.append(hit.id)
                } else if !selection.contains(hit.id) {
                    selection = [hit.id]
                }
                startMoving(from: p)
            } else {
                let kept = mods.contains(.shift) ? selection : []
                if !mods.contains(.shift) { selection = [] }
                drag = .marquee(start: p, base: kept)
            }
        default:
            // 文字ツールで既存の文字をクリックしたら、その文字を編集し直す（選択中なら、動かさずに離したときに開く）。
            if tool == .text, let hit, case .text = hit.shape, !selection.contains(hit.id) {
                beginTextEditing(existing: hit)
                return
            }
            // 描くツールでも、選択中の注釈の上なら動かす。
            if let hit, selection.contains(hit.id) {
                startMoving(from: p)
                return
            }
            switch tool {
            case .text:
                beginTextEditing(newAt: p)
            case .counter:
                beginTransaction()
                let number = (document.items.compactMap { item -> Int? in
                    if case .counter(_, let n) = item.shape { return n }
                    return nil
                }.max() ?? 0) + 1
                let item = makeAnnotation(tool: .counter, shape: .counter(center: p, number: number))
                document.items.append(item)
                selection = [item.id]
                startMoving(from: p, reuseTransaction: true)
            default:
                beginTransaction()
                drag = .creating(start: p, id: UUID(), tool: tool, points: [p], created: false)
            }
        }
    }

    func pointerDragged(_ p: CGPoint, mods: Modifiers = []) {
        switch drag {
        case .none:
            break
        case .moving(let start, let originals):
            let delta = CGVector(dx: p.x - start.x, dy: p.y - start.y)
            for (_, original) in originals {
                replace(AnnotationGeometry.translated(original, by: delta))
            }
        case .resizing(let handle, let original):
            replace(AnnotationGeometry.moving(handle, of: original, to: p))
        case .creating(let start, let id, let tool, var points, let created):
            if !created { selection = [] }
            if tool == .pen || tool == .highlighter, !mods.contains(.shift) {
                if let last = points.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 { points.append(p) }
            }
            drag = .creating(start: start, id: id, tool: tool, points: points, created: true)
            guard let shape = shape(for: tool, start: start, current: p, mods: mods, points: points) else { return }
            if var item = annotation(id) {
                item.shape = shape
                replace(item)
            } else {
                var item = makeAnnotation(tool: tool, shape: shape)
                item.id = id
                document.items.append(item)
            }
        case .marquee(let start, let kept):
            let rect = CGRect(
                x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            marquee = rect
            var ids = kept
            for item in document.items
            where rect.contains(AnnotationGeometry.bounds(of: item)) && !ids.contains(item.id) {
                ids.append(item.id)
            }
            if ids != selection { selection = ids }
            notify(.crop)
        case .cropNew(let start, _):
            cropFrame = clampedToImage(Self.rect(from: start, to: p, mods: mods))
            notify(.crop)
        case .cropResize(let handle, let original):
            let moved = AnnotationGeometry.moving(
                handle, of: Annotation(shape: .rectangle(rect: original, filled: false), color: .red, lineWidth: 1), to: p)
            if case .rectangle(let rect, _) = moved.shape { cropFrame = clampedToImage(rect) }
            notify(.crop)
        }
    }

    func pointerUp(_ p: CGPoint, mods: Modifiers = []) {
        pointerDragged(p, mods: mods)
        defer {
            drag = .none
            if marquee != nil {
                marquee = nil
                notify(.crop)
            }
        }
        switch drag {
        case .none:
            break
        case .moving(let start, let originals):
            // 文字ツールで、選択中の文字を動かさずに離した → 編集し直す
            if tool == .text, originals.count == 1, let only = originals.values.first, case .text = only.shape,
                max(abs(p.x - start.x), abs(p.y - start.y)) < Self.minimumDrag
            {
                abortTransaction()
                if let current = annotation(only.id) { beginTextEditing(existing: current) }
            } else {
                endTransaction()
            }
        case .resizing:
            endTransaction()
        case .creating(let start, let id, _, let points, let created):
            let travel = points.reduce(CGFloat(0)) { max($0, max(abs($1.x - start.x), abs($1.y - start.y))) }
            let reach = max(travel, max(abs(p.x - start.x), abs(p.y - start.y)))
            if !created || reach < Self.minimumDrag {
                abortTransaction()
                if !created { selection = [] }
            } else {
                endTransaction()
                selection = [id]
            }
        case .marquee:
            break
        case .cropNew(_, let before):
            if let frame = cropFrame, frame.width < Self.minimumDrag || frame.height < Self.minimumDrag {
                cropFrame = before
                notify(.crop)
            }
        case .cropResize:
            break
        }
    }

    private func startMoving(from p: CGPoint, reuseTransaction: Bool = false) {
        if !reuseTransaction { beginTransaction() }
        var originals: [UUID: Annotation] = [:]
        for id in selection { if let a = annotation(id) { originals[id] = a } }
        drag = .moving(start: p, originals: originals)
    }

    /// 手前にあるものから順に当たり判定。描く順の手前（それ以外 → スポットライト → モザイク／ぼかし）を優先する。
    func topmostHit(at p: CGPoint) -> Annotation? {
        func rank(_ a: Annotation) -> Int {
            switch a.shape {
            case .pixelate, .blur: return 0
            case .spotlight: return 1
            default: return 2
            }
        }
        let tol = tolerance
        var best: (rank: Int, index: Int, item: Annotation)?
        for (index, item) in document.items.enumerated().reversed()
        where item.id != textEdit?.id && AnnotationGeometry.hitTest(item, at: p, tolerance: tol) {
            let r = rank(item)
            if best == nil || r > best!.rank { best = (r, index, item) }
        }
        return best?.item
    }

    // MARK: 図形の作り方

    func makeAnnotation(tool: EditorTool, shape: Shape) -> Annotation {
        let widthPt = EditorToolSettings.widthsPt[settings.widthIndex(for: tool)]
        let color: RGBAColor
        switch shape {
        case .pixelate, .blur, .spotlight: color = .black
        default: color = settings.color(for: tool)
        }
        return Annotation(shape: shape, color: color, lineWidth: widthPt * scale)
    }

    static func rect(from start: CGPoint, to p: CGPoint, mods: Modifiers) -> CGRect {
        var dx = p.x - start.x
        var dy = p.y - start.y
        if mods.contains(.shift) {
            let m = max(abs(dx), abs(dy))
            dx = dx < 0 ? -m : m
            dy = dy < 0 ? -m : m
        }
        if mods.contains(.option) {
            return CGRect(x: start.x - abs(dx), y: start.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
        }
        return CGRect(x: min(start.x, start.x + dx), y: min(start.y, start.y + dy), width: abs(dx), height: abs(dy))
    }

    /// 線・矢印の両端。⇧ で 45° 刻み、⌥ で始点を中心にする。
    static func endpoints(from start: CGPoint, to p: CGPoint, mods: Modifiers) -> (CGPoint, CGPoint) {
        var dx = p.x - start.x
        var dy = p.y - start.y
        if mods.contains(.shift) {
            let length = hypot(dx, dy)
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            dx = length * cos(angle)
            dy = length * sin(angle)
            // 浮動小数の誤差で斜めに見えないよう、軸に乗る向きはきっちり揃える
            if abs(dx) < 1e-9 { dx = 0 }
            if abs(dy) < 1e-9 { dy = 0 }
        }
        if mods.contains(.option) {
            return (CGPoint(x: start.x - dx, y: start.y - dy), CGPoint(x: start.x + dx, y: start.y + dy))
        }
        return (start, CGPoint(x: start.x + dx, y: start.y + dy))
    }

    private func shape(for tool: EditorTool, start: CGPoint, current: CGPoint, mods: Modifiers, points: [CGPoint])
        -> Shape?
    {
        switch tool {
        case .arrow:
            let (a, b) = Self.endpoints(from: start, to: current, mods: mods)
            return .arrow(from: a, to: b, control: nil, style: settings.arrowStyle)
        case .line:
            let (a, b) = Self.endpoints(from: start, to: current, mods: mods)
            return .line(from: a, to: b)
        case .rectangle, .filledRectangle:
            return .rectangle(rect: Self.rect(from: start, to: current, mods: mods), filled: tool == .filledRectangle)
        case .ellipse:
            return .ellipse(rect: Self.rect(from: start, to: current, mods: mods), filled: false)
        case .pen, .highlighter:
            var path = points
            if mods.contains(.shift) {  // ⇧ は 45° 刻みの直線
                let (a, b) = Self.endpoints(from: start, to: current, mods: [.shift])
                path = [a, b]
            }
            return tool == .pen ? .pencil(points: path) : .highlighter(points: path)
        case .pixelate:
            return .pixelate(
                rect: Self.rect(from: start, to: current, mods: mods), blockSize: settings.mosaicPt * scale)
        case .blur:
            return .blur(rect: Self.rect(from: start, to: current, mods: mods), radius: settings.blurPt * scale)
        case .spotlight:
            return .spotlight(rect: Self.rect(from: start, to: current, mods: mods))
        case .select, .text, .counter, .crop:
            return nil
        }
    }

    // MARK: 文字の入力

    func beginTextEditing(newAt p: CGPoint) {
        selection = []
        textEdit = TextEdit(
            id: UUID(), origin: p, string: "", color: settings.color(for: .text),
            fontSize: EditorToolSettings.textSizesPt[settings.textSizeIndex] * scale, style: settings.textStyle,
            lineWidth: EditorToolSettings.widthsPt[settings.widthIndex(for: .text)] * scale, isNew: true)
        notify(.textEdit)
        notify(.settings)
        notify(.document)
    }

    func beginTextEditing(existing item: Annotation) {
        guard case .text(let origin, let string, let fontSize, let style) = item.shape else { return }
        selection = []
        textEdit = TextEdit(
            id: item.id, origin: origin, string: string, color: item.color, fontSize: fontSize, style: style,
            lineWidth: item.lineWidth, isNew: false)
        notify(.textEdit)
        notify(.settings)
        notify(.document)
    }

    func updateTextString(_ string: String) {
        textEdit?.string = string
    }

    /// 入力欄の中身を確定する。空なら何も作らない（既存の文字なら消す）。
    func commitTextEdit() {
        guard let edit = textEdit else { return }
        textEdit = nil
        let empty = edit.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = Shape.text(origin: edit.origin, string: edit.string, fontSize: edit.fontSize, style: edit.style)
        if edit.isNew {
            if !empty {
                performChange {
                    $0.items.append(Annotation(id: edit.id, shape: shape, color: edit.color, lineWidth: edit.lineWidth))
                }
                selection = [edit.id]
            }
        } else if empty {
            performChange { $0.items.removeAll { $0.id == edit.id } }
            pruneSelection()
        } else {
            performChange { doc in
                if let i = doc.items.firstIndex(where: { $0.id == edit.id }) {
                    doc.items[i].shape = shape
                    doc.items[i].color = edit.color
                }
            }
            selection = [edit.id]
        }
        notify(.textEdit)
        notify(.settings)
        notify(.document)
    }

    // MARK: 切り抜き

    private func clampedToImage(_ rect: CGRect) -> CGRect { rect.intersection(fullRect) }

    private func cropDown(_ p: CGPoint) {
        let frame = cropFrame ?? fullRect
        let proxy = Annotation(shape: .rectangle(rect: frame, filled: false), color: .red, lineWidth: 1)
        if let handle = AnnotationGeometry.handles(of: proxy).first(where: {
            hypot($0.point.x - p.x, $0.point.y - p.y) <= handleRadius
        }) {
            drag = .cropResize(handle: handle, original: frame)
        } else {
            drag = .cropNew(start: p, before: frame)
        }
    }

    /// 切り抜きを確定する（Return）。
    func confirmCrop() {
        guard tool == .crop, var frame = cropFrame else { return }
        frame = frame.integral.intersection(fullRect)
        let newCrop: CGRect? = (frame.isEmpty || frame == fullRect) ? nil : frame
        performChange { $0.crop = newCrop }
        cropFrame = nil
        tool = .select
        notify(.tool)
        notify(.crop)
        notify(.settings)
    }

    /// 切り抜きを取り消す（Esc）。
    func cancelCrop() {
        guard tool == .crop else { return }
        drag = .none
        cropFrame = nil
        tool = .select
        notify(.tool)
        notify(.crop)
        notify(.settings)
    }

    func clearCrop() {
        performChange { $0.crop = nil }
        if tool == .crop { cropFrame = fullRect }
        notify(.crop)
    }

    // MARK: キー操作

    func selectAll() {
        commitTextEdit()
        selection = document.items.map(\.id)
    }

    func deselect() { selection = [] }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        let ids = Set(selection)
        performChange { $0.items.removeAll { ids.contains($0.id) } }
        selection = []
    }

    /// 矢印キー。`pixels` は原本ピクセル。
    func nudge(dx: Double, dy: Double) {
        guard !selection.isEmpty else { return }
        let ids = Set(selection)
        performChange { doc in
            for i in doc.items.indices where ids.contains(doc.items[i].id) {
                doc.items[i] = AnnotationGeometry.translated(doc.items[i], by: CGVector(dx: dx, dy: dy))
            }
        }
    }

    func duplicateSelection() {
        guard !selection.isEmpty else { return }
        let offset = CGVector(dx: 12 * scale, dy: 12 * scale)
        var copies: [Annotation] = []
        for original in selectedAnnotations {
            var copy = AnnotationGeometry.translated(original, by: offset)
            copy.id = UUID()
            copies.append(copy)
        }
        performChange { $0.items.append(contentsOf: copies) }
        selection = copies.map(\.id)
    }

    func bringToFront() {
        reorder(toFront: true)
    }

    func sendToBack() {
        reorder(toFront: false)
    }

    private func reorder(toFront: Bool) {
        guard !selection.isEmpty else { return }
        let ids = Set(selection)
        performChange { doc in
            let picked = doc.items.filter { ids.contains($0.id) }
            let rest = doc.items.filter { !ids.contains($0.id) }
            doc.items = toFront ? rest + picked : picked + rest
        }
    }

    // MARK: 設定

    /// いま設定パネルに出す部品。入力中の文字・選択中の注釈・ツールの順で決める。
    var visibleControls: Set<EditorControl> {
        if textEdit != nil { return [.color, .textStyle, .textSize] }
        if !selection.isEmpty { return selectedAnnotations.reduce(into: Set<EditorControl>()) { $0.formUnion($1.editorControls) } }
        return tool.editorControls
    }

    private var displayedAnnotation: Annotation? { selectedAnnotations.first }

    var displayedColor: RGBAColor {
        if let edit = textEdit { return edit.color }
        return displayedAnnotation?.color ?? settings.color(for: tool)
    }

    var displayedWidthIndex: Int {
        if let a = displayedAnnotation {
            let pt = a.lineWidth / scale
            let widths = EditorToolSettings.widthsPt
            return widths.indices.min { abs(widths[$0] - pt) < abs(widths[$1] - pt) } ?? 1
        }
        return settings.widthIndex(for: tool)
    }

    var displayedArrowStyle: ArrowStyle {
        if let a = displayedAnnotation, case .arrow(_, _, _, let style) = a.shape { return style }
        return settings.arrowStyle
    }

    var displayedTextStyle: TextStyle {
        if let edit = textEdit { return edit.style }
        if let a = displayedAnnotation, case .text(_, _, _, let style) = a.shape { return style }
        return settings.textStyle
    }

    var displayedTextSizeIndex: Int {
        let sizes = EditorToolSettings.textSizesPt
        func nearest(_ px: Double) -> Int { sizes.indices.min { abs(sizes[$0] * scale - px) < abs(sizes[$1] * scale - px) } ?? 1 }
        if let edit = textEdit { return nearest(edit.fontSize) }
        if let a = displayedAnnotation, case .text(_, _, let size, _) = a.shape { return nearest(size) }
        return settings.textSizeIndex
    }

    var displayedMosaicPt: Double {
        if let a = displayedAnnotation, case .pixelate(_, let block) = a.shape { return block / scale }
        return settings.mosaicPt
    }

    var displayedBlurPt: Double {
        if let a = displayedAnnotation, case .blur(_, let radius) = a.shape { return radius / scale }
        return settings.blurPt
    }

    /// 設定を変える。入力中の文字があればそれに、選択中の注釈があればその注釈に（1 手）、
    /// どちらも無ければそのツールの既定値として覚える。
    func apply(_ change: SettingChange) {
        if textEdit != nil {
            switch change {
            case .color(let c): textEdit?.color = c
            case .textStyle(let s): textEdit?.style = s
            case .textSize(let i): textEdit?.fontSize = EditorToolSettings.textSizesPt[i] * scale
            default: break
            }
            if textEdit?.isNew == true { updateDefaults(change) }
            notify(.textEdit)
            notify(.settings)
            return
        }
        if !selection.isEmpty {
            let ids = Set(selection)
            performChange { doc in
                for i in doc.items.indices where ids.contains(doc.items[i].id) {
                    modify(&doc.items[i], change)
                }
            }
            notify(.settings)
            return
        }
        updateDefaults(change)
        notify(.settings)
    }

    private func modify(_ item: inout Annotation, _ change: SettingChange) {
        switch change {
        case .color(let color):
            if item.editorControls.contains(.color) { item.color = color }
        case .width(let index):
            if item.editorControls.contains(.width) { item.lineWidth = EditorToolSettings.widthsPt[index] * scale }
        case .arrowStyle(let style):
            if case .arrow(let from, let to, let control, _) = item.shape {
                item.shape = .arrow(from: from, to: to, control: control, style: style)
            }
        case .textStyle(let style):
            if case .text(let origin, let string, let size, _) = item.shape {
                item.shape = .text(origin: origin, string: string, fontSize: size, style: style)
            }
        case .textSize(let index):
            if case .text(let origin, let string, _, let style) = item.shape {
                item.shape = .text(
                    origin: origin, string: string, fontSize: EditorToolSettings.textSizesPt[index] * scale, style: style)
            }
        case .mosaic(let pt):
            if case .pixelate(let rect, _) = item.shape { item.shape = .pixelate(rect: rect, blockSize: pt * scale) }
        case .blur(let pt):
            if case .blur(let rect, _) = item.shape { item.shape = .blur(rect: rect, radius: pt * scale) }
        }
    }

    private func updateDefaults(_ change: SettingChange) {
        let target: EditorTool = textEdit != nil ? .text : tool
        switch change {
        case .color(let c): settings.setColor(c, for: target)
        case .width(let i): settings.setWidthIndex(i, for: target)
        case .arrowStyle(let s): settings.arrowStyle = s
        case .textStyle(let s): settings.textStyle = s
        case .textSize(let i): settings.textSizeIndex = i
        case .mosaic(let pt): settings.mosaicPt = pt
        case .blur(let pt): settings.blurPt = pt
        }
        if persistsSettings { Preferences.editorToolSettings = settings }
    }

    // MARK: 焼き込み

    /// 焼き込んだ画像（切り抜きがあればその大きさ）。重いので、画面を止めたくないときは `bakedImageAsync` を使う。
    func bakedImage() -> CGImage? {
        AnnotationRenderer.render(document, base: base, cache: effectCache)
    }

    /// `snapshot` を渡すと、その時点の文書を焼き込む（保存する JSON と画像を同じ文書から作るため）。
    func bakedImageAsync(_ snapshot: AnnotationDocument? = nil) async -> CGImage? {
        let document = snapshot ?? document
        let base = base
        let cache = effectCache
        return await Task.detached(priority: .userInitiated) {
            AnnotationRenderer.render(document, base: base, cache: cache)
        }.value
    }
}
