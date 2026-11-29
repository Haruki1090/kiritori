import AppKit
import CoreText
import KiritoriCore

struct EditorProbeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 検証用の命令（画面には窓を出さない）。本物のライブラリを汚さないよう、`KIRITORI_DATA_ROOT` が無いときは動かない。
///
///     Kiritori --probe editor-snapshot <出力.png> [--dark] [--tool crop] [--transparent]
///         合成画像（1600×1000、倍率 2）をライブラリに入れ、全種類の注釈を 1 つずつ載せ、1 つを選択した状態の
///         エディタ窓の中身を PNG に書く。`--tool crop` は切り抜き中の表示。`--transparent` は透明のある画像（市松模様）。
///     Kiritori --probe editor-roundtrip <出力.png>
///         同じ文書を「保存 → 開き直し → 焼き込み」して、開き直す前の焼き込みとピクセルが一致するかを確かめる。
///     Kiritori --probe editor-timing [--breakdown]
///         3600×2338 の画像に注釈 20 個とモザイク 3 つ。キャンバスの描き直し 1 回の時間（ms）を 20 回計る。
///     Kiritori --probe editor-selftest
///         マウスの処理（押す・動かす・離す）・履歴・設定の反映などを、窓を出さずに確かめる。
enum EditorProbe {
    /// `Kiritori --probe <名前> …` のうち、この機能の検証用の命令を処理する。扱ったら true。
    @MainActor
    static func run(_ args: [String]) async throws -> Bool {
        switch args.first {
        case "editor-snapshot":
            try requireDataRoot()
            try await snapshot(args)
            return true
        case "editor-roundtrip":
            try requireDataRoot()
            try await roundtrip(args)
            return true
        case "editor-timing":
            try requireDataRoot()
            try await timing()
            return true
        case "editor-eventsim":
            try requireDataRoot()
            try await EditorEventSim.run()
            return true
        case "editor-selftest":
            try requireDataRoot()
            try EditorSelfTest.run()
            return true
        default:
            return false
        }
    }

    private static func requireDataRoot() throws {
        guard let root = ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"], !root.isEmpty else {
            throw EditorProbeError("KIRITORI_DATA_ROOT を指定してください（本物のライブラリに書かないため）")
        }
    }

    // MARK: editor-snapshot

    @MainActor
    private static func snapshot(_ args: [String]) async throws {
        guard args.count >= 2 else { throw EditorProbeError("usage: editor-snapshot <出力.png> [--dark] [--tool crop]") }
        let out = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dark = args.contains("--dark")
        let transparent = args.contains("--transparent")
        let small = args.contains("--small")
        let textEdit = args.contains("--text-edit")
        var toolName: String?
        if let i = args.firstIndex(of: "--tool"), i + 1 < args.count { toolName = args[i + 1] }

        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        defer { NSApp.appearance = nil }

        let item = try await addSampleToLibrary(transparent: transparent, small: small)
        guard let controller = EditorWindowController(itemID: item.id, offset: 0, liveLayers: false) else {
            throw EditorProbeError("エディタの窓を作れません")
        }
        controller.model.settings = .initial
        controller.model.persistsSettings = false
        controller.window.appearance = appearance
        guard let content = controller.window.contentView else { throw EditorProbeError("contentView がありません") }
        content.layoutSubtreeIfNeeded()

        let builder = SampleBuilder(model: controller.model)
        if small {
            builder.buildSmallSample()
        } else {
            builder.buildFullSample()
            if toolName == "crop" {
                builder.startCrop()
            } else if textEdit {
                builder.startTextEditing(in: controller.canvas)
            } else {
                builder.selectGreenRectangle()
            }
        }
        content.layoutSubtreeIfNeeded()
        controller.toolbar.refresh()
        guard Snapshot.write(content, to: out) else { throw EditorProbeError("PNG を書けません: \(out.path)") }
        let size = content.bounds.size
        print(
            "wrote \(out.path) (\(Int(size.width))×\(Int(size.height))pt, \(dark ? "dark" : "light"), tool=\(controller.model.tool.rawValue), "
                + "annotations=\(controller.model.document.items.count), selected=\(controller.model.selection.count), "
                + "zoom=\(String(format: "%.0f", controller.canvas.zoom * 100))%)")
    }

    // MARK: editor-roundtrip

    @MainActor
    private static func roundtrip(_ args: [String]) async throws {
        guard args.count >= 2 else { throw EditorProbeError("usage: editor-roundtrip <出力.png>") }
        let out = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        let item = try await addSampleToLibrary(transparent: false)
        guard let first = EditorWindowController(itemID: item.id, offset: 0, liveLayers: false) else {
            throw EditorProbeError("エディタの窓を作れません")
        }
        first.model.settings = .initial
        first.model.persistsSettings = false
        first.window.contentView?.layoutSubtreeIfNeeded()
        let builder = SampleBuilder(model: first.model)
        builder.buildFullSample()
        builder.applyCrop()  // 切り抜きも保存と読み戻しの対象にする
        let model = first.model

        // 保存前の焼き込み
        guard let before = model.bakedImage() else { throw EditorProbeError("焼き込めません（保存前）") }
        // 保存（⌘S や窓を閉じるときと同じ入口）。ディスクに書き終わるまで待つ。
        let json = try model.document.encoded()
        _ = await first.save().value
        await Library.shared.waitUntilSaved(item.id)
        let store = Library.shared.store
        guard (try? Data(contentsOf: store.annotationsURL(item.id))) == json else {
            throw EditorProbeError("annotations.json がディスクに書かれませんでした")
        }
        // 開き直し（ディスクの JSON と原本から）
        guard let second = EditorWindowController(itemID: item.id, offset: 0, liveLayers: false) else {
            throw EditorProbeError("開き直せません")
        }
        guard let after = second.model.bakedImage() else { throw EditorProbeError("焼き込めません（開き直し後）") }
        try ImageCodec.write(after, to: out, scale: item.scale)

        let documentsEqual = second.model.document == model.document
        let diff = pixelDifference(before, after)
        // ディスクに保存された rendered.png とも比べる
        var renderedLine = "rendered.png: 読めません"
        if let saved = ImageCodec.load(store.renderedURL(item.id)) {
            let d = pixelDifference(before, saved)
            renderedLine = "rendered.png との比較: \(d.verdict)"
        }
        print("文書の比較: \(documentsEqual ? "一致" : "不一致")（注釈 \(model.document.items.count) 個、crop=\(String(describing: model.document.crop))）")
        print("焼き込みの比較（保存前 ↔ 開き直し後）: \(diff.verdict)  size=\(before.width)×\(before.height)")
        print(renderedLine)
        print("wrote \(out.path)")
        if !(documentsEqual && diff.count == 0) { throw EditorProbeError("roundtrip が一致しませんでした") }
    }

    /// 2 枚の画像を同じ形式の RGBA に開いて、違うピクセルの数を数える。
    static func pixelDifference(_ a: CGImage, _ b: CGImage) -> (count: Int, verdict: String) {
        guard a.width == b.width, a.height == b.height else {
            return (-1, "不一致（大きさが違う \(a.width)×\(a.height) と \(b.width)×\(b.height)）")
        }
        func bytes(_ image: CGImage) -> [UInt8] {
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            buffer.withUnsafeMutableBytes { raw in
                let ctx = CGContext(
                    data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return buffer
        }
        let x = bytes(a)
        let y = bytes(b)
        var differing = 0
        for i in 0..<(a.width * a.height) where x[i * 4..<i * 4 + 4] != y[i * 4..<i * 4 + 4] { differing += 1 }
        return (differing, differing == 0 ? "一致（違うピクセル 0）" : "不一致（違うピクセル \(differing)）")
    }

    // MARK: editor-timing

    @MainActor
    private static func timing() async throws {
        let width = 3600
        let height = 2338
        let base = makeSampleBase(width: width, height: height, transparent: false)
        let document = timingDocument(width: width, height: height)
        let model = EditorModel(
            itemID: "timing", base: base, scale: 2, document: document, settings: .initial)
        model.persistsSettings = false
        let canvasSize = NSSize(width: 1600, height: 1000)  // 13〜14 インチの画面で窓を大きく開いたときの、キャンバスの大きさ
        let canvas = EditorCanvasView(model: model, liveLayers: false)
        canvas.frame = NSRect(origin: .zero, size: canvasSize)
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()

        // 窓の中の注釈の層（Retina の 2 倍の大きさ）。実際の描き直しと同じく、毎回消してから描く。
        let backing = 2
        guard
            let ctx = CGContext(
                data: nil, width: Int(canvasSize.width) * backing, height: Int(canvasSize.height) * backing,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw EditorProbeError("描画先を作れません") }
        ctx.scaleBy(x: CGFloat(backing), y: CGFloat(backing))

        func redraw() -> Double {
            let t = Perf.now()
            ctx.clear(CGRect(origin: .zero, size: canvasSize))
            canvas.drawOverlay(in: ctx)
            return (Perf.now() - t) * 1000
        }

        func report(_ label: String, _ times: [Double]) {
            let sorted = times.sorted()
            print(String(
                format: "%@: 中央値 %.2f ms / 最大 %.2f ms / 最小 %.2f ms（%d 回）", label, sorted[sorted.count / 2],
                sorted.last!, sorted.first!, sorted.count))
        }

        #if DEBUG
            let configuration = "debug"
        #else
            let configuration = "release"
        #endif
        let annotations = document.items.filter { if case .pixelate = $0.shape { return false } else { return true } }.count
        let mosaics = document.items.count - annotations
        print("editor-timing [\(configuration) build]: 原本 \(width)×\(height)、注釈 \(annotations) 個＋モザイク \(mosaics) 個、キャンバス \(Int(canvasSize.width))×\(Int(canvasSize.height))pt（描画先は \(backing) 倍）、拡大率 \(Int(canvas.zoom * 100))%")

        // 最初の 1 回（モザイクの計算が入る）
        let cold = redraw()
        print(String(format: "最初の 1 回（効果の計算を含む）: %.2f ms", cold))
        _ = redraw()  // 慣らし

        // 1) 何も動かさない描き直し 20 回
        report("描き直し（静止、効果はキャッシュ済み）", (0..<20).map { _ in redraw() })

        // 2) 矢印をドラッグしている間の描き直し（文書の更新を含む。モザイクはキャッシュが効く）
        model.setTool(.select)
        model.viewScale = canvas.viewScale
        model.pointerDown(CGPoint(x: 250, y: 250))
        var drag: [Double] = []
        for i in 1...20 {
            let t = Perf.now()
            model.pointerDragged(CGPoint(x: 250 + Double(i) * 6, y: 250 + Double(i) * 3))
            drag.append((Perf.now() - t) * 1000 + redraw())
        }
        model.pointerUp(CGPoint(x: 370, y: 310))
        report("矢印をドラッグ中（文書の更新＋描き直し）", drag)

        // 種類別の内訳（`--breakdown`）：その種類だけを載せた文書の描き直し
        if CommandLine.arguments.contains("--breakdown") {
            let kinds: [(String, (Shape) -> Bool)] = [
                ("モザイク", { if case .pixelate = $0 { return true } else { return false } }),
                ("矢印", { if case .arrow = $0 { return true } else { return false } }),
                ("四角・楕円・線", {
                    switch $0 { case .rectangle, .ellipse, .line: return true; default: return false }
                }),
                ("ペン", { if case .pencil = $0 { return true } else { return false } }),
                ("蛍光ペン", { if case .highlighter = $0 { return true } else { return false } }),
                ("文字", { if case .text = $0 { return true } else { return false } }),
                ("番号", { if case .counter = $0 { return true } else { return false } }),
            ]
            for (label, include) in kinds {
                var subset = document
                subset.items = document.items.filter { include($0.shape) }
                let sub = EditorModel(itemID: "timing", base: base, scale: 2, document: subset, settings: .initial)
                let subCanvas = EditorCanvasView(model: sub, liveLayers: false)
                subCanvas.frame = NSRect(origin: .zero, size: canvasSize)
                subCanvas.needsLayout = true
                subCanvas.layoutSubtreeIfNeeded()
                func subRedraw() -> Double {
                    let t = Perf.now()
                    ctx.clear(CGRect(origin: .zero, size: canvasSize))
                    subCanvas.drawOverlay(in: ctx)
                    return (Perf.now() - t) * 1000
                }
                _ = subRedraw()
                _ = subRedraw()
                report("  内訳 \(label)（\(subset.items.count) 個）", (0..<20).map { _ in subRedraw() })
            }
        }

        // 3) モザイクをドラッグしている間（動くたびに範囲が変わるので、毎回モザイクを計算し直す最悪の場合）
        model.deselect()
        model.pointerDown(CGPoint(x: 1700, y: 720))
        var mosaic: [Double] = []
        for i in 1...20 {
            let t = Perf.now()
            model.pointerDragged(CGPoint(x: 1700 + Double(i) * 7, y: 720 + Double(i) * 2))
            mosaic.append((Perf.now() - t) * 1000 + redraw())
        }
        model.pointerUp(CGPoint(x: 1840, y: 760))
        report("モザイクをドラッグ中（毎回モザイクを計算し直す）", mosaic)
    }

    private static func timingDocument(width: Int, height: Int) -> AnnotationDocument {
        var items: [Annotation] = []
        func add(_ shape: Shape, _ color: RGBAColor = .red, _ lineWidth: Double = 6) {
            items.append(Annotation(shape: shape, color: color, lineWidth: lineWidth))
        }
        add(.pixelate(rect: CGRect(x: 1100, y: 600, width: 1300, height: 220), blockSize: 20))
        add(.pixelate(rect: CGRect(x: 200, y: 1500, width: 900, height: 400), blockSize: 16))
        add(.pixelate(rect: CGRect(x: 2600, y: 300, width: 700, height: 500), blockSize: 24))
        for i in 0..<4 {
            add(
                .arrow(
                    from: CGPoint(x: 100 + i * 200, y: 100), to: CGPoint(x: 400 + i * 200, y: 400),
                    control: i == 3 ? CGPoint(x: 400, y: 150) : nil, style: ArrowStyle.allCases[i]))
        }
        add(.rectangle(rect: CGRect(x: 300, y: 900, width: 600, height: 300), filled: false), .green)
        add(.ellipse(rect: CGRect(x: 1000, y: 900, width: 500, height: 300), filled: false), .blue)
        add(.rectangle(rect: CGRect(x: 1700, y: 900, width: 300, height: 300), filled: true), RGBAColor(hex: 0x34C759, alpha: 0.5))
        add(.line(from: CGPoint(x: 2200, y: 900), to: CGPoint(x: 2800, y: 1200)), .black)
        add(.pencil(points: (0..<80).map { CGPoint(x: 300 + Double($0) * 20, y: 1700 + sin(Double($0) / 5) * 80) }))
        add(.highlighter(points: [CGPoint(x: 1100, y: 640), CGPoint(x: 2400, y: 640)]), .yellow)
        for (i, style) in TextStyle.allCases.enumerated() {
            add(
                .text(origin: CGPoint(x: 2300 + i * 10, y: 1400 + i * 150), string: "注釈 Text \(style.rawValue)\n2 行目", fontSize: 56, style: style),
                [.red, .yellow, .blue][i])
        }
        for i in 0..<7 {
            add(.counter(center: CGPoint(x: 400 + i * 120, y: 2100), number: i + 1), RGBAColor.presets[i], 6)
        }
        return AnnotationDocument(canvasSize: CGSize(width: width, height: height), items: items)
    }

    // MARK: 見本

    @MainActor
    static func addSampleToLibrary(transparent: Bool, small: Bool = false) async throws -> ShotRecord {
        let image = makeSampleBase(width: small ? 640 : 1600, height: small ? 400 : 1000, transparent: transparent)
        let item = Library.shared.add(
            CaptureResult(image: image, scale: 2, kind: transparent ? .window : .area, appName: "Probe"))
        await Library.shared.waitUntilSaved(item.id)
        return item
    }

    /// 文字や模様のある原本（y 上向きの普通の ctx に描く）。`transparent` なら、まわりに透明な余白と影を付ける（ウィンドウ撮影のように）。
    static func makeSampleBase(width: Int, height: Int, transparent: Bool) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width)
        let h = CGFloat(height)
        let margin: CGFloat = transparent ? 70 : 0
        ctx.saveGState()
        if transparent {
            // 影つきの窓のように、角を丸めた本体のまわりを透明にする
            let body = CGRect(x: margin, y: margin * 1.4, width: w - margin * 2, height: h - margin * 2.2)
            ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(gray: 0, alpha: 0.5))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: body, cornerWidth: 22, cornerHeight: 22, transform: nil))
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.addPath(CGPath(roundedRect: body, cornerWidth: 22, cornerHeight: 22, transform: nil))
            ctx.clip()
        }
        let gradient = CGGradient(
            colorsSpace: space,
            colors: [
                CGColor(srgbRed: 0.93, green: 0.95, blue: 0.99, alpha: 1),
                CGColor(srgbRed: 0.78, green: 0.86, blue: 0.97, alpha: 1),
            ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        ctx.setStrokeColor(CGColor(srgbRed: 0.6, green: 0.7, blue: 0.85, alpha: 0.5))
        ctx.setLineWidth(1)
        for x in stride(from: CGFloat(0), through: w, by: 80) { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)) }
        for y in stride(from: CGFloat(0), through: h, by: 80) { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)) }
        ctx.strokePath()
        let panels: [(CGRect, CGColor)] = [
            (CGRect(x: w * 0.04, y: h * 0.62, width: w * 0.2, height: h * 0.3), CGColor(srgbRed: 0.2, green: 0.45, blue: 0.85, alpha: 1)),
            (CGRect(x: w * 0.30, y: h * 0.10, width: w * 0.16, height: h * 0.2), CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)),
            (CGRect(x: w * 0.80, y: h * 0.55, width: w * 0.15, height: h * 0.3), CGColor(srgbRed: 0.3, green: 0.7, blue: 0.45, alpha: 1)),
        ]
        for (rect, color) in panels {
            ctx.setFillColor(color)
            ctx.fill(rect)
        }
        func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor) {
            let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
            let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color]
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attributes as CFDictionary)!)
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }
        let dark = CGColor(srgbRed: 0.1, green: 0.12, blue: 0.2, alpha: 1)
        text("Quarterly Report — Draft", x: w * 0.05, y: h * 0.93, size: h * 0.035, color: dark)
        for i in 0..<10 {
            text(
                "Customer \(1000 + i)   jane.doe\(i)@example.com   ¥\(120_000 + i * 7_310)", x: w * 0.30,
                y: h * 0.70 - CGFloat(i) * h * 0.03, size: h * 0.02, color: dark)
        }
        text("機密: 山田太郎 090-1234-5678", x: w * 0.30, y: h * 0.36, size: h * 0.025, color: dark)
        text("Sign in", x: w * 0.82, y: h * 0.72, size: h * 0.03, color: CGColor(gray: 1, alpha: 1))
        text("Left / Top marker: F", x: w * 0.05, y: h * 0.50, size: h * 0.03, color: dark)
        ctx.restoreGState()
        return ctx.makeImage()!
    }
}

/// 見本の注釈を、マウスの処理（押した点・動かした点・離した点）と同じ関数で載せる。
@MainActor
struct SampleBuilder {
    let model: EditorModel

    /// ツールを選んで、押す → 動かす → 離す。
    private func drag(_ tool: EditorTool, _ points: [CGPoint], mods: EditorModel.Modifiers = []) {
        model.setTool(tool)
        // 直前に作った注釈が選択されたままだと、その上から始めたドラッグは「動かす」になる（仕様どおり）。
        // 人が別の場所をクリックして選択を外すのと同じに、ここで外してから描く。
        model.deselect()
        guard let first = points.first, let last = points.last else { return }
        model.pointerDown(first, mods: mods)
        for p in points.dropFirst() { model.pointerDragged(p, mods: mods) }
        model.pointerUp(last, mods: mods)
    }

    private func style(_ tool: EditorTool, _ color: RGBAColor, width: Int = 1) {
        model.settings.setColor(color, for: tool)
        model.settings.setWidthIndex(width, for: tool)
    }

    private func place(text: String, at p: CGPoint, style textStyle: TextStyle, color: RGBAColor, sizeIndex: Int = 1) {
        model.settings.textStyle = textStyle
        model.settings.textSizeIndex = sizeIndex
        model.settings.setColor(color, for: .text)
        model.setTool(.text)
        model.deselect()
        model.pointerDown(p)  // クリックした場所に入力欄が出る
        model.updateTextString(text)  // 入力
        model.commitTextEdit()  // Esc / 外のクリックと同じ確定
    }

    func buildFullSample() {
        // モザイクとぼかし（個人情報の行）
        model.settings.mosaicPt = 7
        drag(.pixelate, [CGPoint(x: 500, y: 255), CGPoint(x: 800, y: 300), CGPoint(x: 1120, y: 345)])
        model.settings.blurPt = 4
        drag(.blur, [CGPoint(x: 500, y: 350), CGPoint(x: 1120, y: 445)])
        // スポットライト
        drag(.spotlight, [CGPoint(x: 60, y: 120), CGPoint(x: 700, y: 500), CGPoint(x: 1240, y: 880)])
        // 矢印 4 種（形は設定で切り替えて、同じマウスの処理で描く）
        let arrows: [(ArrowStyle, RGBAColor, CGPoint, CGPoint)] = [
            (.filled, .red, CGPoint(x: 120, y: 160), CGPoint(x: 330, y: 290)),
            (.line, .orange, CGPoint(x: 120, y: 330), CGPoint(x: 330, y: 330)),
            (.double, .blue, CGPoint(x: 120, y: 460), CGPoint(x: 330, y: 400)),
            (.curved, .purple, CGPoint(x: 120, y: 560), CGPoint(x: 330, y: 560)),
        ]
        for (arrowStyle, color, from, to) in arrows {
            model.settings.arrowStyle = arrowStyle
            style(.arrow, color)
            drag(.arrow, [from, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), to])
        }
        // 図形
        style(.rectangle, .green)
        drag(.rectangle, [CGPoint(x: 90, y: 660), CGPoint(x: 240, y: 730), CGPoint(x: 390, y: 800)])
        style(.ellipse, .red)
        drag(.ellipse, [CGPoint(x: 420, y: 640), CGPoint(x: 640, y: 800)])
        style(.filledRectangle, RGBAColor(hex: 0x34C759, alpha: 0.6))
        drag(.filledRectangle, [CGPoint(x: 700, y: 640), CGPoint(x: 860, y: 740)])
        style(.line, .black)
        drag(.line, [CGPoint(x: 1050, y: 640), CGPoint(x: 1200, y: 780)])
        style(.pen, .red)
        drag(.pen, stride(from: 0.0, through: 1.0, by: 0.05).map { CGPoint(x: 700 + $0 * 300, y: 800 + sin($0 * 12) * 30) })
        style(.highlighter, .yellow, width: 0)
        drag(.highlighter, [CGPoint(x: 476, y: 473), CGPoint(x: 700, y: 473), CGPoint(x: 952, y: 473)])
        // 文字 3 種
        place(text: "Plain 文字\n2行目 gyp", at: CGPoint(x: 1260, y: 120), style: .plain, color: .red)
        place(text: "Outlined\n縁取り", at: CGPoint(x: 1260, y: 260), style: .outlined, color: .yellow)
        place(text: "Boxed\nラベル", at: CGPoint(x: 1260, y: 400), style: .boxed, color: .blue)
        // 番号（クリック）
        model.setTool(.counter)
        for (i, point) in [CGPoint(x: 1300, y: 640), CGPoint(x: 1380, y: 640), CGPoint(x: 1460, y: 640)].enumerated() {
            style(.counter, RGBAColor.presets[i])
            model.deselect()
            model.pointerDown(point)
            model.pointerUp(point)
        }
    }

    /// 小さな画像（640×400、倍率 2 = 320×200pt）の見本。窓は最小の 760×480pt になり、まわりに余白が出る。
    func buildSmallSample() {
        style(.arrow, .red)
        drag(.arrow, [CGPoint(x: 60, y: 60), CGPoint(x: 200, y: 140), CGPoint(x: 300, y: 180)])
        style(.rectangle, .blue)
        drag(.rectangle, [CGPoint(x: 330, y: 120), CGPoint(x: 560, y: 300)])
        model.settings.mosaicPt = 6
        drag(.pixelate, [CGPoint(x: 100, y: 240), CGPoint(x: 280, y: 320)])
        model.setTool(.select)
        model.deselect()
        model.pointerDown(CGPoint(x: 330, y: 200)); model.pointerUp(CGPoint(x: 330, y: 200))  // 四角の左の辺をクリック
    }

    /// 文字の入力中の見た目。入力欄にタイプしたのと同じ経路（didChangeText）で文字を入れる。
    func startTextEditing(in canvas: EditorCanvasView) {
        place(text: "確定済みの文字", at: CGPoint(x: 700, y: 600), style: .plain, color: .red)
        model.settings.textStyle = .boxed
        model.settings.setColor(.blue, for: .text)
        model.setTool(.text)
        model.deselect()
        model.pointerDown(CGPoint(x: 700, y: 700))
        if let field = canvas.activeTextView {
            field.string = "入力中の文字\n2 行目"
            field.didChangeText()
        }
    }

    /// 緑の四角（枠）を選択する。クリックで選ぶ。
    func selectGreenRectangle() {
        model.setTool(.select)
        model.viewScale = max(model.viewScale, 0.1)
        model.pointerDown(CGPoint(x: 240, y: 664))
        model.pointerUp(CGPoint(x: 240, y: 664))
    }

    /// 切り抜きツールを選んで、枠をドラッグで作る（確定はしない）。
    func startCrop() {
        model.setTool(.crop)
        model.pointerDown(CGPoint(x: 330, y: 210))
        model.pointerDragged(CGPoint(x: 900, y: 600))
        model.pointerUp(CGPoint(x: 1320, y: 840))
    }

    /// 切り抜きを確定する（Return と同じ）。
    func applyCrop() {
        startCrop()
        model.confirmCrop()
    }
}
