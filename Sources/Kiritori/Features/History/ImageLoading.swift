import AppKit
import ImageIO
import KiritoriCore

/// 画像の読み込みは裏のキューで行い、メインスレッドを止めない。
/// 読んだ縮小画像は `ImageCache` に置き、画面側は先にキャッシュを同期で引く（スクロールで見えた瞬間に出せる）。
final class ImageCache: @unchecked Sendable {
    static let thumbnails = ImageCache(countLimit: 800)
    static let previews = ImageCache(countLimit: 6)

    private let cache = NSCache<NSString, NSImage>()

    init(countLimit: Int) {
        cache.countLimit = countLimit
    }

    func image(forKey key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    func set(_ image: NSImage, forKey key: String) { cache.setObject(image, forKey: key as NSString) }
}

extension ShotRecord {
    /// 画像の取り違え・古い画像の使い回しを避けるキー（注釈を保存すると modifiedAt が変わる）。
    var imageKey: String { "\(id)@\(Int(modifiedAt.timeIntervalSince1970 * 1000))" }
}

enum ImageLoading {
    private static let queue = DispatchQueue(label: "kiritori.history.images", qos: .userInitiated, attributes: .concurrent)

    /// ファイルから、長辺が `maxPixel` 以下の画像を読む。デコードまで裏で終える。ファイルが無ければ nil。
    static func load(_ url: URL, maxPixel: Int, key: String, cache: ImageCache) async -> NSImage? {
        if let hit = cache.image(forKey: key) { return hit }
        let cancelled = CancelFlag()
        let image: NSImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    if cancelled.isSet {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: downsampled(url, maxPixel: maxPixel))
                }
            }
        } onCancel: {
            cancelled.set()
        }
        if let image { cache.set(image, forKey: key) }
        return image
    }

    /// キャッシュを見ずに読み直し、読めたらキャッシュを置き換える。
    static func reload(_ url: URL, maxPixel: Int, key: String, cache: ImageCache) async -> NSImage? {
        let image: NSImage? = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: downsampled(url, maxPixel: maxPixel)) }
        }
        if let image { cache.set(image, forKey: key) }
        return image
    }

    /// 同期版（検証用の命令で、描画の前にキャッシュを温めるのに使う）。
    static func loadNow(_ url: URL, maxPixel: Int, key: String, cache: ImageCache) -> NSImage? {
        if let hit = cache.image(forKey: key) { return hit }
        guard let image = downsampled(url, maxPixel: maxPixel) else { return nil }
        cache.set(image, forKey: key)
        return image
    }

    /// 原寸の画像を裏で読む（コピーなど）。
    static func loadFull(_ url: URL) async -> CGImage? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: ImageCodec.load(url)) }
        }
    }

    static func downsampled(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }
}

/// 一覧のサムネイルと、詳細のプレビューを引く。
@MainActor
enum HistoryImages {
    static let thumbMaxPixel = 480
    static let previewMaxPixel = 900

    static func cachedThumbnail(_ item: ShotRecord) -> NSImage? {
        ImageCache.thumbnails.image(forKey: item.imageKey)
    }

    static func cachedPreview(_ item: ShotRecord) -> NSImage? {
        ImageCache.previews.image(forKey: item.imageKey)
    }

    /// サムネイル。ディスクに縮小画像がまだ無い（撮った直後）ときは `Library.thumbnail(for:)` に任せる。
    static func thumbnail(_ item: ShotRecord) async -> NSImage? {
        // ディスクより新しい状態（保存中・保存に失敗した注釈）があるなら、ディスクの古い絵を出さない。
        if Library.shared.isSaving(item.id) || Library.shared.hasMemoryOnlyState(item.id) {
            return Library.shared.thumbnail(for: item.id)
        }
        let url = Library.shared.store.thumbURL(item.id)
        if let image = await ImageLoading.load(url, maxPixel: thumbMaxPixel, key: item.imageKey, cache: .thumbnails) {
            return image
        }
        if Task.isCancelled { return nil }
        return Library.shared.thumbnail(for: item.id)
    }

    /// 詳細の大きめのプレビュー。ディスクに無ければ（撮った直後）ライブラリが持つ画像を使う。
    static func preview(_ item: ShotRecord) async -> NSImage? {
        if Library.shared.isSaving(item.id) || Library.shared.hasMemoryOnlyState(item.id) {
            guard let cg = Library.shared.image(for: item.id) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        let url = Library.shared.store.displayURL(item.id)
        if let image = await ImageLoading.load(url, maxPixel: previewMaxPixel, key: item.imageKey, cache: .previews) {
            return image
        }
        if Task.isCancelled { return nil }
        guard let cg = Library.shared.image(for: item.id) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// 直近に更新された件か（注釈の保存など、ファイルが裏でこれから書き換わるかもしれない）。
    static func isRecentlyModified(_ item: ShotRecord) -> Bool {
        Date().timeIntervalSince(item.modifiedAt) < 5
    }

    /// 少し待ってから、キャッシュを通さずに読み直して、キャッシュも置き換える。
    static func refreshedThumbnail(_ item: ShotRecord) async -> NSImage? {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if Task.isCancelled { return nil }
        // 書き込みがまだ終わっていない・書けなかった間は、ディスクの古い絵で上書きしない。
        await Library.shared.waitUntilSaved(item.id)
        if Task.isCancelled { return nil }
        if Library.shared.hasMemoryOnlyState(item.id) { return Library.shared.thumbnail(for: item.id) }
        return await ImageLoading.reload(Library.shared.store.thumbURL(item.id), maxPixel: thumbMaxPixel, key: item.imageKey, cache: .thumbnails)
    }

    static func refreshedPreview(_ item: ShotRecord) async -> NSImage? {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if Task.isCancelled { return nil }
        await Library.shared.waitUntilSaved(item.id)
        if Task.isCancelled { return nil }
        if Library.shared.hasMemoryOnlyState(item.id) {
            guard let cg = Library.shared.image(for: item.id) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return await ImageLoading.reload(Library.shared.store.displayURL(item.id), maxPixel: previewMaxPixel, key: item.imageKey, cache: .previews)
    }

    /// 検証用：描画の前に、見せる画像を同期で読み込んでおく。
    static func warm(_ item: ShotRecord, preview: Bool) {
        _ = ImageLoading.loadNow(
            Library.shared.store.thumbURL(item.id), maxPixel: thumbMaxPixel, key: item.imageKey, cache: .thumbnails)
        if preview {
            _ = ImageLoading.loadNow(
                Library.shared.store.displayURL(item.id), maxPixel: previewMaxPixel, key: item.imageKey, cache: .previews)
        }
    }
}
