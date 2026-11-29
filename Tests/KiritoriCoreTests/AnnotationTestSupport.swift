import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

@testable import KiritoriCore

/// RGBA（sRGB・非乗算に近い不透明画素）をバイト列で持つ。row 0 が画像の上端。
struct AnnotPixels {
    var width: Int
    var height: Int
    var bytes: [UInt8]

    init(_ image: CGImage) {
        let width = image.width
        let height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        self.width = width
        self.height = height
        self.bytes = buffer
    }

    func pixel(_ x: Int, _ y: Int) -> [UInt8] {
        let i = (y * width + x) * 4
        return Array(bytes[i..<(i + 4)])
    }
    func channel(_ x: Int, _ y: Int, _ c: Int) -> Int { Int(bytes[(y * width + x) * 4 + c]) }
    func luma(_ x: Int, _ y: Int) -> Double {
        0.299 * Double(channel(x, y, 0)) + 0.587 * Double(channel(x, y, 1)) + 0.114 * Double(channel(x, y, 2))
    }
}

/// 決まった乱数列でノイズ画像を作る（毎回同じ）。
func annotNoiseImage(width: Int, height: Int, seed: UInt64 = 12345) -> CGImage {
    var state = seed
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for i in 0..<(width * height) {
        for c in 0..<3 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[i * 4 + c] = UInt8(truncatingIfNeeded: state >> 33)
        }
    }
    return annotImage(bytes: bytes, width: width, height: height)
}

/// なめらかなグラデーション。
func annotGradientImage(width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let i = (y * width + x) * 4
            bytes[i] = UInt8(x * 255 / max(width - 1, 1))
            bytes[i + 1] = UInt8(y * 255 / max(height - 1, 1))
            bytes[i + 2] = UInt8((x + y) * 255 / max(width + height - 2, 1))
        }
    }
    return annotImage(bytes: bytes, width: width, height: height)
}

func annotSolidImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for i in 0..<(width * height) {
        bytes[i * 4] = r
        bytes[i * 4 + 1] = g
        bytes[i * 4 + 2] = b
    }
    return annotImage(bytes: bytes, width: width, height: height)
}

func annotImage(bytes: [UInt8], width: Int, height: Int) -> CGImage {
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func annotDocument(_ base: CGImage, _ items: [Annotation], crop: CGRect? = nil) -> AnnotationDocument {
    AnnotationDocument(
        canvasSize: CGSize(width: base.width, height: base.height), crop: crop, items: items)
}

func annotItem(_ shape: Shape, color: RGBAColor = .red, lineWidth: Double = 4) -> Annotation {
    Annotation(shape: shape, color: color, lineWidth: lineWidth)
}

/// パッケージのルート（このファイルの 3 つ上）。
let annotPackageRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func annotWritePNG(_ image: CGImage, to relativePath: String) throws -> URL {
    let url = annotPackageRoot.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ImageCodec.write(image, to: url)
    return url
}
