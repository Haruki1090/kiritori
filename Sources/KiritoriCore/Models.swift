import CoreGraphics
import Foundation

/// 撮影の種類。履歴の絞り込みにも使う。
public enum CaptureKind: String, Codable, CaseIterable, Sendable {
    case area
    case window
    case fullscreen
    case imported
    /// スクロールしながら撮って縦に繋いだもの。
    case scrolling
}

/// 撮影 1 回の結果。撮影側からライブラリ・後処理へ渡す。
public struct CaptureResult {
    /// 撮った画像（ピクセル等倍）。
    public var image: CGImage
    /// 画面の倍率（Retina なら 2）。画像ピクセル ÷ scale が画面上の pt。
    public var scale: Double
    public var kind: CaptureKind
    public var createdAt: Date
    /// 撮影時に前面にいたアプリ、またはウィンドウ撮影の持ち主。
    public var appName: String?
    public var windowTitle: String?

    public init(
        image: CGImage, scale: Double, kind: CaptureKind, createdAt: Date = Date(),
        appName: String? = nil, windowTitle: String? = nil
    ) {
        self.image = image
        self.scale = scale
        self.kind = kind
        self.createdAt = createdAt
        self.appName = appName
        self.windowTitle = windowTitle
    }
}

/// ライブラリの 1 件（`items/<id>/meta.json` の中身）。
public struct ShotRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var kind: CaptureKind
    /// 原本のピクセル寸法。
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var scale: Double
    public var appName: String?
    public var windowTitle: String?
    /// 本人が付けた名前。
    public var title: String?
    public var tags: [String]
    public var favorite: Bool
    /// OCR で読んだ文字（検索用）。まだ読んでいなければ nil。
    public var ocrText: String?
    /// 注釈（annotations.json）と、焼き込んだ rendered.png があるか。
    public var hasAnnotations: Bool

    public init(
        id: String, createdAt: Date, modifiedAt: Date? = nil, kind: CaptureKind,
        pixelWidth: Int, pixelHeight: Int, scale: Double,
        appName: String? = nil, windowTitle: String? = nil, title: String? = nil,
        tags: [String] = [], favorite: Bool = false, ocrText: String? = nil,
        hasAnnotations: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt ?? createdAt
        self.kind = kind
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
        self.appName = appName
        self.windowTitle = windowTitle
        self.title = title
        self.tags = tags
        self.favorite = favorite
        self.ocrText = ocrText
        self.hasAnnotations = hasAnnotations
    }
}
