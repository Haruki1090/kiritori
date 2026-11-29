import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFormat: String, Codable, CaseIterable, Sendable {
    case png
    case jpeg

    public var fileExtension: String { self == .png ? "png" : "jpg" }
    var typeIdentifier: CFString {
        (self == .png ? UTType.png.identifier : UTType.jpeg.identifier) as CFString
    }
}

public enum ImageCodecError: Error {
    case encodeFailed
}

/// 画像の読み書き。AppKit は使わない。
public enum ImageCodec {
    /// 画像をデータにする。`scale` は DPI として記録する（2 なら 144dpi。Preview で画面と同じ大きさに出る）。
    public static func encode(
        _ image: CGImage, format: ImageFormat = .png, scale: Double = 1, quality: Double = 0.9
    ) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.typeIdentifier, 1, nil) else {
            return nil
        }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72.0 * scale,
            kCGImagePropertyDPIHeight: 72.0 * scale,
        ]
        if format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    public static func write(
        _ image: CGImage, to url: URL, format: ImageFormat = .png, scale: Double = 1,
        quality: Double = 0.9
    ) throws {
        guard let data = encode(image, format: format, scale: scale, quality: quality) else {
            throw ImageCodecError.encodeFailed
        }
        try data.write(to: url, options: .atomic)
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: true] as CFDictionary)
    }

    public static func load(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// 長辺が `maxPixel` 以下になるよう縮める。元が小さければそのまま返す。
    public static func scaled(_ image: CGImage, maxPixel: Int) -> CGImage {
        let longSide = max(image.width, image.height)
        guard longSide > maxPixel, maxPixel > 0 else { return image }
        let ratio = Double(maxPixel) / Double(longSide)
        let w = max(1, Int((Double(image.width) * ratio).rounded()))
        let h = max(1, Int((Double(image.height) * ratio).rounded()))
        guard
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}
