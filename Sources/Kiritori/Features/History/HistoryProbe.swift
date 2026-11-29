import AppKit
import KiritoriCore

/// 履歴と設定の検証用の命令（画面には何も出さない）。
///
///     Kiritori --probe seed-library <件数>                      合成画像を KIRITORI_DATA_ROOT のライブラリへ入れる
///     Kiritori --probe history-snapshot <出力.png> [--search 語] [--edit title|tags]  履歴の画面を PNG に書く（ダークは <出力>-dark.png）
///     Kiritori --probe settings-snapshot <出力の接頭辞>           設定の各タブを <接頭辞>-general.png などに書く
///     Kiritori --probe history-search-timing <件数>              検索の絞り込み 1 回の時間（ms）
///     Kiritori --probe index-ocr [秒]                            裏の索引づけを走らせ、OCR の文字が書き戻されるか確かめる
enum HistoryProbe {
    struct ProbeError: Error, CustomStringConvertible {
        let description: String
    }

    /// `--probe <名前> …` のうち、この機能の検証用の命令を処理する。扱ったら true。
    @MainActor
    static func run(_ args: [String]) async throws -> Bool {
        switch args.first {
        case "seed-library":
            try requireDataRoot()
            let count = args.count > 1 ? Int(args[1]) ?? 60 : 60
            try Seeder.seed(count: count)
        case "history-eventsim":
            try requireDataRoot()
            try await HistoryEventSim.run()
        case "history-snapshot":
            try requireDataRoot()
            guard args.count > 1 else { throw ProbeError(description: "usage: history-snapshot <出力.png> [--search <語>]") }
            var search = ""
            if let i = args.firstIndex(of: "--search"), i + 1 < args.count { search = args[i + 1] }
            var edit: HistoryModel.EditRequest.Field?
            if let i = args.firstIndex(of: "--edit"), i + 1 < args.count { edit = args[i + 1] == "tags" ? .tags : .title }
            try await HistorySnapshots.write(to: URL(fileURLWithPath: args[1]), search: search, edit: edit)
        case "settings-snapshot":
            guard args.count > 1 else { throw ProbeError(description: "usage: settings-snapshot <出力の接頭辞>") }
            try await SettingsSnapshots.write(prefix: args[1])
        case "index-ocr":
            try requireDataRoot()
            let seconds = args.count > 1 ? Double(args[1]) ?? 30 : 30
            try await IndexCheck.run(seconds: seconds)
        case "history-search-timing":
            let count = args.count > 1 ? Int(args[1]) ?? 5000 : 5000
            SearchTiming.run(count: count)
        default:
            return false
        }
        return true
    }

    /// 本物のライブラリ（~/Library/Application Support/Kiritori）に触らないための関門。
    /// `Library.shared` を作ると、ゴミ箱の掃除や保存期間による削除まで走る。
    @MainActor
    static func requireDataRoot() throws {
        let root = ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"] ?? ""
        guard !root.isEmpty else {
            throw ProbeError(description: "KIRITORI_DATA_ROOT が未設定です。本物のライブラリに触らないよう中止します（例: KIRITORI_DATA_ROOT=build/verify/data）")
        }
    }

    /// 窓を画面に出さずに作る前の、共通の外観切り替え。
    @MainActor
    static func setAppearance(dark: Bool) {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    static func darkURL(_ url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("dark.png").deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-dark.png")
    }
}

// MARK: 履歴の画面を画像にする

@MainActor
enum HistorySnapshots {
    static func write(to url: URL, search: String, edit: HistoryModel.EditRequest.Field? = nil) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        for dark in [false, true] {
            HistoryProbe.setAppearance(dark: dark)
            let model = HistoryModel()
            model.query = search
            // 一覧と、1 件を選んだ詳細が見える状態にする（見えている先頭の件）。
            // OCR の文字がある件を優先する（詳細の「画像内の文字」まで見えるように）。
            if let pick = model.visible.first(where: { !($0.ocrText ?? "").isEmpty }) ?? model.visible.first { model.select([pick.id]) }
            if let edit, let item = model.selectedItem { model.requestEdit(edit, for: item) }
            // 描画の前に、見せる画像を同期で読み込んでおく。
            for item in model.visible.prefix(80) { HistoryImages.warm(item, preview: item.id == model.selectedItem?.id) }

            let window = HistoryController.makeWindow(model: model)
            window.appearance = NSApp.appearance
            let size = NSSize(width: 980, height: 640)
            window.setContentSize(size)
            window.contentViewController?.view.frame = NSRect(origin: .zero, size: size)
            // 画面には出さない。レイアウトを済ませてから、少し待って書く。
            try await Task.sleep(nanoseconds: 700_000_000)
            let out = dark ? HistoryProbe.darkURL(url) : url
            guard let view = window.contentView, Snapshot.write(view, to: out) else {
                throw HistoryProbe.ProbeError(description: "snapshot failed: \(out.path)")
            }
            print("wrote \(out.path)  items=\(model.visible.count)/\(model.totalCount) sections=\(model.sections.map { "\($0.title):\($0.items.count)" }.joined(separator: ","))  query='\(search)'  dark=\(dark)")
        }
        HistoryProbe.setAppearance(dark: false)
    }
}

// MARK: 検索の時間

enum SearchTiming {
    static func run(count: Int) {
        var rng = SplitMix64(seed: 20_261_129)
        let items = Seeder.syntheticRecords(count: count, rng: &rng)
        let withOCR = items.filter { ($0.ocrText ?? "").isEmpty == false }.count
        let ocrChars = items.reduce(0) { $0 + ($1.ocrText?.count ?? 0) }
        print("records=\(count) withOCR=\(withOCR) avgOCRChars=\(ocrChars / max(1, withOCR)) build=\(buildKind)")

        func time(_ label: String, query: String, kind: CaptureKind? = nil, fav: Bool = false) {
            var samples: [Double] = []
            var hits = 0
            // 1 回目（冷えた状態）と、その後 20 回。
            for _ in 0..<21 {
                let t = Perf.now()
                let result = HistoryFilter.apply(items: items, query: query, kind: kind, favoritesOnly: fav)
                let sections = HistoryFilter.sections(of: result)
                samples.append((Perf.now() - t) * 1000)
                hits = result.count
                _ = sections.count
            }
            let first = samples[0]
            let rest = samples.dropFirst().sorted()
            print(String(
                format: "%@ query='%@' hits=%d  first=%.2f ms  median=%.2f ms  max=%.2f ms  (絞り込み＋日付まとめ)",
                label, query, hits, first, rest[rest.count / 2], rest.last ?? 0))
            // 絞り込みだけ。
            var only: [Double] = []
            for _ in 0..<21 {
                let t = Perf.now()
                _ = HistoryFilter.apply(items: items, query: query, kind: kind, favoritesOnly: fav)
                only.append((Perf.now() - t) * 1000)
            }
            let s = only.dropFirst().sorted()
            print(String(format: "   絞り込みだけ: median=%.2f ms  max=%.2f ms", s[s.count / 2], s.last ?? 0))
        }

        time("当たらない語(ASCII・最悪)", query: "zzqxj")
        time("当たる語(ASCII)", query: "invoice")
        time("当たらない語(日本語)", query: "存在しない語")
        time("当たる語(日本語)", query: "請求書")
        time("1 文字(ASCII)", query: "e")
        time("種類+お気に入りだけ", query: "", kind: .window, fav: true)
        // 絞った状態で検索したあと、絞りを外して同じ検索をしても索引を作り直さないこと（first を見る）。
        time("種類(ウィンドウ)+語", query: "invoice", kind: .window)
        time("語だけ(直前の次)", query: "invoice")
        time("検索語なし・絞りなし", query: "")
    }

    private static var buildKind: String {
        #if DEBUG
            return "debug"
        #else
            return "release"
        #endif
    }
}

// MARK: 合成データ

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Seeder {
    static let apps = ["Safari", "Xcode", "Slack", "ターミナル", "Figma", "Notion", "Google Chrome", "Finder", "Mail", "Numbers"]
    static let windowTitles = [
        "請求書 2026年11月", "Pull Request #482", "週次レポート", "エラーログ", "デザインレビュー", "Inbox", "売上集計",
        "Kiritori 設計メモ", "invoice-1042.pdf", "Meeting notes",
    ]
    static let tagPool = ["仕事", "請求書", "バグ", "デザイン", "メモ", "経理", "invoice", "review", "todo"]
    static let phrases = [
        "請求書 ご請求金額 ¥128,000 お支払い期限 2026年12月15日",
        "invoice total 4,820.00 USD due on receipt thank you for your business",
        "エラー: サーバーに接続できません。しばらくしてからもう一度お試しください。",
        "Meeting notes: roadmap review, owner assignment, next steps and deadlines",
        "売上集計 11月 前年比 +12.4% 新規契約 38件 解約 4件",
        "Pull request merged: fix crash when opening history window on launch",
        "週次レポート 進捗 80% 課題 レビュー待ち 3件 来週の予定",
        "デザインレビュー コメント: 余白をそろえる ボタンの角丸を統一する",
        "Settings General Appearance Notifications Privacy Security Keyboard",
        "ログイン ユーザー名 パスワード パスワードをお忘れですか",
    ]

    /// ライブラリへ入れる。`Library.add` は使わない（書き込みが裏のキューで、このプロセスは終わりに exit するため）。
    /// 項目を全部埋めた `ShotRecord` を `store.write` で同期に書く。
    @MainActor
    static func seed(count: Int) throws {
        try HistoryProbe.requireDataRoot()
        let store = Library.shared.store
        var rng = SplitMix64(seed: 7)
        let now = Date()
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        // 日付をばらす: 今日・昨日・数日前（それ以前も少し）。
        let dayOffsets = [0, 0, 0, 0, 1, 1, 1, 2, 3, 3, 4, 6, 9, 14]
        var written = 0
        for i in 0..<count {
            let offset = dayOffsets[Int(rng.next() % UInt64(dayOffsets.count))]
            let day = calendar.date(byAdding: .day, value: -offset, to: startOfToday)!
            // 今日の分は「いま」より前に収める。
            let maxSeconds = offset == 0 ? max(60, Int(now.timeIntervalSince(startOfToday)) - 30) : 86_000
            let created = day.addingTimeInterval(Double(Int(rng.next() % UInt64(maxSeconds))) + Double(i) * 0.001)

            let record = makeRecord(index: i, created: created, rng: &rng, ocr: true)
            let size = CGSize(width: record.pixelWidth, height: record.pixelHeight)
            guard let image = drawImage(index: i, size: size, record: record) else { continue }
            try store.write(record, image: image)
            if record.hasAnnotations, let annotated = drawAnnotated(image) {
                try store.saveAnnotations(id: record.id, json: Data("{}".utf8), rendered: annotated)
            }
            written += 1
        }
        print("seeded \(written) items into \(store.root.path)")
        print("検索に使える語: invoice（OCR・タグ・ウィンドウ名）, 請求書, Safari, Xcode, Slack, エラー")
    }

    /// メタだけの合成レコード（`history-search-timing` 用にも使う）。
    static func syntheticRecords(count: Int, rng: inout SplitMix64) -> [ShotRecord] {
        let now = Date()
        return (0..<count).map { i in
            let created = now.addingTimeInterval(-Double(i) * 900)
            return makeRecord(index: i, created: created, rng: &rng, ocr: true)
        }
    }

    static func makeRecord(index i: Int, created: Date, rng: inout SplitMix64, ocr: Bool) -> ShotRecord {
        let kinds: [CaptureKind] = [.area, .area, .area, .window, .window, .fullscreen, .imported]
        let kind = kinds[Int(rng.next() % UInt64(kinds.count))]
        let sizes: [(Int, Int)] = [(1280, 800), (1600, 900), (800, 600), (640, 960), (1000, 1000), (1440, 810), (900, 300)]
        let (w, h) = sizes[Int(rng.next() % UInt64(sizes.count))]
        let hasApp = kind != .imported || rng.next() % 3 == 0
        let app = hasApp ? apps[Int(rng.next() % UInt64(apps.count))] : nil
        let windowTitle = (kind == .window || rng.next() % 3 == 0) ? windowTitles[Int(rng.next() % UInt64(windowTitles.count))] : nil
        var tags: [String] = []
        if rng.next() % 3 == 0 { tags.append(tagPool[Int(rng.next() % UInt64(tagPool.count))]) }
        if rng.next() % 6 == 0 { tags.append(tagPool[Int(rng.next() % UInt64(tagPool.count))]) }
        let title: String? = rng.next() % 5 == 0 ? "メモ \(i + 1)" : nil
        // OCR は一部をまだ読んでいない状態（nil）、一部を文字なし（""）にする。
        var ocrText: String?
        if ocr {
            switch rng.next() % 10 {
            case 0: ocrText = nil
            case 1: ocrText = ""
            default:
                let lines = 2 + Int(rng.next() % 5)
                ocrText = (0..<lines).map { _ in phrases[Int(rng.next() % UInt64(phrases.count))] }.joined(separator: "\n")
            }
        }
        return ShotRecord(
            id: LibraryStore.makeIDForProbe(created), createdAt: created, kind: kind, pixelWidth: w, pixelHeight: h,
            scale: kind == .imported ? 1 : 2, appName: app, windowTitle: windowTitle, title: title, tags: Array(Set(tags)).sorted(),
            favorite: rng.next() % 7 == 0, ocrText: ocrText, hasAnnotations: rng.next() % 6 == 0)
    }

    // MARK: 画像を描く

    /// 文字と模様のある画像。件ごとに色合いと並びが変わる。
    static func drawImage(index: Int, size: CGSize, record: ShotRecord) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        guard
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let hue = CGFloat((index * 37) % 360) / 360
        let top = NSColor(hue: hue, saturation: 0.45, brightness: 0.96, alpha: 1)
        let bottom = NSColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.82, alpha: 1)
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: 0, y: 0), options: [])

        // 窓っぽい白い面と、タイトルバー。
        let margin = CGFloat(min(w, h)) * 0.08
        let panel = CGRect(x: margin, y: margin, width: CGFloat(w) - margin * 2, height: CGFloat(h) - margin * 2)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.addPath(CGPath(roundedRect: panel, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(NSColor(white: 0.9, alpha: 1).cgColor)
        ctx.fill(CGRect(x: panel.minX, y: panel.maxY - 44, width: panel.width, height: 44))
        for (n, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            ctx.setFillColor(c.cgColor)
            ctx.fillEllipse(in: CGRect(x: panel.minX + 16 + CGFloat(n) * 22, y: panel.maxY - 30, width: 13, height: 13))
        }
        // 模様（格子の縞）。
        ctx.setStrokeColor(NSColor(hue: hue, saturation: 0.25, brightness: 0.9, alpha: 1).cgColor)
        ctx.setLineWidth(2)
        var x = panel.minX + 20
        while x < panel.maxX - 20 {
            ctx.move(to: CGPoint(x: x, y: panel.minY + 16))
            ctx.addLine(to: CGPoint(x: x + 60, y: panel.maxY - 60))
            ctx.strokePath()
            x += 46
        }

        // 文字: 見出し（アプリ名）と、OCR に入れた文を数行。
        let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsctx
        let headline = [record.appName, record.windowTitle].compactMap { $0 }.joined(separator: " — ")
        let fontSize = max(18, CGFloat(min(w, h)) / 22)
        (headline.isEmpty ? "Kiritori #\(index)" : headline).draw(
            at: CGPoint(x: panel.minX + 24, y: panel.maxY - 80),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: fontSize * 1.25), .foregroundColor: NSColor.black])
        var y = panel.maxY - 80 - fontSize * 2.2
        for line in (record.ocrText ?? "Sample text \(index)").split(separator: "\n").prefix(6) {
            if y < panel.minY + fontSize { break }
            String(line).draw(
                at: CGPoint(x: panel.minX + 24, y: y),
                withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor(white: 0.12, alpha: 1)])
            y -= fontSize * 1.7
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// 注釈つきの見た目（赤い枠と矢印っぽい線）。
    static func drawAnnotated(_ image: CGImage) -> CGImage? {
        guard
            let ctx = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(CGFloat(max(4, image.width / 220)))
        ctx.stroke(CGRect(x: CGFloat(image.width) * 0.2, y: CGFloat(image.height) * 0.3, width: CGFloat(image.width) * 0.5, height: CGFloat(image.height) * 0.22))
        return ctx.makeImage()
    }
}

extension LibraryStore {
    /// 検証用: 日付を指定した id（本番の `makeID` は internal なので、同じ形式をここで作る）。
    static func makeIDForProbe(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let suffix = String(UInt16.random(in: 0...UInt16.max), radix: 16)
        return "\(f.string(from: date))-\(String(repeating: "0", count: 4 - suffix.count))\(suffix)"
    }
}

// MARK: 索引づけの確認

/// 裏の索引づけ（画面なし）が、`ocrText` が nil の件を読んでディスクの meta.json まで書き戻すかを確かめる。
@MainActor
enum IndexCheck {
    static func run(seconds: Double) async throws {
        let store = Library.shared.store
        let before = store.loadAll()
        let pending = before.filter { $0.ocrText == nil }.map(\.id)
        print("before: items=\(before.count) ocrText=nil: \(pending.count)")
        let t = Perf.now()
        await HistoryIndexer.shared.runForProbe(seconds: seconds)
        // 書き込みは裏のキューで進むので、少し待ってからディスクを読み直す。
        try await Task.sleep(nanoseconds: 800_000_000)
        let after = store.loadAll()
        let afterByID = Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0) })
        let filled = pending.filter { afterByID[$0]?.ocrText != nil }
        let nonEmpty = filled.filter { !(afterByID[$0]?.ocrText ?? "").isEmpty }
        print(String(format: "after: ocrText=nil: %d  filled=%d/%d  nonEmpty=%d  elapsed=%.1fs", after.filter { $0.ocrText == nil }.count, filled.count, pending.count, nonEmpty.count, Perf.now() - t))
        if let id = nonEmpty.first, let text = afterByID[id]?.ocrText {
            print("sample(\(id)): \(text.replacingOccurrences(of: "\n", with: " / ").prefix(120))")
        }
        // 名前・タグ・お気に入りが書き戻しで壊れていないか（読む前の値と比べる）。
        let changed = before.filter { b in
            guard let a = afterByID[b.id] else { return true }
            return a.title != b.title || a.tags != b.tags || a.favorite != b.favorite || a.appName != b.appName
        }
        print("metadata changed other than ocrText: \(changed.count)")
        if filled.count != pending.count { throw HistoryProbe.ProbeError(description: "index-ocr: 全件は書き戻されませんでした") }
    }
}
