import AppKit
import KiritoriCore
import SwiftUI

/// 1 件を選んだときに右に出る詳細。
struct HistoryDetail: View {
    let item: ShotRecord
    @ObservedObject var model: HistoryModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DetailPreview(item: item)

                // 名前
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(displayTitle)
                            .font(.headline)
                            .foregroundStyle(item.title == nil ? Color.secondary : Color.primary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button { model.requestEdit(.title, for: item) } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless)
                            .help("名前を付ける")
                    }
                    Text(Self.dateText(item.createdAt))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                // 操作
                HStack(spacing: 6) {
                    Button { model.open([item]) } label: { Label("開く", systemImage: "pencil.and.outline") }
                    Button { model.copy([item]) } label: { Label("コピー", systemImage: "doc.on.doc") }
                    Button { model.export([item]) } label: { Label("書き出す", systemImage: "square.and.arrow.up") }
                    Button { model.pin([item]) } label: { Image(systemName: "pin") }
                        .help("固定表示")
                }
                .controlSize(.small)
                .labelStyle(.titleAndIcon)

                Divider()

                // 属性
                VStack(alignment: .leading, spacing: 7) {
                    row("寸法", "\(item.pixelWidth) × \(item.pixelHeight) px（\(Self.scaleText(item.scale))）")
                    row("種類", item.kind.displayName)
                    if let app = item.appName, !app.isEmpty { row("アプリ", app) }
                    if let window = item.windowTitle, !window.isEmpty { row("ウィンドウ", window) }
                    if item.hasAnnotations { row("注釈", "あり") }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("タグ").font(.callout).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                        if item.tags.isEmpty {
                            Text("なし").font(.callout).foregroundStyle(.tertiary)
                        } else {
                            Text(item.tags.joined(separator: ", ")).font(.callout).textSelection(.enabled)
                        }
                        Spacer(minLength: 4)
                        Button { model.requestEdit(.tags, for: item) } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless)
                            .help("タグを編集")
                    }
                }

                Divider()

                // OCR の文字
                VStack(alignment: .leading, spacing: 6) {
                    Text("画像内の文字").font(.subheadline.weight(.semibold))
                    ocrBody
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var ocrBody: some View {
        if let text = item.ocrText {
            if text.isEmpty {
                Text("文字は見つかりませんでした").font(.callout).foregroundStyle(.tertiary)
            } else {
                SelectableText(text: text)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("文字を読み取り中…").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var displayTitle: String { item.title ?? "名前なし" }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.callout).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(value).font(.callout).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    static func scaleText(_ scale: Double) -> String {
        scale == scale.rounded() ? "\(Int(scale))x" : String(format: "%.1fx", scale)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日（E）H:mm:ss"
        return f
    }()

    static func dateText(_ date: Date) -> String { dateFormatter.string(from: date) }
}

/// 大きめのプレビュー。先にキャッシュを同期で見て、無ければサムネイルを出しつつ裏で読む。
private struct DetailPreview: View {
    let item: ShotRecord
    @State private var loaded: (key: String, image: NSImage)?

    init(item: ShotRecord) {
        self.item = item
        if let image = HistoryImages.cachedPreview(item) ?? HistoryImages.cachedThumbnail(item) {
            _loaded = State(initialValue: (item.imageKey, image))
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            if let loaded {
                Image(nsImage: loaded.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(6)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 210)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
        .task(id: item.imageKey) {
            if !(HistoryImages.cachedPreview(item) != nil && loaded?.key == item.imageKey),
                let image = await HistoryImages.preview(item)
            {
                loaded = (item.imageKey, image)
            }
            // 注釈を保存した直後は、焼き込み画像のファイルが裏でこれから書き換わる。少し待って読み直す。
            if HistoryImages.isRecentlyModified(item), let image = await HistoryImages.refreshedPreview(item) {
                loaded = (item.imageKey, image)
            }
        }
    }
}

/// 選んでコピーできる文字。SwiftUI の `textSelection` ではなく NSTextView にして、
/// ⌘C を窓のキー処理から標準の `copy:` へ確実に回せるようにしている。
struct SelectableText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> SelfSizingTextView {
        let view = SelfSizingTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1)
        view.textColor = .labelColor
        view.string = text
        return view
    }

    func updateNSView(_ view: SelfSizingTextView, context: Context) {
        if view.string != text {
            view.string = text
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelfSizingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 260
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}

final class SelfSizingTextView: NSTextView {
    func height(forWidth width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height(forWidth: max(bounds.width, 200)))
    }
}
