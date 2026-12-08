import Darwin
import Foundation
import KiritoriCore

/// 履歴の絞り込みと日付ごとのまとめ。画面から切り離してあり、`history-search-timing` も同じ関数を呼ぶ。
enum HistoryFilter {
    /// 種類・お気に入り・検索語で絞る（順序は保つ）。
    /// 検索はタイトル・アプリ名・ウィンドウ名・タグ・OCR の文字を、大文字小文字を区別せず部分一致で探す。
    static func apply(
        items: [ShotRecord], query: String, kind: CaptureKind?, favoritesOnly: Bool
    ) -> [ShotRecord] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty && kind == nil && !favoritesOnly { return items }
        // 種類とお気に入りで先に減らしてから、文字を探す。
        var base = items
        if kind != nil || favoritesOnly {
            base = items.filter { item in
                if let kind, item.kind != kind { return false }
                if favoritesOnly && !item.favorite { return false }
                return true
            }
        }
        return needle.isEmpty ? base : filterBySearch(base, needle)
    }

    // MARK: 検索の中身

    /// 1 件ぶんの「探される文字」を小文字にして 1 本につないだもの（区切りは 0 バイト）。
    /// 検索のたびに全件の文字を小文字にし直すと、日本語の OCR 文字で数百 ms かかるので、
    /// 元の文字が変わらない間は作り置きを使う。元の文字と `==` で比べるので、変わっていれば必ず作り直す
    /// （同じ文字列の持ち回しなら `==` は一瞬で終わる）。
    private final class IndexEntry {
        let title: String?
        let appName: String?
        let windowTitle: String?
        let tags: [String]
        let ocrText: String?
        let blob: [UInt8]

        init(_ item: ShotRecord) {
            title = item.title
            appName = item.appName
            windowTitle = item.windowTitle
            tags = item.tags
            ocrText = item.ocrText
            var out: [UInt8] = []
            out.reserveCapacity((item.ocrText?.utf8.count ?? 0) + 96)
            func add(_ s: String?) {
                guard let s, !s.isEmpty else { return }
                out.append(contentsOf: s.lowercased().utf8)
                out.append(0)
            }
            add(item.title)
            add(item.appName)
            add(item.windowTitle)
            for tag in item.tags { add(tag) }
            add(item.ocrText)
            blob = out
        }

        func isCurrent(for item: ShotRecord) -> Bool {
            title == item.title && appName == item.appName && windowTitle == item.windowTitle
                && ocrText == item.ocrText && tags == item.tags
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var index: [String: IndexEntry] = [:]

    /// 検索の索引を先に作っておく（裏のスレッドから呼んでよい）。最初の 1 文字を打つときの引っかかりを避けるため。
    static func prepare(items: [ShotRecord]) {
        lock.lock()
        defer { lock.unlock() }
        refreshIndex(items, pruneMissing: true)
    }

    /// 索引を `items` に合わせる。ロックを取った状態で呼ぶ。
    /// 消えた件を捨てるのは、全件を受け取る `prepare` だけ（絞り込んだ一部を渡す検索で捨てると、絞りを外したときに全件を作り直すことになる）。
    private static func refreshIndex(_ items: [ShotRecord], pruneMissing: Bool = false) {
        var live = 0
        for item in items {
            if let entry = index[item.id], entry.isCurrent(for: item) {
                live += 1
                continue
            }
            index[item.id] = IndexEntry(item)
            live += 1
        }
        // 消えた件の分を捨てる（件数が大きくずれたときだけ数え直す）。
        if pruneMissing && index.count > live + 64 {
            let ids = Set(items.map(\.id))
            index = index.filter { ids.contains($0.key) }
        }
    }

    private static func filterBySearch(_ items: [ShotRecord], _ raw: String) -> [ShotRecord] {
        let needle = Array(raw.lowercased().utf8)
        if needle.contains(0) { return [] }
        lock.lock()
        defer { lock.unlock() }
        refreshIndex(items, pruneMissing: false)
        return needle.withUnsafeBufferPointer { pattern in
            items.filter { item in
                guard let entry = index[item.id] else { return false }
                return entry.blob.withUnsafeBufferPointer { hay in
                    guard hay.count >= pattern.count, let h = hay.baseAddress, let p = pattern.baseAddress else { return false }
                    return memmem(h, hay.count, p, pattern.count) != nil
                }
            }
        }
    }

    // MARK: 日付ごとのまとめ

    struct Section: Identifiable {
        /// その日の 0 時。
        let day: Date
        let title: String
        let items: [ShotRecord]
        /// 並びが日付順でなくても重ならないよう、何番目のまとまりかを足してある。
        let id: String
    }

    /// 新しい順に並んだ件を、日ごとにまとめる。
    static func sections(
        of items: [ShotRecord], now: Date = Date(), calendar: Calendar = .current
    ) -> [Section] {
        var result: [Section] = []
        var current: DateInterval?
        var bucket: [ShotRecord] = []
        func flush() {
            guard let day = current?.start, !bucket.isEmpty else { return }
            result.append(
                Section(day: day, title: title(for: day, now: now, calendar: calendar), items: bucket, id: "\(result.count)-\(day.timeIntervalSince1970)"))
            bucket = []
        }
        for item in items {
            // 同じ日の間は日付の計算をしない（5000 件で数十 ms かかるため）。
            if let interval = current, item.createdAt >= interval.start, item.createdAt < interval.end {
                bucket.append(item)
                continue
            }
            flush()
            current = calendar.dateInterval(of: .day, for: item.createdAt)
            bucket.append(item)
        }
        flush()
        return result
    }

    /// 今日／昨日／それ以前は「11月27日（金）」。今年でなければ年を足す。
    static func title(for day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "今日" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "昨日"
        }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        return formatter(sameYear: sameYear, calendar: calendar).string(from: day)
    }

    // DateFormatter は作るのが重い（見出しのたびに作ると数 ms かかる）ので、使い回す。
    nonisolated(unsafe) private static var formatters: [Bool: (calendar: Calendar, formatter: DateFormatter)] = [:]
    private static let formatterLock = NSLock()

    private static func formatter(sameYear: Bool, calendar: Calendar) -> DateFormatter {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let cached = formatters[sameYear], cached.calendar == calendar { return cached.formatter }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.calendar = calendar
        f.dateFormat = sameYear ? "M月d日（E）" : "yyyy年M月d日（E）"
        formatters[sameYear] = (calendar, f)
        return f
    }
}

/// 種類の絞り込みの選択肢。
enum HistoryKindFilter: String, CaseIterable, Identifiable {
    case all, area, window, fullscreen, scrolling, imported

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "すべて"
        case .area: return "範囲"
        case .window: return "ウィンドウ"
        case .fullscreen: return "全画面"
        case .scrolling: return "スクロール"
        case .imported: return "取り込み"
        }
    }

    var kind: CaptureKind? {
        switch self {
        case .all: return nil
        case .area: return .area
        case .window: return .window
        case .fullscreen: return .fullscreen
        case .scrolling: return .scrolling
        case .imported: return .imported
        }
    }
}

extension CaptureKind {
    var displayName: String {
        switch self {
        case .area: return "範囲"
        case .window: return "ウィンドウ"
        case .fullscreen: return "全画面"
        case .scrolling: return "スクロール"
        case .imported: return "取り込み"
        }
    }
}
