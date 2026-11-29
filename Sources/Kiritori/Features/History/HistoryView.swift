import AppKit
import KiritoriCore
import SwiftUI
import UniformTypeIdentifiers

/// 履歴の窓の中身。上にツールバー、左に格子、右に詳細（1 件を選んだとき）、下に件数。
struct HistoryView: View {
    @ObservedObject var model: HistoryModel

    var body: some View {
        VStack(spacing: 0) {
            HistoryToolbar(model: model)
            Divider()
            HStack(spacing: 0) {
                content
                if let item = model.selectedItem {
                    Divider()
                    HistoryDetail(item: item, model: model)
                        .id(item.id)
                        .frame(width: 300)
                }
            }
            Divider()
            HistoryStatusBar(model: model)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 680, minHeight: 420)
        // 編集は窓の中の重ね表示にする（別の窓だと、メインメニューが無いので ⌘V などが効かない）。
        .overlay {
            if let request = model.editing {
                EditOverlay(request: request, onCommit: { text in
                    model.commit(request, text: text)
                    model.editing = nil
                }, onCancel: { model.editing = nil })
                .id(request.id)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLibraryEmpty {
            HistoryEmptyState()
        } else if model.visible.isEmpty {
            HistoryNoResults()
        } else {
            HistoryGrid(model: model)
        }
    }
}

// MARK: ツールバー

private struct HistoryToolbar: View {
    @ObservedObject var model: HistoryModel

    var body: some View {
        HStack(spacing: 12) {
            Picker("種類", selection: $model.kindFilter) {
                ForEach(HistoryKindFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 8)

            Toggle(isOn: $model.favoritesOnly) {
                Label("お気に入りだけ", systemImage: model.favoritesOnly ? "star.fill" : "star")
            }
            .toggleStyle(.button)
            .help("お気に入りだけを表示")

            SearchField(text: $model.query, placeholder: "タイトル・アプリ・文字で検索")
                .frame(width: 240)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// 標準の検索欄。入力のたびに値を返す。
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSSearchField { parent.text = field.stringValue }
        }

        /// ×ボタンで消したとき。
        @objc func changed(_ sender: NSSearchField) {
            parent.text = sender.stringValue
        }
    }
}

// MARK: 格子

private struct HistoryGrid: View {
    @ObservedObject var model: HistoryModel
    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            HistoryCell(item: item, selected: model.selection.contains(item.id))
                                .contentShape(Rectangle())
                                .onTapGesture { handleClick(item) }
                                .onDrag { dragProvider(for: item) }
                                .contextMenu { HistoryMenu(model: model, itemID: item.id) }
                        }
                    } header: {
                        SectionHeader(title: section.title, count: section.items.count)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func handleClick(_ item: ShotRecord) {
        let event = NSApp.currentEvent
        // 検索欄などに文字入力のフォーカスが残っていると一覧のキーが効かないので、手放す。
        NSApp.keyWindow?.makeFirstResponder(nil)
        if (event?.clickCount ?? 1) >= 2 {
            model.select([item.id])
            model.open([item])
        } else {
            model.click(item.id, modifiers: event?.modifierFlags ?? [])
        }
    }

    /// 他のアプリへファイルとして渡す。撮った直後でファイルがまだ無いときは、書き終わるまで待ってから渡す。
    private func dragProvider(for item: ShotRecord) -> NSItemProvider {
        let id = item.id
        // ファイルがもうあれば、普通のファイル URL として渡す（Finder など URL を期待する受け側に確実に落とせる）。
        // 保存の途中なら、下の「待ってから渡す」ほうを使う（途中の古いファイルを渡さない）。
        if !Library.shared.isSaving(id), let url = Library.shared.draggableFileURL(for: id),
            let provider = NSItemProvider(contentsOf: url)
        {
            return provider
        }
        let provider = NSItemProvider()
        provider.suggestedName = Library.shared.exportBaseName(for: item)
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all
        ) { completion in
            Task { @MainActor in
                await Library.shared.waitUntilSaved(id)
                if let url = Library.shared.draggableFileURL(for: id) {
                    completion(url, false, nil)
                } else {
                    completion(nil, false, CocoaError(.fileNoSuchFile))
                }
            }
            return nil
        }
        return provider
    }
}

private struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.headline)
            Text("\(count) 件").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .padding(.horizontal, 2)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HistoryCell: View {
    let item: ShotRecord
    let selected: Bool

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                ThumbnailImage(item: item)
                    .padding(5)
            }
            .frame(height: 116)
            .overlay(alignment: .topTrailing) { badges.padding(5) }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor).opacity(0.5), lineWidth: selected ? 3 : 1)
            )

            VStack(spacing: 1) {
                Text(Self.timeText(item.createdAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(selected ? Color.white : Color.primary)
                if let app = item.appName, !app.isEmpty {
                    Text(app)
                        .font(.caption2)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(selected ? Color.accentColor : Color.clear)
            )
        }
        .padding(2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 3) {
            if item.hasAnnotations {
                Image(systemName: "pencil.tip.crop.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .help("注釈つき")
            }
            if item.favorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(Color.yellow)
                    .help("お気に入り")
            }
        }
        .font(.system(size: 13))
        .shadow(color: Color.black.opacity(0.35), radius: 1.5)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "H:mm"
        return f
    }()

    static func timeText(_ date: Date) -> String { timeFormatter.string(from: date) }
}

/// サムネイル。先にキャッシュを同期で見て、無ければ裏で読む。
private struct ThumbnailImage: View {
    let item: ShotRecord
    @State private var loaded: (key: String, image: NSImage)?

    init(item: ShotRecord) {
        self.item = item
        if let image = HistoryImages.cachedThumbnail(item) {
            _loaded = State(initialValue: (item.imageKey, image))
        }
    }

    var body: some View {
        Group {
            if let loaded {
                Image(nsImage: loaded.image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
            }
        }
        .task(id: item.imageKey) {
            if loaded?.key != item.imageKey, let image = await HistoryImages.thumbnail(item) {
                loaded = (item.imageKey, image)
            }
            // 注釈を保存した直後は、縮小画像のファイルが裏でこれから書き換わる。少し待ってキャッシュを通さずに読み直す。
            if HistoryImages.isRecentlyModified(item), let image = await HistoryImages.refreshedThumbnail(item) {
                loaded = (item.imageKey, image)
            }
        }
    }
}

// MARK: 右クリックのメニュー

private struct HistoryMenu: View {
    @ObservedObject var model: HistoryModel
    let itemID: String

    var body: some View {
        let targets = model.targets(for: itemID)
        let many = targets.count > 1
        Button { model.open(targets) } label: { Label("開く", systemImage: "pencil.and.outline") }
        Button { model.copy(targets) } label: { Label("コピー", systemImage: "doc.on.doc") }
        Button { model.export(targets) } label: { Label("書き出す", systemImage: "square.and.arrow.up") }
        Button { model.pin(targets) } label: { Label("固定表示", systemImage: "pin") }
        Divider()
        Button { model.toggleFavorite(targets) } label: {
            let all = targets.allSatisfy(\.favorite)
            Label(all ? "お気に入りを外す" : "お気に入りにする", systemImage: all ? "star.slash" : "star")
        }
        if !many, let item = targets.first {
            Button { model.requestEdit(.title, for: item) } label: { Label("名前を付ける…", systemImage: "character.cursor.ibeam") }
            Button { model.requestEdit(.tags, for: item) } label: { Label("タグを編集…", systemImage: "tag") }
        }
        Button { model.reveal(targets) } label: { Label("Finder で表示", systemImage: "folder") }
        Divider()
        Button(role: .destructive) { model.delete(targets) } label: { Label("削除", systemImage: "trash") }
    }
}

// MARK: 空のとき・当たらないとき

private struct HistoryEmptyState: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
            Text("まだ何も撮っていません")
                .font(.title3.weight(.medium))
            if let combo = Preferences.combo(for: .captureArea) {
                Text("\(combo.displayString) で範囲を撮影できます")
                    .foregroundStyle(.secondary)
            } else {
                Text("範囲撮影のショートカットは未設定です（設定で決められます）")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryNoResults: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text("見つかりません")
                .font(.title3.weight(.medium))
            Text("検索語や絞り込みを変えてみてください")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryStatusBar: View {
    @ObservedObject var model: HistoryModel

    var body: some View {
        HStack {
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var summary: String {
        var parts = [model.hasActiveFilter ? "\(model.visible.count) / \(model.totalCount) 件" : "\(model.totalCount) 件"]
        if model.selection.count > 1 { parts.append("\(model.selection.count) 件を選択中") }
        return parts.joined(separator: " ・ ")
    }
}

// MARK: 名前・タグの編集

/// 名前・タグの入力。窓の中に重ねて出す（入力は窓の field editor に入るので、⌘C・⌘V・⌘A などを窓が標準の編集操作へ回せる）。
private struct EditOverlay: View {
    let request: HistoryModel.EditRequest
    let onCommit: (String) -> Void
    let onCancel: () -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(request: HistoryModel.EditRequest, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.request = request
        self.onCommit = onCommit
        self.onCancel = onCancel
        _text = State(initialValue: request.initial)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture { onCancel() }
            VStack(alignment: .leading, spacing: 12) {
                Text(request.field == .title ? "名前を付ける" : "タグを編集")
                    .font(.headline)
                TextField(request.field == .title ? "名前" : "カンマ区切り（例: 請求書, 経理）", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { onCommit(text) }
                    .onExitCommand { onCancel() }
                HStack {
                    Spacer()
                    Button("キャンセル") { onCancel() }
                    Button("保存") { onCommit(text) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 380)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.3), radius: 18, y: 6)
        }
        .onAppear { focused = true }
    }
}
