import AppKit
import KiritoriCore

/// クリップボードへの書き込み。
enum Clipboard {
    /// 画像を置く。PNG と TIFF への変換は貼り付けられる時まで遅らせる（撮影直後を待たせないため）。
    static func copy(image: CGImage, scale: Double) {
        let provider = ImageProvider(image: image, scale: scale)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        current = provider  // ペーストボードは弱くしか持たないので、こちらで生かしておく
    }

    static func copy(text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        current = nil
    }

    /// クリップボードに画像があれば取り出す。
    static func image() -> CGImage? {
        let pasteboard = NSPasteboard.general
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let image = ImageCodec.load(data: data) {
                return image
            }
        }
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first {
            return ImageCodec.load(url)
        }
        return nil
    }

    private static var current: ImageProvider?

    private final class ImageProvider: NSObject, NSPasteboardItemDataProvider {
        let image: CGImage
        let scale: Double

        init(image: CGImage, scale: Double) {
            self.image = image
            self.scale = scale
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            switch type {
            case .png:
                if let data = ImageCodec.encode(image, format: .png, scale: scale) {
                    item.setData(data, forType: .png)
                }
            case .tiff:
                let rep = NSBitmapImageRep(cgImage: image)
                rep.size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
                if let data = rep.tiffRepresentation { item.setData(data, forType: .tiff) }
            default:
                break
            }
        }
    }
}
