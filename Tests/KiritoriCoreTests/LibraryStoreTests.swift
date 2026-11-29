import CoreGraphics
import Foundation
import Testing

@testable import KiritoriCore

/// 指定の色で塗った画像を作る。
func makeImage(width: Int, height: Int, red: CGFloat = 0.2, green: CGFloat = 0.4, blue: CGFloat = 0.8) -> CGImage {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

func makeTempRoot() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("kiritori-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct LibraryStoreTests {
    @Test func addWritesOriginalThumbAndMeta() throws {
        let store = LibraryStore(root: makeTempRoot())
        let item = try store.add(
            CaptureResult(image: makeImage(width: 1600, height: 400), scale: 2, kind: .area, appName: "Finder"))

        #expect(FileManager.default.fileExists(atPath: store.originalURL(item.id).path))
        #expect(FileManager.default.fileExists(atPath: store.metaURL(item.id).path))
        let original = try #require(ImageCodec.load(store.originalURL(item.id)))
        #expect(original.width == 1600)
        #expect(original.height == 400)
        let thumb = try #require(ImageCodec.load(store.thumbURL(item.id)))
        #expect(max(thumb.width, thumb.height) == LibraryStore.thumbnailMaxPixel)

        let loaded = store.loadAll()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == item.id)
        #expect(loaded[0].appName == "Finder")
        #expect(loaded[0].pixelWidth == 1600)
        #expect(loaded[0].scale == 2)
    }

    @Test func loadAllReturnsNewestFirst() throws {
        let store = LibraryStore(root: makeTempRoot())
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var ids: [String] = []
        for offset in [0.0, 120.0, 60.0] {
            let item = try store.add(
                CaptureResult(
                    image: makeImage(width: 10, height: 10), scale: 1, kind: .fullscreen,
                    createdAt: base.addingTimeInterval(offset)))
            ids.append(item.id)
        }
        #expect(store.loadAll().map(\.id) == [ids[1], ids[2], ids[0]])
    }

    @Test func deleteMovesToTrashAndRestoreBringsItBack() throws {
        let store = LibraryStore(root: makeTempRoot())
        let a = try store.add(CaptureResult(image: makeImage(width: 10, height: 10), scale: 1, kind: .area))
        let b = try store.add(
            CaptureResult(
                image: makeImage(width: 10, height: 10), scale: 1, kind: .area,
                createdAt: Date().addingTimeInterval(5)))

        try store.delete(a.id)
        #expect(store.loadAll().map(\.id) == [b.id])
        #expect(!FileManager.default.fileExists(atPath: store.itemDir(a.id).path))

        let restored = try store.restoreLastDeleted()
        #expect(restored?.id == a.id)
        #expect(Set(store.loadAll().map(\.id)) == [a.id, b.id])
        #expect(try store.restoreLastDeleted() == nil)
    }

    @Test func saveAnnotationsSwitchesDisplayImageAndBack() throws {
        let store = LibraryStore(root: makeTempRoot())
        let item = try store.add(CaptureResult(image: makeImage(width: 40, height: 20), scale: 2, kind: .area))
        #expect(store.displayURL(item.id) == store.originalURL(item.id))

        let rendered = makeImage(width: 30, height: 20, red: 1, green: 0, blue: 0)
        try store.saveAnnotations(id: item.id, json: Data("{}".utf8), rendered: rendered)
        #expect(store.displayURL(item.id) == store.renderedURL(item.id))
        #expect(store.item(item.id)?.hasAnnotations == true)
        // 原本は書き換わらない。
        #expect(ImageCodec.load(store.originalURL(item.id))?.width == 40)

        try store.saveAnnotations(id: item.id, json: nil, rendered: nil)
        #expect(store.displayURL(item.id) == store.originalURL(item.id))
        #expect(store.item(item.id)?.hasAnnotations == false)
    }

    @Test func purgeKeepsFavoritesAndRecentItems() throws {
        let store = LibraryStore(root: makeTempRoot())
        let old = Date().addingTimeInterval(-40 * 24 * 3600)
        let stale = try store.add(
            CaptureResult(image: makeImage(width: 10, height: 10), scale: 1, kind: .area, createdAt: old))
        var kept = try store.add(
            CaptureResult(
                image: makeImage(width: 10, height: 10), scale: 1, kind: .area,
                createdAt: old.addingTimeInterval(60)))
        kept.favorite = true
        try store.update(kept)
        let recent = try store.add(CaptureResult(image: makeImage(width: 10, height: 10), scale: 1, kind: .area))

        let removed = store.purge(olderThan: Date().addingTimeInterval(-30 * 24 * 3600))
        #expect(removed == [stale.id])
        #expect(Set(store.loadAll().map(\.id)) == [kept.id, recent.id])
    }

    @Test func idsAreUniqueWithinTheSameMillisecond() {
        let date = Date()
        let ids = Set((0..<200).map { _ in LibraryStore.makeID(date) })
        #expect(ids.count > 190)
    }
}
