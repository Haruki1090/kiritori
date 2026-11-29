import AppKit
import Combine
import KiritoriCore

/// 履歴の画面の状態と操作。見た目（`HistoryView`）と窓（`HistoryController`）の間に立つ。
@MainActor
final class HistoryModel: ObservableObject {
    // 絞り込み
    @Published var query = "" { didSet { if query != oldValue { refilter() } } }
    @Published var kindFilter: HistoryKindFilter = .all { didSet { if kindFilter != oldValue { refilter() } } }
    @Published var favoritesOnly = false { didSet { if favoritesOnly != oldValue { refilter() } } }

    // 結果
    @Published private(set) var visible: [ShotRecord] = []
    @Published private(set) var sections: [HistoryFilter.Section] = []
    @Published private(set) var totalCount = 0

    // 選択
    @Published private(set) var selection: Set<String> = []
    private var anchor: String?

    /// 名前・タグの編集（シートで出す）。
    @Published var editing: EditRequest?

    struct EditRequest: Identifiable {
        enum Field { case title, tags }
        let id = UUID()
        let itemID: String
        let field: Field
        let initial: String
    }

    private var deletedCounts: [Int] = []
    private var cancellable: AnyCancellable?
    private var allItems: [ShotRecord] = []
    private var indexTask: Task<Void, Never>?

    init(library: Library? = nil) {
        let library = library ?? Library.shared
        allItems = library.items
        totalCount = allItems.count
        refilter()
        // `$items` は値が入る前に流れてくるので、流れてきた値をそのまま使う。
        prepareSearchIndex(allItems)
        cancellable = library.$items.sink { [weak self] items in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.allItems = items
                self.totalCount = items.count
                self.refilter()
                self.prepareSearchIndex(items)
            }
        }
    }

    // MARK: 絞り込み

    /// 検索の索引を裏で作っておく（最初の 1 文字で引っかからないように）。
    private func prepareSearchIndex(_ items: [ShotRecord]) {
        indexTask?.cancel()
        indexTask = Task.detached(priority: .utility) { HistoryFilter.prepare(items: items) }
    }

    private func refilter() {
        visible = HistoryFilter.apply(
            items: allItems, query: query, kind: kindFilter.kind, favoritesOnly: favoritesOnly)
        sections = HistoryFilter.sections(of: visible)
        let ids = Set(visible.map(\.id))
        if !selection.isSubset(of: ids) {
            selection = selection.intersection(ids)
            if let a = anchor, !ids.contains(a) { anchor = selection.first }
        }
    }

    var isLibraryEmpty: Bool { totalCount == 0 }
    var hasActiveFilter: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || kindFilter != .all || favoritesOnly }

    // MARK: 選択

    var selectedItem: ShotRecord? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return visible.first { $0.id == id }
    }

    /// 見えている順に並べた選択。
    var selectedItems: [ShotRecord] { visible.filter { selection.contains($0.id) } }

    func select(_ ids: Set<String>) {
        selection = ids
        anchor = ids.first
    }

    func selectAll() {
        selection = Set(visible.map(\.id))
    }

    /// クリック。⌘ で 1 件ずつ足し引き、⇧ で最後に選んだ件からの範囲。
    func click(_ id: String, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift), let anchor, let a = visible.firstIndex(where: { $0.id == anchor }),
            let b = visible.firstIndex(where: { $0.id == id })
        {
            let range = a <= b ? a...b : b...a
            selection = Set(visible[range].map(\.id))
        } else if modifiers.contains(.command) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
    }

    /// 右クリックした件が選択に入っていればその選択全部、入っていなければその 1 件。
    func targets(for id: String? = nil) -> [ShotRecord] {
        if let id, !selection.contains(id) {
            return visible.filter { $0.id == id }
        }
        return selectedItems
    }

    // MARK: 操作

    /// 一度に開く上限（全選択して Return でエディタが何十枚も開かないように）。
    static let openLimit = 10

    func open(_ items: [ShotRecord]) {
        for item in items.prefix(Self.openLimit) { EditorController.shared.open(itemID: item.id) }
        if items.count > Self.openLimit {
            Toast.show("先頭の \(Self.openLimit) 件を開きました", symbol: "arrow.up.forward.app")
        }
    }

    func copy(_ items: [ShotRecord]) {
        guard let item = items.first else { return }
        Task {
            guard let image = await fullImage(item) else {
                Toast.show("コピーできませんでした", symbol: "exclamationmark.triangle.fill")
                return
            }
            Clipboard.copy(image: image, scale: item.scale)
            Toast.show("コピーしました", symbol: "doc.on.clipboard.fill")
        }
    }

    /// 原寸の画像。ファイルがあれば裏で読み、まだ無ければ（撮った直後）ライブラリが持つものを使う。
    private func fullImage(_ item: ShotRecord) async -> CGImage? {
        // 保存の途中（エディタの焼き込み・書き込み）なら終わるまで待つ。待たないと、モザイク前の古いファイルを読んでしまう。
        await Library.shared.waitUntilSaved(item.id)
        // ディスクに書けていない状態があるなら、ディスクではなくライブラリが持つ新しいほうを使う。
        if Library.shared.hasMemoryOnlyState(item.id) { return Library.shared.image(for: item.id) }
        if let image = await ImageLoading.loadFull(Library.shared.store.displayURL(item.id)) { return image }
        return Library.shared.image(for: item.id)
    }

    func export(_ items: [ShotRecord]) {
        guard !items.isEmpty else { return }
        Task {
            var urls: [URL] = []
            for item in items {
                if let url = await Library.shared.export(item.id) { urls.append(url) }
            }
            if urls.isEmpty {
                Toast.show("書き出せませんでした", symbol: "exclamationmark.triangle.fill")
            } else if items.count == 1, let url = urls.first {
                Toast.show("書き出しました: \(url.lastPathComponent)", symbol: "square.and.arrow.up.fill", seconds: 2.4)
            } else {
                let failed = items.count - urls.count
                let tail = failed > 0 ? "（\(failed) 件は失敗）" : ""
                Toast.show("\(urls.count) 件を書き出しました\(tail)", symbol: "square.and.arrow.up.fill", seconds: 2.4)
            }
        }
    }

    func pin(_ items: [ShotRecord]) {
        for item in items { PinController.shared.pin(itemID: item.id) }
    }

    /// 全部お気に入りなら外し、そうでなければ全部付ける。
    func toggleFavorite(_ items: [ShotRecord]) {
        guard !items.isEmpty else { return }
        let value = !items.allSatisfy(\.favorite)
        for item in items {
            guard var record = Library.shared.item(item.id) else { continue }
            record.favorite = value
            Library.shared.update(record)
        }
    }

    func requestEdit(_ field: EditRequest.Field, for item: ShotRecord) {
        let initial: String
        switch field {
        case .title: initial = item.title ?? ""
        case .tags: initial = item.tags.joined(separator: ", ")
        }
        editing = EditRequest(itemID: item.id, field: field, initial: initial)
    }

    func commit(_ request: EditRequest, text: String) {
        guard var record = Library.shared.item(request.itemID) else { return }
        switch request.field {
        case .title:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            record.title = trimmed.isEmpty ? nil : trimmed
        case .tags:
            record.tags = Self.parseTags(text)
        }
        Library.shared.update(record)
    }

    /// 「a, b，c」のようなカンマ区切り（全角も可）を、空と重複を除いて配列にする。
    static func parseTags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func reveal(_ items: [ShotRecord]) {
        guard !items.isEmpty else { return }
        Task {
            var urls: [URL] = []
            for item in items {
                await Library.shared.waitUntilSaved(item.id)
                let url = Library.shared.store.displayURL(item.id)
                if FileManager.default.fileExists(atPath: url.path) { urls.append(url) }
            }
            if urls.isEmpty {
                Toast.show("ファイルが見つかりません", symbol: "exclamationmark.triangle.fill")
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
        }
    }

    func delete(_ items: [ShotRecord]) {
        guard !items.isEmpty else { return }
        Library.shared.delete(items.map(\.id))
        deletedCounts.append(items.count)
        Toast.show("\(items.count) 件を削除しました（⌘Z で戻せます）", symbol: "trash.fill", seconds: 2.4)
    }

    /// 直前の削除を戻す。複数まとめて消していたら、消した数だけ戻す。
    func undoDelete() {
        guard let count = deletedCounts.popLast() else { return }
        var restored: [String] = []
        for _ in 0..<count {
            if let item = Library.shared.restoreLastDeleted() { restored.append(item.id) }
        }
        if !restored.isEmpty {
            select(Set(restored))
            Toast.show("\(restored.count) 件を戻しました", symbol: "arrow.uturn.backward")
        }
    }

    // MARK: キー操作

    /// 一覧にフォーカスがあるときのキー。扱ったら true。
    func handleKey(_ event: NSEvent) -> Bool {
        // 名前・タグを編集している間は、一覧の操作にしない（⌫ で選択中の件が消えないように）。
        if editing != nil { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let targets = selectedItems
        let isCommand = flags == .command
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            guard flags.isEmpty, !targets.isEmpty else { return false }
            open(targets)
            return true
        case 51, 117:  // ⌫ / 前方削除
            guard flags.isEmpty || isCommand, !targets.isEmpty else { return false }
            delete(targets)
            return true
        default:
            break
        }
        guard isCommand, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "c":
            guard !targets.isEmpty else { return false }
            copy(targets)
        case "s":
            guard !targets.isEmpty else { return false }
            export(targets)
        case "d":
            guard !targets.isEmpty else { return false }
            toggleFavorite(targets)
        case "z":
            guard !deletedCounts.isEmpty else { return false }
            undoDelete()
        case "a":
            selectAll()
        default:
            return false
        }
        return true
    }
}
