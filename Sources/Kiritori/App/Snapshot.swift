import AppKit
import KiritoriCore

/// 画面に出さずにビューを画像にする（見た目の確認用）。
/// NSVisualEffectView のぼかしなど、合成が要るものは写らない。
@MainActor
enum Snapshot {
    static func image(of view: NSView, scale: CGFloat = 2) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    /// 窓の中身（タイトルバーは含まない）を PNG に書く。窓は画面に出さなくてよい。
    @discardableResult
    static func write(_ view: NSView, to url: URL, scale: CGFloat = 2) -> Bool {
        guard let image = image(of: view, scale: scale) else { return false }
        return (try? ImageCodec.write(image, to: url, scale: Double(scale))) != nil
    }
}
