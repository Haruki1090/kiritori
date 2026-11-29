import CoreGraphics
import CoreText
import Foundation

/// 文字の組版。描画と textSize が同じ計算を使う。
enum AnnotationText {
    struct Layout {
        var lines: [CTLine]
        var lineWidths: [CGFloat]
        var ascent: CGFloat
        var lineHeight: CGFloat
        /// 文字の部分の大きさ。
        var contentSize: CGSize
        /// boxed の地の余白（それ以外は 0）。
        var padding: CGSize
        /// 箱全体（origin から右下まで）。
        var boxSize: CGSize { CGSize(width: contentSize.width + padding.width * 2, height: contentSize.height + padding.height * 2) }
    }

    private static let lock = NSLock()
    private static var fonts: [Double: CTFont] = [:]

    /// semibold のシステムフォント。
    static func font(size: Double) -> CTFont {
        lock.lock()
        defer { lock.unlock() }
        if let cached = fonts[size] { return cached }
        let cgSize = CGFloat(max(size, 1))
        let base =
            CTFontCreateUIFontForLanguage(.system, cgSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, cgSize, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.3]  // semibold
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, cgSize, nil)
        if fonts.count > 64 { fonts.removeAll() }
        fonts[size] = font
        return font
    }

    /// 文字の色は描くときのコンテキストの色を使う（縁取りと塗りを分けて描くため）。
    static func line(_ string: String, font: CTFont) -> CTLine {
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: true,
        ]
        let attributed = CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary)!
        return CTLineCreateWithAttributedString(attributed)
    }

    /// 組版の結果（行ごとの CTLine）。エディタがドラッグのたびに描き直すので、同じ文字・大きさなら使い回す。
    /// CTLine は作ったあと変わらないので、共有してよい。
    private struct LayoutKey: Hashable {
        var string: String
        var fontSize: Double
    }
    private struct Typeset {
        var lines: [CTLine]
        var widths: [CGFloat]
        var ascent: CGFloat
        var lineHeight: CGFloat
        var content: CGSize
    }
    private static var typesetCache: [LayoutKey: Typeset] = [:]

    static func layout(_ string: String, fontSize: Double, style: TextStyle) -> Layout {
        let key = LayoutKey(string: string, fontSize: fontSize)
        lock.lock()
        let cached = typesetCache[key]
        lock.unlock()
        let typeset = cached ?? makeTypeset(string, fontSize: fontSize)
        if cached == nil {
            lock.lock()
            if typesetCache.count > 256 { typesetCache.removeAll() }
            typesetCache[key] = typeset
            lock.unlock()
        }
        let padding =
            style == .boxed
            ? CGSize(width: boxPadding(fontSize).width, height: boxPadding(fontSize).height) : .zero
        return Layout(
            lines: typeset.lines, lineWidths: typeset.widths, ascent: typeset.ascent, lineHeight: typeset.lineHeight,
            contentSize: typeset.content, padding: padding)
    }

    private static func makeTypeset(_ string: String, fontSize: Double) -> Typeset {
        let font = font(size: fontSize)
        let ascent = CTFontGetAscent(font)
        let lineHeight = ascent + CTFontGetDescent(font) + CTFontGetLeading(font)
        let texts = string.components(separatedBy: "\n")
        var lines: [CTLine] = []
        var widths: [CGFloat] = []
        for text in texts {
            let line = line(text, font: font)
            lines.append(line)
            widths.append(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        let content = CGSize(width: widths.max() ?? 0, height: lineHeight * CGFloat(texts.count))
        return Typeset(lines: lines, widths: widths, ascent: ascent, lineHeight: lineHeight, content: content)
    }

    static func boxPadding(_ fontSize: Double) -> CGSize { CGSize(width: fontSize * 0.45, height: fontSize * 0.25) }
    static func boxCornerRadius(_ fontSize: Double) -> Double { fontSize * 0.3 }
    /// outlined の縁取りが文字の外へはみ出す幅。
    static func outlineWidth(_ fontSize: Double) -> Double { max(fontSize * 0.07, 1) }
}
