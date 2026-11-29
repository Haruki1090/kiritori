import AppKit
import KiritoriCore

/// 検証用の命令（画面には窓を出さない）。
///
///     Kiritori --probe quickaccess-snapshot <出力.png>   カードを「通常」「カーソルを載せた状態」で並べて PNG に書く
///                                                         （<出力>-dark.png にダークも書く）
///     Kiritori --probe pin-snapshot <出力.png>           固定表示の「通常」「ロック中」を PNG に書く（同じく -dark.png も）
///     Kiritori --probe quickaccess-timing [--prewarmed]   present(itemID:) を 5 回呼び、1 回ごとの所要時間（ms）を出す
///
/// 本物のライブラリを汚さないよう、`KIRITORI_DATA_ROOT` が無いときは動かない。
enum QuickAccessProbe {
    /// `Kiritori --probe <名前> …` のうち、この機能の検証用の命令を処理する。扱ったら true。
    @MainActor
    static func run(_ args: [String]) async throws -> Bool {
        switch args.first {
        case "quickaccess-snapshot":
            try requireDataRoot()
            try await snapshot(args)
            return true
        case "pin-snapshot":
            try requireDataRoot()
            try await PinProbe.snapshot(args)
            return true
        case "quickaccess-timing":
            try requireDataRoot()
            try await timing()
            return true
        default:
            return false
        }
    }

    static func requireDataRoot() throws {
        guard let root = ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"], !root.isEmpty else {
            throw ProbeError("KIRITORI_DATA_ROOT を指定してください（本物のライブラリに書かないため）")
        }
    }

    // MARK: quickaccess-snapshot

    @MainActor
    private static func snapshot(_ args: [String]) async throws {
        guard args.count >= 2 else { throw ProbeError("usage: quickaccess-snapshot <出力.png>") }
        let out = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        let landscape = try await ProbeImages.addToLibrary(width: 1200, height: 800, scale: 2, title: "横長", palette: 0)
        let portrait = try await ProbeImages.addToLibrary(width: 600, height: 1000, scale: 2, title: "縦長", palette: 1)

        for dark in [false, true] {
            let url = dark ? out.darkVariant : out
            try ProbeCanvas.render(dark: dark, size: NSSize(width: 520, height: 440), to: url) { canvas in
                canvas.addColumnTitle("通常", x: 0, width: 260, y: 440 - 30)
                canvas.addColumnTitle("カーソルを載せた状態", x: 260, width: 260, y: 440 - 30)
                var rowTop: CGFloat = 440 - 40
                for item in [landscape, portrait] {
                    let size = QuickAccessCardView.cardSize(forPointSize: item.pointSize)
                    let rowHeight: CGFloat = 190
                    for (column, hover) in [(0, false), (1, true)] {
                        guard let image = Library.shared.image(for: item.id) else { continue }
                        let view = QuickAccessCardView(
                            itemID: item.id, image: image, pixelWidth: item.pixelWidth, pixelHeight: item.pixelHeight,
                            size: size)
                        view.setHovering(hover, animated: false)
                        let frame = NSRect(
                            x: CGFloat(column) * 260 + (260 - size.width) / 2, y: rowTop - rowHeight / 2 - size.height / 2,
                            width: size.width, height: size.height)
                        canvas.addCard(view, frame: frame, cornerRadius: QuickAccessCardView.cornerRadius)
                    }
                    rowTop -= rowHeight
                }
            }
            print("wrote \(url.path)")
        }
    }

    // MARK: quickaccess-timing

    @MainActor
    private static func timing() async throws {
        // 撮影直後と同じ大きさ（Retina の全画面 2880×1800）の画像を 5 件入れてから測る。
        var ids: [String] = []
        for i in 0..<5 {
            ids.append(try await ProbeImages.addToLibrary(width: 2880, height: 1800, scale: 2, title: "#\(i + 1)", palette: i % 2).id)
        }
        // 撮影の準備（起動時の prewarm）で済んでいる分は、測る前に済ませておく。
        _ = ScreenCapturer.shared
        // 初回の読み込みを除いた数字も見たいときは `--prewarmed` を付ける。
        if CommandLine.arguments.contains("--prewarmed") { QuickAccessController.shared.prewarm() }
        QuickAccessController.headless = true
        print("quickaccess-timing: 窓は出さずに present(itemID:) だけを測る（窓を画面に出す時間は含まない）")
        for (i, id) in ids.enumerated() {
            let t = Perf.now()
            QuickAccessController.shared.present(itemID: id)
            print(String(format: "present #%d: %.2f ms", i + 1, (Perf.now() - t) * 1000))
        }
        print("cards: \(QuickAccessController.shared.cards.count)")
    }
}

struct ProbeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension URL {
    /// `foo.png` → `foo-dark.png`
    var darkVariant: URL {
        deletingLastPathComponent().appendingPathComponent(
            deletingPathExtension().lastPathComponent + "-dark." + pathExtension)
    }
}

// MARK: 合成画像

enum ProbeImages {
    /// 文字と模様のある画像を作り、ライブラリへ入れる（ディスクへの書き込みが終わるまで待つ）。
    @MainActor
    static func addToLibrary(width: Int, height: Int, scale: Double, title: String, palette: Int) async throws -> ShotRecord {
        guard let image = make(width: width, height: height, title: title, palette: palette) else {
            throw ProbeError("画像を作れません")
        }
        let item = Library.shared.add(CaptureResult(image: image, scale: scale, kind: .area, appName: "Probe"))
        await Library.shared.waitUntilSaved(item.id)
        return item
    }

    /// グラデーション・方眼・図形・文字を描いた画像。
    static func make(width: Int, height: Int, title: String, palette: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let colors: [CGFloat] =
            palette == 0
            ? [0.20, 0.45, 0.90, 1, 0.95, 0.85, 0.45, 1]
            : [0.85, 0.30, 0.45, 1, 0.30, 0.75, 0.65, 1]
        if let gradient = CGGradient(colorSpace: space, colorComponents: colors, locations: [0, 1], count: 2) {
            ctx.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
        }
        // 方眼
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        ctx.setLineWidth(max(1, CGFloat(min(width, height)) / 400))
        let step = CGFloat(max(width, height)) / 20
        var x: CGFloat = 0
        while x <= CGFloat(width) {
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: CGFloat(height)))
            x += step
        }
        var y: CGFloat = 0
        while y <= CGFloat(height) {
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: CGFloat(width), y: y))
            y += step
        }
        ctx.strokePath()
        // 図形
        let unit = CGFloat(min(width, height))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: unit * 0.08, y: unit * 0.08, width: unit * 0.22, height: unit * 0.22))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.15, alpha: 0.8))
        ctx.fill(CGRect(x: CGFloat(width) - unit * 0.38, y: unit * 0.08, width: unit * 0.3, height: unit * 0.18))
        // 文字
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let big: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: unit * 0.16, weight: .bold), .foregroundColor: NSColor.white,
        ]
        let small: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: unit * 0.055, weight: .medium), .foregroundColor: NSColor.white,
        ]
        NSString(string: "Kiritori").draw(at: NSPoint(x: unit * 0.08, y: CGFloat(height) * 0.55), withAttributes: big)
        NSString(string: "\(title) \(width) × \(height) px").draw(
            at: NSPoint(x: unit * 0.08, y: CGFloat(height) * 0.55 - unit * 0.1), withAttributes: small)
        NSString(string: "サンプル画像 / 0123456789").draw(
            at: NSPoint(x: unit * 0.08, y: CGFloat(height) * 0.55 - unit * 0.18), withAttributes: small)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

// MARK: 並べて 1 枚の PNG にする台紙

/// 窓は作るだけで画面には出さない。台紙の上に、影つきでカードを並べる。
/// 実際の窓の影は OS が付けるので、ここでは近い見た目の影を台紙に描いて代わりにする。
@MainActor
final class ProbeCanvas: NSView {
    private var shadowFrames: [(NSRect, CGFloat)] = []

    func addCard(_ view: NSView, frame: NSRect, cornerRadius: CGFloat) {
        view.frame = frame
        shadowFrames.append((frame, cornerRadius))
        addSubview(view)
    }

    func addColumnTitle(_ text: String, x: CGFloat, width: CGFloat, y: CGFloat) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.frame = NSRect(x: x, y: y, width: width, height: 18)
        addSubview(label)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        for (frame, radius) in shadowFrames {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
            shadow.shadowBlurRadius = 16
            shadow.shadowOffset = NSSize(width: 0, height: -6)
            shadow.set()
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// 台紙を作って PNG に書く。`dark` ならダークアピアランスで書く。
    static func render(dark: Bool, size: NSSize, to url: URL, build: (ProbeCanvas) -> Void) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        defer { NSApp.appearance = nil }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        let canvas = ProbeCanvas(frame: NSRect(origin: .zero, size: size))
        window.contentView = canvas
        build(canvas)
        canvas.layoutSubtreeIfNeeded()
        canvas.displayIfNeeded()
        guard Snapshot.write(canvas, to: url) else { throw ProbeError("PNG を書けません: \(url.path)") }
    }
}
