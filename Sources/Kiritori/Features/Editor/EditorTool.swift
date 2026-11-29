import AppKit
import KiritoriCore

/// エディタのツール。
enum EditorTool: String, CaseIterable, Codable {
    case select, arrow, line, rectangle, filledRectangle, ellipse, pen, highlighter, text, counter
    case pixelate, blur, spotlight, crop

    var title: String {
        switch self {
        case .select: return "選択"
        case .arrow: return "矢印"
        case .line: return "線"
        case .rectangle: return "四角"
        case .filledRectangle: return "塗り四角"
        case .ellipse: return "楕円"
        case .pen: return "ペン"
        case .highlighter: return "蛍光ペン"
        case .text: return "文字"
        case .counter: return "番号"
        case .pixelate: return "モザイク"
        case .blur: return "ぼかし"
        case .spotlight: return "スポットライト"
        case .crop: return "切り抜き"
        }
    }

    /// 1 文字のショートカット（大文字で持つ）。
    var shortcut: String {
        switch self {
        case .select: return "V"
        case .arrow: return "A"
        case .line: return "L"
        case .rectangle: return "R"
        case .filledRectangle: return "F"
        case .ellipse: return "O"
        case .pen: return "P"
        case .highlighter: return "H"
        case .text: return "T"
        case .counter: return "N"
        case .pixelate: return "M"
        case .blur: return "B"
        case .spotlight: return "S"
        case .crop: return "C"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .filledRectangle: return "rectangle.fill"
        case .ellipse: return "circle"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle.fill"
        case .pixelate: return "squareshape.split.3x3"
        case .blur: return "drop.halffull"
        case .spotlight: return "flashlight.on.fill"
        case .crop: return "crop"
        }
    }

    var tooltip: String { "\(title)（\(shortcut)）" }

    static func forShortcut(_ key: String) -> EditorTool? {
        allCases.first { $0.shortcut == key.uppercased() }
    }

    /// ドラッグで新しい注釈を作るツールか（選択・切り抜き・文字・番号を除く）。
    var dragCreates: Bool {
        switch self {
        case .select, .crop, .text, .counter: return false
        default: return true
        }
    }
}

/// 設定パネルに出す部品の種類。
enum EditorControl: Hashable {
    case color, width, arrowStyle, textStyle, textSize, mosaic, blur
}

/// 色・太さ・形などの既定値（ツールごと）。`extension Preferences` で保存する。
/// 太さ・文字の大きさ・粗さは pt で持ち、注釈にするときに「× 倍率」でピクセルにする。
struct EditorToolSettings: Codable, Equatable {
    static let widthsPt: [Double] = [2, 4, 7]
    static let textSizesPt: [Double] = [14, 18, 24, 36]
    static let effectRangePt: ClosedRange<Double> = 4...24

    var colors: [String: RGBAColor]
    var widthIndexes: [String: Int]
    var arrowStyle: ArrowStyle
    var textStyle: TextStyle
    var textSizeIndex: Int
    var mosaicPt: Double
    var blurPt: Double

    static let initial = EditorToolSettings(
        colors: [EditorTool.highlighter.rawValue: .yellow],
        widthIndexes: [EditorTool.highlighter.rawValue: 0],
        arrowStyle: .filled, textStyle: .outlined, textSizeIndex: 1, mosaicPt: 8, blurPt: 8)

    func color(for tool: EditorTool) -> RGBAColor { colors[tool.rawValue] ?? .red }
    func widthIndex(for tool: EditorTool) -> Int {
        min(max(widthIndexes[tool.rawValue] ?? 1, 0), Self.widthsPt.count - 1)
    }
    mutating func setColor(_ color: RGBAColor, for tool: EditorTool) { colors[tool.rawValue] = color }
    mutating func setWidthIndex(_ index: Int, for tool: EditorTool) { widthIndexes[tool.rawValue] = index }
}

extension Preferences {
    /// エディタの既定の色・太さなど。選択が無いときの設定変更はここに覚える。
    static var editorToolSettings: EditorToolSettings {
        get {
            guard let data = defaults.data(forKey: "editorToolSettings"),
                let settings = try? JSONDecoder().decode(EditorToolSettings.self, from: data)
            else { return .initial }
            return settings
        }
        set { set(try? JSONEncoder().encode(newValue), "editorToolSettings") }
    }
}

extension Annotation {
    /// この注釈に効く設定。
    var editorControls: Set<EditorControl> {
        switch shape {
        case .arrow: return [.color, .width, .arrowStyle]
        case .line, .pencil, .highlighter, .counter: return [.color, .width]
        case .rectangle(_, let filled), .ellipse(_, let filled): return filled ? [.color] : [.color, .width]
        case .text: return [.color, .textStyle, .textSize]
        case .pixelate: return [.mosaic]
        case .blur: return [.blur]
        case .spotlight: return []
        }
    }
}

extension EditorTool {
    /// このツールで新しく作る注釈に効く設定。
    var editorControls: Set<EditorControl> {
        switch self {
        case .arrow: return [.color, .width, .arrowStyle]
        case .line, .rectangle, .ellipse, .pen, .highlighter, .counter: return [.color, .width]
        case .filledRectangle: return [.color]
        case .text: return [.color, .textStyle, .textSize]
        case .pixelate: return [.mosaic]
        case .blur: return [.blur]
        case .select, .spotlight, .crop: return []
        }
    }
}
