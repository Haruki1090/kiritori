import CoreGraphics
import Foundation

// 注釈のモデル。JSON にして annotations.json に保存する。
// 形を変えると過去の保存が読めなくなるので、キー名・case 名・引数ラベルを変えない。
// 座標と大きさはすべて原本画像のピクセル、原点は左上、y は下向き（docs/CONTRACT.md）。

/// sRGB の色。r,g,b,a は 0...1。
public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// 0xRRGGBB から作る。
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255,
            b: Double(hex & 0xFF) / 255, a: alpha)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    /// 見た目の明るさ（0...1）。
    public var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }
    /// 明るい色か。文字の縁取りや、地の上の文字色を白黒どちらにするかの判断に使う。
    public var isLight: Bool { luminance > 0.6 }

    public static let red = RGBAColor(hex: 0xFF3B30)
    public static let orange = RGBAColor(hex: 0xFF9500)
    public static let yellow = RGBAColor(hex: 0xFFCC00)
    public static let green = RGBAColor(hex: 0x34C759)
    public static let blue = RGBAColor(hex: 0x007AFF)
    public static let purple = RGBAColor(hex: 0xAF52DE)
    public static let black = RGBAColor(r: 0, g: 0, b: 0)
    public static let white = RGBAColor(r: 1, g: 1, b: 1)
    /// 色の選択肢の並び順。
    public static let presets: [RGBAColor] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]
}

public enum ArrowStyle: String, Codable, CaseIterable, Sendable { case filled, line, double, curved }
public enum TextStyle: String, Codable, CaseIterable, Sendable { case plain, outlined, boxed }

public enum Shape: Codable, Equatable, Sendable {
    case arrow(from: CGPoint, to: CGPoint, control: CGPoint?, style: ArrowStyle)
    case line(from: CGPoint, to: CGPoint)
    case rectangle(rect: CGRect, filled: Bool)
    case ellipse(rect: CGRect, filled: Bool)
    case pencil(points: [CGPoint])
    case highlighter(points: [CGPoint])
    case text(origin: CGPoint, string: String, fontSize: Double, style: TextStyle)
    case counter(center: CGPoint, number: Int)
    case pixelate(rect: CGRect, blockSize: Double)
    case blur(rect: CGRect, radius: Double)
    case spotlight(rect: CGRect)
}

public struct Annotation: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var shape: Shape
    public var color: RGBAColor
    public var lineWidth: Double

    public init(id: UUID = UUID(), shape: Shape, color: RGBAColor, lineWidth: Double) {
        self.id = id
        self.shape = shape
        self.color = color
        self.lineWidth = lineWidth
    }
}

public enum AnnotationDocumentError: Error, Equatable {
    /// 読めない新しい版で保存されている。
    case unsupportedVersion(Int)
}

public struct AnnotationDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// 原本のピクセル寸法。
    public var canvasSize: CGSize
    /// 切り抜き（原本ピクセル）。nil なら全体。
    public var crop: CGRect?
    /// 配列の後ろほど手前。
    public var items: [Annotation]

    public init(
        version: Int = AnnotationDocument.currentVersion, canvasSize: CGSize, crop: CGRect? = nil,
        items: [Annotation] = []
    ) {
        self.version = version
        self.canvasSize = canvasSize
        self.crop = crop
        self.items = items
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> AnnotationDocument {
        let document = try JSONDecoder().decode(AnnotationDocument.self, from: data)
        guard document.version <= currentVersion else {
            throw AnnotationDocumentError.unsupportedVersion(document.version)
        }
        return document
    }
}
