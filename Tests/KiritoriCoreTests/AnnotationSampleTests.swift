import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import KiritoriCore

/// 見本画像と速度の計測。画像は `build/verify/` に書き、人の目で確かめる。
@Suite(.serialized) struct AnnotationSampleTests {
    /// 文字や模様のある原本を CoreGraphics で合成する（y 上向きの普通の ctx に描く）。
    static func makeBase(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let gradient = CGGradient(
            colorsSpace: space,
            colors: [
                CGColor(srgbRed: 0.93, green: 0.95, blue: 0.99, alpha: 1),
                CGColor(srgbRed: 0.78, green: 0.86, blue: 0.97, alpha: 1),
            ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        // 格子
        ctx.setStrokeColor(CGColor(srgbRed: 0.6, green: 0.7, blue: 0.85, alpha: 0.5))
        ctx.setLineWidth(1)
        for x in stride(from: CGFloat(0), through: w, by: 80) { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)) }
        for y in stride(from: CGFloat(0), through: h, by: 80) { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)) }
        ctx.strokePath()
        // 色のパネル
        let panels: [(CGRect, CGColor)] = [
            (CGRect(x: w * 0.04, y: h * 0.62, width: w * 0.2, height: h * 0.3), CGColor(srgbRed: 0.2, green: 0.45, blue: 0.85, alpha: 1)),
            (CGRect(x: w * 0.30, y: h * 0.10, width: w * 0.16, height: h * 0.2), CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)),
            (CGRect(x: w * 0.80, y: h * 0.55, width: w * 0.15, height: h * 0.3), CGColor(srgbRed: 0.3, green: 0.7, blue: 0.45, alpha: 1)),
        ]
        for (rect, color) in panels {
            ctx.setFillColor(color)
            ctx.fill(rect)
        }
        // 文字（読める大きさ・小さい字・日本語）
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
            text("Customer \(1000 + i)   jane.doe\(i)@example.com   ¥\(120_000 + i * 7_310)", x: w * 0.30, y: h * 0.70 - CGFloat(i) * h * 0.03, size: h * 0.02, color: dark)
        }
        text("機密: 山田太郎 090-1234-5678", x: w * 0.30, y: h * 0.36, size: h * 0.025, color: dark)
        text("Sign in", x: w * 0.82, y: h * 0.72, size: h * 0.03, color: .white)
        text("Left / Top marker: F", x: w * 0.05, y: h * 0.50, size: h * 0.03, color: dark)
        return ctx.makeImage()!
    }

    /// 全種類の注釈を 1 枚に載せた文書（1600×1000 用）。
    static func sampleDocument(base: CGImage) -> AnnotationDocument {
        var items: [Annotation] = []
        func add(_ shape: Shape, _ color: RGBAColor = .red, _ lineWidth: Double = 5) {
            items.append(Annotation(shape: shape, color: color, lineWidth: lineWidth))
        }
        // モザイクとぼかし（個人情報の行）
        add(.pixelate(rect: CGRect(x: 500, y: 255, width: 620, height: 90), blockSize: 14))
        add(.blur(rect: CGRect(x: 500, y: 345, width: 620, height: 100), radius: 7))
        // スポットライト（中央を残して周りを暗く）
        add(.spotlight(rect: CGRect(x: 60, y: 120, width: 1180, height: 760)))
        // 矢印 4 種
        add(.arrow(from: CGPoint(x: 120, y: 60), to: CGPoint(x: 330, y: 190), control: nil, style: .filled), .red, 6)
        add(.arrow(from: CGPoint(x: 120, y: 330), to: CGPoint(x: 330, y: 330), control: nil, style: .line), .orange, 5)
        add(.arrow(from: CGPoint(x: 120, y: 460), to: CGPoint(x: 330, y: 400), control: nil, style: .double), .blue, 5)
        add(.arrow(from: CGPoint(x: 120, y: 560), to: CGPoint(x: 330, y: 560), control: CGPoint(x: 225, y: 500), style: .curved), .purple, 5)
        // 図形
        add(.rectangle(rect: CGRect(x: 90, y: 660, width: 300, height: 140), filled: false), .green, 6)
        add(.ellipse(rect: CGRect(x: 420, y: 640, width: 220, height: 160), filled: false), .red, 6)
        add(.rectangle(rect: CGRect(x: 700, y: 640, width: 160, height: 100), filled: true), RGBAColor(hex: 0x34C759, alpha: 0.6), 4)
        add(.ellipse(rect: CGRect(x: 900, y: 640, width: 120, height: 120), filled: true), RGBAColor(hex: 0x007AFF, alpha: 0.6), 4)
        add(.line(from: CGPoint(x: 1050, y: 640), to: CGPoint(x: 1200, y: 780)), .black, 4)
        add(.pencil(points: stride(from: 0.0, through: 1.0, by: 0.05).map { CGPoint(x: 700 + $0 * 300, y: 800 + sin($0 * 12) * 30) }), .red, 5)
        add(.highlighter(points: [CGPoint(x: 476, y: 473), CGPoint(x: 952, y: 473)]), .yellow, 5)
        // 文字 3 種
        add(.text(origin: CGPoint(x: 1260, y: 120), string: "Plain 文字\n2行目 gyp", fontSize: 40, style: .plain), .red)
        add(.text(origin: CGPoint(x: 1260, y: 260), string: "Outlined\n縁取り", fontSize: 40, style: .outlined), .yellow)
        add(.text(origin: CGPoint(x: 1260, y: 400), string: "Boxed\nラベル", fontSize: 40, style: .boxed), .blue)
        add(.text(origin: CGPoint(x: 1260, y: 540), string: "Boxed light", fontSize: 32, style: .boxed), .yellow)
        // 番号
        for (i, point) in [CGPoint(x: 1300, y: 700), CGPoint(x: 1380, y: 700), CGPoint(x: 1460, y: 700), CGPoint(x: 1540, y: 700)].enumerated() {
            add(.counter(center: point, number: [1, 2, 3, 12][i]), RGBAColor.presets[i], 5)
        }
        return AnnotationDocument(canvasSize: CGSize(width: base.width, height: base.height), items: items)
    }

    @Test func writeAnnotationSample() throws {
        let base = Self.makeBase(width: 1600, height: 1000)
        let document = Self.sampleDocument(base: base)
        let output = try #require(AnnotationRenderer.render(document, base: base, cache: EffectCache()))
        #expect(output.width == 1600 && output.height == 1000)
        let url = try annotWritePNG(output, to: "build/verify/annotations-sample.png")
        _ = try annotWritePNG(base, to: "build/verify/annotations-sample-base.png")
        #expect(FileManager.default.fileExists(atPath: url.path))
        // 文書も保存できる（annotations.json の見本）
        try document.encoded().write(to: annotPackageRoot.appendingPathComponent("build/verify/annotations-sample.json"))
        // 切り抜きも見本に
        var cropped = document
        cropped.crop = CGRect(x: 400, y: 200, width: 800, height: 500)
        let croppedImage = try #require(AnnotationRenderer.render(cropped, base: base))
        _ = try annotWritePNG(croppedImage, to: "build/verify/annotations-sample-crop.png")
    }

    /// 3600×2338 の原本に注釈 20 個とモザイク 3 つを載せた文書の draw の時間。キャッシュが温まった状態で測る。
    @Test func measureDrawTimeWithWarmCache() throws {
        let width = 3600, height = 2338
        let base = Self.makeBase(width: width, height: height)
        var items: [Annotation] = []
        func add(_ shape: Shape, _ color: RGBAColor = .red, _ lineWidth: Double = 6) {
            items.append(Annotation(shape: shape, color: color, lineWidth: lineWidth))
        }
        add(.pixelate(rect: CGRect(x: 1100, y: 600, width: 1300, height: 220), blockSize: 20))
        add(.pixelate(rect: CGRect(x: 200, y: 1500, width: 900, height: 400), blockSize: 16))
        add(.pixelate(rect: CGRect(x: 2600, y: 300, width: 700, height: 500), blockSize: 24))
        for i in 0..<4 {
            add(.arrow(from: CGPoint(x: 100 + i * 200, y: 100), to: CGPoint(x: 400 + i * 200, y: 400), control: i == 3 ? CGPoint(x: 400, y: 150) : nil, style: ArrowStyle.allCases[i]))
        }
        add(.rectangle(rect: CGRect(x: 300, y: 900, width: 600, height: 300), filled: false), .green)
        add(.ellipse(rect: CGRect(x: 1000, y: 900, width: 500, height: 300), filled: false), .blue)
        add(.rectangle(rect: CGRect(x: 1700, y: 900, width: 300, height: 300), filled: true), RGBAColor(hex: 0x34C759, alpha: 0.5))
        add(.line(from: CGPoint(x: 2200, y: 900), to: CGPoint(x: 2800, y: 1200)), .black)
        add(.pencil(points: (0..<80).map { CGPoint(x: 300 + Double($0) * 20, y: 1700 + sin(Double($0) / 5) * 80) }))
        add(.highlighter(points: [CGPoint(x: 1100, y: 640), CGPoint(x: 2400, y: 640)]), .yellow)
        for (i, style) in TextStyle.allCases.enumerated() {
            add(.text(origin: CGPoint(x: 2300 + i * 10, y: 1400 + i * 150), string: "注釈 Text \(style.rawValue)\n2 行目", fontSize: 56, style: style), [.red, .yellow, .blue][i])
        }
        for i in 0..<7 {
            add(.counter(center: CGPoint(x: 400 + i * 120, y: 2100), number: i + 1), RGBAColor.presets[i], 6)
        }
        let annotationCount = items.filter { if case .pixelate = $0.shape { return false } else { return true } }.count
        #expect(annotationCount == 20)
        let document = AnnotationDocument(canvasSize: CGSize(width: width, height: height), items: items)

        let ctx = try #require(AnnotationEffects.makeContext(width: width, height: height, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let cache = EffectCache()

        func millis(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
        let cold = millis { AnnotationRenderer.draw(document, base: base, in: ctx, cache: cache) }
        let runs = 30
        var times = (0..<runs).map { _ in millis { AnnotationRenderer.draw(document, base: base, in: ctx, cache: cache) } }
        times.sort()
        let median = times[runs / 2]
        // 比較用：注釈なし（原本を描くだけ）の時間。warm 時の大半はここ。
        let empty = AnnotationDocument(canvasSize: CGSize(width: width, height: height))
        var baseOnly = (0..<runs).map { _ in millis { AnnotationRenderer.draw(empty, base: base, in: ctx, cache: cache) } }
        baseOnly.sort()
        #if DEBUG
            let configuration = "debug build"
        #else
            let configuration = "release build"
        #endif
        let report = String(
            format: "draw %dx%d, annotations=%d, pixelate=3, warm cache, %d runs: median %.1f ms, min %.1f ms, max %.1f ms (cold first draw %.1f ms); base only: median %.1f ms  [%@]",
            width, height, annotationCount, runs, median, times.first!, times.last!, cold, baseOnly[runs / 2],
            configuration)
        print("PERF:", report)
        let url = annotPackageRoot.appendingPathComponent("build/verify/annotations-perf.txt")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try (existing + report + "\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(cache.misses == 3 && cache.hits >= runs * 3)
        #expect(median > 0)
    }
}
