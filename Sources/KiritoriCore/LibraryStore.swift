import CoreGraphics
import Foundation

/// 撮ったものを置く場所。ディスク上の形は次のとおり（これが契約）。
///
///     <root>/items/<id>/original.png      撮ったままの原本。書き換えない
///     <root>/items/<id>/meta.json         ShotRecord
///     <root>/items/<id>/thumb.jpg         長辺 640px までの縮小画像
///     <root>/items/<id>/annotations.json  注釈（あれば。編集し直せる形）
///     <root>/items/<id>/rendered.png      注釈を焼き込んだ画像（あれば）
///     <root>/trash/<id>/…                 削除したもの（戻せる）
///
/// id は作成時刻から作り、文字列の降順が新しい順になる。
/// メソッドはどのスレッドから呼んでもよい（内部でロックする）。
public final class LibraryStore: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    private let fm = FileManager.default

    public static let thumbnailMaxPixel = 640

    public init(root: URL) {
        self.root = root
        try? fm.createDirectory(at: itemsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    /// 既定の保存先。`KIRITORI_DATA_ROOT` があればそれを使う（検証用）。
    public static func defaultRoot() -> URL {
        if let override = ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Kiritori", isDirectory: true)
    }

    // MARK: 場所

    public var itemsDir: URL { root.appendingPathComponent("items", isDirectory: true) }
    public var trashDir: URL { root.appendingPathComponent("trash", isDirectory: true) }
    public func itemDir(_ id: String) -> URL { itemsDir.appendingPathComponent(id, isDirectory: true) }
    public func originalURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("original.png") }
    public func metaURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("meta.json") }
    public func thumbURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("thumb.jpg") }
    public func annotationsURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("annotations.json") }
    public func renderedURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("rendered.png") }

    /// 人に見せる画像。注釈を焼き込んだものがあればそちら。
    public func displayURL(_ id: String) -> URL {
        let rendered = renderedURL(id)
        return fm.fileExists(atPath: rendered.path) ? rendered : originalURL(id)
    }

    // MARK: 読む

    /// 全件を新しい順で返す。meta.json が読めないフォルダは飛ばす。
    public func loadAll() -> [ShotRecord] {
        lock.lock()
        defer { lock.unlock() }
        let dirs = (try? fm.contentsOfDirectory(at: itemsDir, includingPropertiesForKeys: nil)) ?? []
        var items: [ShotRecord] = []
        items.reserveCapacity(dirs.count)
        for dir in dirs {
            recoverAnnotations(dir.lastPathComponent)
            if let item = readMeta(dir.appendingPathComponent("meta.json")) {
                items.append(item)
            }
        }
        return items.sorted { $0.id > $1.id }
    }

    public func item(_ id: String) -> ShotRecord? {
        lock.lock()
        defer { lock.unlock() }
        return readMeta(metaURL(id))
    }

    // MARK: 書く

    /// 撮影結果を 1 件として保存する。PNG の書き出しを含むので、メインスレッド以外から呼ぶ。
    @discardableResult
    public func add(_ capture: CaptureResult) throws -> ShotRecord {
        let item = makeItem(for: capture)
        try write(item, image: capture.image)
        return item
    }

    /// 保存する前に、件の情報（id を含む）だけを作る。ディスクには触らない。
    /// 撮った直後に画面へ出し、書き出しは裏で `write` に任せるために分けてある。
    public func makeItem(for capture: CaptureResult) -> ShotRecord {
        ShotRecord(
            id: Self.makeID(capture.createdAt), createdAt: capture.createdAt, kind: capture.kind,
            pixelWidth: capture.image.width, pixelHeight: capture.image.height, scale: capture.scale,
            appName: capture.appName, windowTitle: capture.windowTitle)
    }

    /// `makeItem` で作った件を、原本・縮小画像・meta.json として書き出す。
    public func write(_ item: ShotRecord, image: CGImage) throws {
        lock.lock()
        defer { lock.unlock() }
        let id = item.id
        try fm.createDirectory(at: itemDir(id), withIntermediateDirectories: true)
        try ImageCodec.write(image, to: originalURL(id), format: .png, scale: item.scale)
        let thumb = ImageCodec.scaled(image, maxPixel: Self.thumbnailMaxPixel)
        try ImageCodec.write(thumb, to: thumbURL(id), format: .jpeg, quality: 0.8)
        try writeMeta(item)
    }

    /// meta.json を書き換える。`modifiedAt` は今の時刻にする。
    public func update(_ item: ShotRecord) throws {
        var copy = item
        copy.modifiedAt = Date()
        lock.lock()
        defer { lock.unlock() }
        guard fm.fileExists(atPath: itemDir(item.id).path) else { return }
        try writeMeta(copy)
    }

    /// 注釈と、焼き込んだ画像を保存する。`rendered` が nil なら注釈を外した扱いにして両方消す。
    public func saveAnnotations(id: String, json: Data?, rendered: CGImage?) throws {
        lock.lock()
        defer { lock.unlock() }
        // 件そのものがディスクに無い（原本を書けなかった、など）なら、書けたことにしない。
        guard var item = readMeta(metaURL(id)) else { throw CocoaError(.fileNoSuchFile) }
        if let json, let rendered {
            // 3 つのファイル（焼き込んだ画像・JSON・縮小画像）を、まず全部別名で書き終える。
            // 容量不足などの失敗はここで起きるので、そのときは別名を消すだけで、前の組がそのまま残る。
            // 全部書けたら「確定の印」を置き、名前の付け替えで差し替えて、最後に印を消す。
            // 付け替えの途中で止まっても（失敗・強制終了）、印が残っているので、次に読むときに残りの付け替えを済ませる。
            let staged = stagedFiles(id)
            // 前回の付け替えが途中で止まっている（印が残っている）なら、先にその残りを済ませる。
            // ここで捨てると「画像は新しく JSON は古い」組が、直せないまま残ってしまう。済ませられなければ失敗として返す。
            try settleInterrupted(id)
            do {
                try ImageCodec.write(rendered, to: staged[0].temporary, format: .png, scale: item.scale)
                try json.write(to: staged[1].temporary)
                let thumb = ImageCodec.scaled(rendered, maxPixel: Self.thumbnailMaxPixel)
                try ImageCodec.write(thumb, to: staged[2].temporary, format: .jpeg, quality: 0.8)
                try Data().write(to: commitMarkerURL(id))
            } catch {
                for entry in staged { try? fm.removeItem(at: entry.temporary) }
                try? fm.removeItem(at: commitMarkerURL(id))
                throw error
            }
            try finishStagedAnnotations(id)
            item.hasAnnotations = true
        } else {
            // 注釈を外す。消せなかったら（残った rendered.png がまた表示されてしまうので）失敗として返す。
            // 先に「外す印」を置く。途中で止まっても（失敗・強制終了）、次に読むときに残りを消して、外した状態にそろえる。
            try settleInterrupted(id)
            try Data().write(to: removeMarkerURL(id))
            try finishRemovingAnnotations(id)
            item.hasAnnotations = false
        }
        item.modifiedAt = Date()
        try writeMeta(item)
        if fm.fileExists(atPath: removeMarkerURL(id).path) { try fm.removeItem(at: removeMarkerURL(id)) }
    }

    private func stagedFiles(_ id: String) -> [(temporary: URL, final: URL)] {
        let dir = itemDir(id)
        return [
            (dir.appendingPathComponent("rendered.tmp.png"), renderedURL(id)),
            (dir.appendingPathComponent("annotations.tmp.json"), annotationsURL(id)),
            (dir.appendingPathComponent("thumb.tmp.jpg"), thumbURL(id)),
        ]
    }

    private func commitMarkerURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("annotations.commit") }

    /// 別名で書き終えたファイルを本来の名前へ付け替える。全部済んだら印を消す。
    private func finishStagedAnnotations(_ id: String) throws {
        for entry in stagedFiles(id) where fm.fileExists(atPath: entry.temporary.path) {
            if fm.fileExists(atPath: entry.final.path) {
                _ = try fm.replaceItemAt(entry.final, withItemAt: entry.temporary)
            } else {
                try fm.moveItem(at: entry.temporary, to: entry.final)
            }
        }
        try fm.removeItem(at: commitMarkerURL(id))
    }

    private func removeMarkerURL(_ id: String) -> URL { itemDir(id).appendingPathComponent("annotations.remove") }

    /// 注釈のファイルを消し、縮小画像を原本から作り直す。
    private func finishRemovingAnnotations(_ id: String) throws {
        for url in [renderedURL(id), annotationsURL(id)] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        if let original = ImageCodec.load(originalURL(id)) {
            let thumb = ImageCodec.scaled(original, maxPixel: Self.thumbnailMaxPixel)
            try ImageCodec.write(thumb, to: thumbURL(id), format: .jpeg, quality: 0.8)
        }
    }

    /// 新しく書く前に、前回の途中で止まった操作を済ませる。済ませられなければ throw（上に重ねて書かない）。
    /// ここで捨てると「画像は新しく JSON は古い」組が、直せないまま残ってしまう。
    private func settleInterrupted(_ id: String) throws {
        if fm.fileExists(atPath: removeMarkerURL(id).path) {
            try finishRemovingAnnotations(id)
            try fm.removeItem(at: removeMarkerURL(id))
        }
        if fm.fileExists(atPath: commitMarkerURL(id).path) {
            try finishStagedAnnotations(id)
        } else {
            for entry in stagedFiles(id) { try? fm.removeItem(at: entry.temporary) }
        }
    }

    /// 前回の保存が途中で止まっていたら片づける。印があれば残りの付け替えを済ませ、無ければ書きかけを捨てる。
    /// 片づけたあとの注釈の有無を、メタにも合わせる。
    private func recoverAnnotations(_ id: String) {
        let staged = stagedFiles(id)
        let hasMarker = fm.fileExists(atPath: commitMarkerURL(id).path)
        let hasRemoveMarker = fm.fileExists(atPath: removeMarkerURL(id).path)
        guard hasMarker || hasRemoveMarker || staged.contains(where: { fm.fileExists(atPath: $0.temporary.path) }) else { return }
        if hasRemoveMarker {
            // 注釈を外している途中で止まった。残りを消して、外した状態にそろえる（別名の書きかけも要らない）。
            for entry in staged { try? fm.removeItem(at: entry.temporary) }
            try? fm.removeItem(at: commitMarkerURL(id))
            guard (try? finishRemovingAnnotations(id)) != nil else { return }
            try? fm.removeItem(at: removeMarkerURL(id))
        } else if hasMarker {
            try? finishStagedAnnotations(id)
        } else {
            for entry in staged { try? fm.removeItem(at: entry.temporary) }
        }
        guard var item = readMeta(metaURL(id)) else { return }
        let annotated = fm.fileExists(atPath: renderedURL(id).path) && fm.fileExists(atPath: annotationsURL(id).path)
        if item.hasAnnotations != annotated {
            item.hasAnnotations = annotated
            try? writeMeta(item)
        }
    }

    // MARK: 消す・戻す

    /// ゴミ箱（trash/）へ移す。`restore` で戻せる。
    public func delete(_ id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let src = itemDir(id)
        guard fm.fileExists(atPath: src.path) else { return }
        let dst = trashDir.appendingPathComponent(id, isDirectory: true)
        try? fm.removeItem(at: dst)
        try fm.moveItem(at: src, to: dst)
        // 「直前に消したもの」を更新日時で引けるようにする。
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dst.path)
    }

    @discardableResult
    public func restore(_ id: String) throws -> ShotRecord? {
        lock.lock()
        defer { lock.unlock() }
        let src = trashDir.appendingPathComponent(id, isDirectory: true)
        guard fm.fileExists(atPath: src.path) else { return nil }
        try fm.moveItem(at: src, to: itemDir(id))
        return readMeta(metaURL(id))
    }

    /// いちばん最後に消した 1 件を戻す。無ければ nil。
    @discardableResult
    public func restoreLastDeleted() throws -> ShotRecord? {
        let dirs =
            (try? fm.contentsOfDirectory(
                at: trashDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let latest = dirs.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        guard let latest else { return nil }
        return try restore(latest.lastPathComponent)
    }

    /// `date` より前にゴミ箱へ入ったものを完全に消す。
    public func emptyTrash(olderThan date: Date) {
        lock.lock()
        defer { lock.unlock() }
        let dirs =
            (try? fm.contentsOfDirectory(
                at: trashDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for dir in dirs {
            let modified = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < date { try? fm.removeItem(at: dir) }
        }
    }

    /// `date` より前に撮ったものをゴミ箱へ移す。お気に入りは残す。移した id を返す。
    @discardableResult
    public func purge(olderThan date: Date) -> [String] {
        let targets = loadAll().filter { $0.createdAt < date && !$0.favorite }
        for item in targets { try? delete(item.id) }
        return targets.map(\.id)
    }

    // MARK: 内部

    private func readMeta(_ url: URL) -> ShotRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(ShotRecord.self, from: data)
    }

    private func writeMeta(_ item: ShotRecord) throws {
        let data = try Self.encoder.encode(item)
        try data.write(to: metaURL(item.id), options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// `20261129-184800-123-ab12` の形。時刻順に並び、同じミリ秒でもぶつからない。
    static func makeID(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let suffix = String(UInt16.random(in: 0...UInt16.max), radix: 16)
        return "\(f.string(from: date))-\(String(repeating: "0", count: 4 - suffix.count))\(suffix)"
    }
}
