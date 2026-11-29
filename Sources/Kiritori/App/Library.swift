import AppKit
import KiritoriCore

/// アプリから見たライブラリの窓口。一覧を持ち、ディスクへの書き込みは裏のキューで行う。
///
/// 撮った直後は画像がまだディスクに無いことがある。画像は必ず `image(for:)` で取り、
/// ファイルそのものが要るとき（書き出し・ドラッグ）は先に `waitUntilSaved` を待つ。
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    let store: LibraryStore
    /// 新しい順。
    @Published private(set) var items: [ShotRecord] = []

    private let io = DispatchQueue(label: "kiritori.library.io", qos: .userInitiated)
    /// 見せる画像が替わったとき（注釈を保存した・外した）。userInfo の "id" がその件。
    static let imageDidChange = Notification.Name("KiritoriLibraryImageDidChange")

    /// 原本をまだ書き終えていない件。
    private var pending: [String: CGImage] = [:]
    /// 原本の書き込みに失敗した件。このアプリが動いている間は、メモリの画像でコピーや書き出しができるように持っておく。
    private var unsaved: [String: CGImage] = [:]
    /// 注釈（JSON と焼き込んだ画像）の、ディスクより新しい状態。
    private struct AnnotationState {
        var generation: Int
        var json: Data?
        var rendered: CGImage?
    }
    /// 書いている最中のもの。書き終わるまでは、ここにあるものが正。
    private var pendingAnnotations: [String: AnnotationState] = [:]
    /// 書けなかったもの。ディスクは前のままなので、動いている間はここにあるものを正として使い続ける
    /// （モザイクを足したのに、保存の失敗でモザイク前の画像が外へ出ることを防ぐ）。
    private var failedAnnotations: [String: AnnotationState] = [:]
    private var annotationGeneration = 0
    /// エディタが進めている保存（焼き込み〜書き込み）。まだ `saveAnnotations` に届いていない分も待てるようにする。
    private var externalSaves: [String: [UUID: Task<Void, Never>]] = [:]
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private let cache = NSCache<NSString, CGImage>()

    private init() {
        store = LibraryStore(root: LibraryStore.defaultRoot())
        cache.countLimit = 12
        items = store.loadAll()
        store.emptyTrash(olderThan: Date().addingTimeInterval(-7 * 24 * 3600))
        applyRetention()
    }

    func item(_ id: String) -> ShotRecord? {
        items.first { $0.id == id }
    }

    // MARK: 追加

    /// 撮影結果を 1 件として加える。すぐ返り、書き出しは裏で進む。
    @discardableResult
    func add(_ capture: CaptureResult) -> ShotRecord {
        let item = store.makeItem(for: capture)
        pending[item.id] = capture.image
        items.insert(item, at: 0)
        let image = capture.image
        io.async { [store] in
            var ok = true
            do {
                try store.write(item, image: image)
            } catch {
                ok = false
                NSLog("Kiritori: ライブラリへの保存に失敗: \(error)")
            }
            DispatchQueue.main.async { self.finishPending(item.id, saved: ok) }
        }
        return item
    }

    private func finishPending(_ id: String, saved: Bool) {
        if let image = pending.removeValue(forKey: id) {
            if saved {
                // 注釈を保存済み（書き込み待ち）なら、キャッシュには焼き込んだ画像が入っているので上書きしない。
                if pendingAnnotations[id] == nil { cache.setObject(image, forKey: id as NSString) }
            } else {
                unsaved[id] = image
                Toast.show("ライブラリに保存できませんでした（空き容量を確認してください）", symbol: "exclamationmark.triangle.fill", seconds: 4)
            }
        }
        resumeWaitersIfSettled(id)
    }

    private func resumeWaitersIfSettled(_ id: String) {
        guard pending[id] == nil, pendingAnnotations[id] == nil else { return }
        for waiter in waiters.removeValue(forKey: id) ?? [] { waiter.resume() }
    }

    /// その件の保存（原本の書き込み・エディタの焼き込み・注釈の書き込み）が全部終わるまで待つ。
    /// 画像やファイルをアプリの外へ渡す前に必ず待つ。
    func waitUntilSaved(_ id: String) async {
        while true {
            if let (key, task) = externalSaves[id]?.first {
                await task.value
                externalSaves[id]?[key] = nil
                if externalSaves[id]?.isEmpty == true { externalSaves[id] = nil }
                continue
            }
            if pending[id] != nil || pendingAnnotations[id] != nil {
                await withCheckedContinuation { continuation in
                    waiters[id, default: []].append(continuation)
                }
                continue
            }
            return
        }
    }

    /// エディタが保存を始めたら知らせる。`waitUntilSaved` がこの保存の終わりまで待つようになる。
    func noteSaving(_ id: String, _ task: Task<Void, Never>) {
        let key = UUID()
        externalSaves[id, default: [:]][key] = task
        Task { @MainActor in
            await task.value
            self.externalSaves[id]?[key] = nil
            if self.externalSaves[id]?.isEmpty == true { self.externalSaves[id] = nil }
        }
    }

    /// 保存が進んでいる最中か（ディスクのファイルがまだ古いかもしれない）。
    func isSaving(_ id: String) -> Bool {
        pending[id] != nil || pendingAnnotations[id] != nil || externalSaves[id]?.isEmpty == false
    }

    /// ディスクに書けておらず、メモリにしか無い状態を持っているか。
    func hasMemoryOnlyState(_ id: String) -> Bool {
        unsaved[id] != nil || failedAnnotations[id] != nil
    }

    /// ディスクに書けていないものが 1 つでもあるか（終了の前に確かめる）。
    var hasUnsavedData: Bool { !unsaved.isEmpty || !failedAnnotations.isEmpty }

    /// 保存が終わるのを待ってから、見せるための画像を返す。アプリの外へ渡すときはこちらを使う。
    func settledImage(for id: String) async -> CGImage? {
        await waitUntilSaved(id)
        return image(for: id)
    }

    /// 頼んである書き込みが全部終わるまで待つ（終了の前に呼ぶ）。
    func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            io.async { continuation.resume() }
        }
    }

    // MARK: 画像

    /// 見せるための画像（注釈を焼き込んだものがあればそちら）。
    func image(for id: String) -> CGImage? {
        // 注釈を保存した直後は、ディスクがまだ古い。モザイク前の画像を渡さないよう、保存待ちのものを先に見る。
        if let newer = pendingAnnotations[id] ?? failedAnnotations[id] {
            return newer.rendered ?? originalImage(for: id)
        }
        if let image = pending[id] ?? unsaved[id] { return image }
        if let image = cache.object(forKey: id as NSString) { return image }
        guard let image = ImageCodec.load(store.displayURL(id)) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }

    /// 撮ったままの原本。
    func originalImage(for id: String) -> CGImage? {
        if let image = pending[id] ?? unsaved[id] { return image }
        return ImageCodec.load(store.originalURL(id))
    }

    func thumbnail(for id: String) -> NSImage? {
        // ディスクより新しい状態があるならそちらから作る（注釈を外した状態なら原本）。ディスクの縮小画像は古いかもしれない。
        let newer: CGImage?
        if let state = pendingAnnotations[id] ?? failedAnnotations[id] {
            newer = state.rendered ?? originalImage(for: id)
        } else {
            newer = pending[id] ?? unsaved[id]
        }
        if let image = newer, let item = item(id) {
            let scale = max(item.scale, 1)
            return NSImage(cgImage: image, size: CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale))
        }
        return NSImage(contentsOf: store.thumbURL(id))
    }

    // MARK: 更新

    func update(_ item: ShotRecord) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        io.async { [store] in try? store.update(item) }
    }

    /// 注釈を保存する。`rendered` は焼き込み済みの画像。両方 nil なら注釈を外す。
    /// `completion` は、ディスクへ書き終わったとき（失敗したときは false）にメインで 1 回だけ呼ばれる。
    func saveAnnotations(id: String, json: Data?, rendered: CGImage?, completion: ((Bool) -> Void)? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            completion?(false)
            return
        }
        let previous = items[index]
        let keep = json != nil && rendered != nil
        items[index].hasAnnotations = keep
        items[index].modifiedAt = Date()
        if let rendered, keep {
            cache.setObject(rendered, forKey: id as NSString)
        } else {
            cache.removeObject(forKey: id as NSString)
        }
        annotationGeneration += 1
        let state = AnnotationState(generation: annotationGeneration, json: keep ? json : nil, rendered: keep ? rendered : nil)
        pendingAnnotations[id] = state
        // 原本を書けていない件なら、先に原本から書き直す。
        let retryOriginal = unsaved[id]
        NotificationCenter.default.post(name: Self.imageDidChange, object: nil, userInfo: ["id": id])
        io.async { [store] in
            var ok = true
            var originalWritten = false
            do {
                if let retryOriginal {
                    try store.write(previous, image: retryOriginal)
                    originalWritten = true
                }
                try store.saveAnnotations(id: id, json: state.json, rendered: state.rendered)
            } catch {
                ok = false
                NSLog("Kiritori: 注釈の保存に失敗: \(error)")
            }
            DispatchQueue.main.async {
                if originalWritten { self.unsaved[id] = nil }
                // もっと新しい保存が後ろに並んでいるなら、そちらの結果に任せる。
                if self.pendingAnnotations[id]?.generation == state.generation {
                    self.pendingAnnotations[id] = nil
                    // 書けなかったら、ディスクより新しいこの状態をメモリに持ち続ける。
                    self.failedAnnotations[id] = ok ? nil : state
                }
                if !ok {
                    Toast.show("注釈を保存できませんでした（空き容量を確認してください）", symbol: "exclamationmark.triangle.fill", seconds: 4)
                }
                completion?(ok)
                self.resumeWaitersIfSettled(id)
            }
        }
    }

    func annotationsData(for id: String) -> Data? {
        if let newer = pendingAnnotations[id] ?? failedAnnotations[id] { return newer.json }
        return try? Data(contentsOf: store.annotationsURL(id))
    }

    // MARK: 削除

    func delete(_ ids: [String]) {
        let set = Set(ids)
        items.removeAll { set.contains($0.id) }
        io.async { [store] in
            for id in ids { try? store.delete(id) }
        }
    }

    /// 直前に消した 1 件を戻す。
    @discardableResult
    func restoreLastDeleted() -> ShotRecord? {
        // 削除は裏のキューで進むので、同じキューで順番を守ってから戻す。
        let restored = io.sync { try? store.restoreLastDeleted() }
        guard let restored else { return nil }
        items.append(restored)
        items.sort { $0.id > $1.id }
        return restored
    }

    /// 設定の保存期間より古いものを片づける（お気に入りは残す）。
    func applyRetention() {
        let days = Preferences.retentionDays
        guard days > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        let removed = Set(store.purge(olderThan: limit))
        if !removed.isEmpty { items.removeAll { removed.contains($0.id) } }
    }

    // MARK: ファイルとして渡す

    /// 書き出すときのファイル名（拡張子なし）。例: `Kiritori 2026-11-29 18.48.00`
    func exportBaseName(for item: ShotRecord) -> String {
        if let title = item.title, !title.isEmpty { return title }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Kiritori \(f.string(from: item.createdAt))"
    }

    /// 設定のフォルダへ書き出す。同じ名前があれば番号を付ける。書いた場所を返す。
    func export(_ id: String, to folder: URL? = nil, format: ImageFormat? = nil) async -> URL? {
        await waitUntilSaved(id)
        guard let item = item(id), let image = image(for: id) else { return nil }
        let folder = folder ?? Preferences.exportFolder
        let format = format ?? Preferences.exportFormat
        let base = exportBaseName(for: item)
        return await withCheckedContinuation { continuation in
            io.async {
                let fm = FileManager.default
                try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                var url = folder.appendingPathComponent("\(base).\(format.fileExtension)")
                var n = 2
                while fm.fileExists(atPath: url.path) {
                    url = folder.appendingPathComponent("\(base) \(n).\(format.fileExtension)")
                    n += 1
                }
                do {
                    try ImageCodec.write(image, to: url, format: format, scale: item.scale)
                    continuation.resume(returning: url)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// ほかのアプリへドラッグで渡すための、名前の付いた一時ファイル。
    /// 呼ぶ前に `waitUntilSaved` を待つこと（待たないと、保存の途中の古いファイルを渡してしまう）。
    func draggableFileURL(for id: String) -> URL? {
        guard let item = item(id) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Kiritori-drag/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(exportBaseName(for: item)).png")
        try? FileManager.default.removeItem(at: url)
        // ディスクに書けていない状態（保存に失敗した注釈・原本）があるなら、ディスクの古いファイルではなくメモリの画像を書いて渡す。
        if hasMemoryOnlyState(id) {
            guard let image = image(for: id), (try? ImageCodec.write(image, to: url, format: .png, scale: item.scale)) != nil
            else { return nil }
            return url
        }
        let source = store.displayURL(id)
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        do {
            try FileManager.default.copyItem(at: source, to: url)
            return url
        } catch {
            return source
        }
    }
}

extension ShotRecord {
    /// 画面上の大きさ（pt）。
    var pointSize: CGSize {
        CGSize(width: Double(pixelWidth) / scale, height: Double(pixelHeight) / scale)
    }
}
