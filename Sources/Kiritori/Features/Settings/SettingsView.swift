import AppKit
import KiritoriCore
import SwiftUI

/// 設定の窓の中身。変えたらすぐ `Preferences` に書く（保存ボタンは無い）。
/// タブは上の分節コントロール（macOS の設定画面と同じ見た目で、窓を画像にしたときも確実に写る）。
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.tab) {
                ForEach(SettingsTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 4)

            Group {
                switch model.tab {
                case .general: GeneralTab(model: model)
                case .capture: CaptureTab(model: model)
                case .shortcuts: ShortcutsTab(model: model)
                case .thumbnail: ThumbnailTab(model: model)
                case .storage: StorageTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: SettingsTab.contentWidth, height: model.tab.contentHeight)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// `Preferences` の値に結びつける。読むのは表示のたび、書くのは本人が操作したときだけ。
private func pref<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
    Binding(get: get, set: { set($0) })
}

// MARK: 一般

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("撮影したあと") {
                Toggle("クリップボードにコピーする", isOn: pref({ Preferences.copyAfterCapture }, { Preferences.copyAfterCapture = $0 }))
                Toggle("サムネイルを表示する", isOn: pref({ Preferences.showOverlayAfterCapture }, { Preferences.showOverlayAfterCapture = $0 }))
                Toggle("フォルダに自動で保存する", isOn: pref({ Preferences.saveAfterCapture }, { Preferences.saveAfterCapture = $0 }))
                Text("保存先は「保存」タブで選べます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("音") {
                Toggle("シャッター音を鳴らす", isOn: pref({ Preferences.playSound }, { Preferences.playSound = $0 }))
            }
            Section("起動") {
                Toggle("ログイン時に起動する", isOn: pref({ model.loginEnabled }, { model.setLoginEnabled($0) }))
                if let note = model.loginNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: 撮影

private struct CaptureTab: View {
    /// `Preferences` が変わったときに描き直すため（値は `Preferences` から読む）。
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("ウィンドウの撮影") {
                Toggle("ウィンドウの影を含める", isOn: pref({ Preferences.windowShadow }, { Preferences.windowShadow = $0 }))
            }
            Section("範囲の選択") {
                Toggle("ルーペ（拡大表示）を出す", isOn: pref({ Preferences.showMagnifier }, { Preferences.showMagnifier = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: ショートカット

private struct ShortcutsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases, id: \.self) { action in
                    ShortcutRow(model: model, action: action)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("「記録」を押してからキーを押します。Esc でやめる、⌫ で割り当てを外します。")
                    if let message = model.shortcutMessage {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(model.recording == nil ? Color.secondary : Color.orange)
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                HStack {
                    Spacer()
                    Button("すべて既定に戻す") { model.resetShortcuts() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutRow: View {
    @ObservedObject var model: SettingsModel
    let action: HotKeyAction

    var body: some View {
        let recording = model.recording == action
        let combo = Preferences.combo(for: action)
        HStack(spacing: 10) {
            Text(action.title)
            if model.unavailableHotKeys.contains(action) && !recording {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("この組み合わせは登録できませんでした（ほかのアプリやシステムが使っている可能性があります）")
            }
            Spacer()
            Text(recording ? "キーを押してください…" : (combo?.displayString ?? "なし"))
                .font(.body)
                .foregroundStyle(recording ? Color.accentColor : (combo == nil ? Color.secondary : Color.primary))
                .frame(minWidth: 110)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(recording ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: recording ? 2 : 1)
                )
            Button(recording ? "やめる" : "記録") {
                if recording { model.stopRecording() } else { model.startRecording(action) }
            }
            .frame(minWidth: 56)
        }
    }
}

// MARK: サムネイル

private struct ThumbnailTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("撮影後に出るサムネイル") {
                Picker("出す隅", selection: pref({ Preferences.overlayCorner }, { Preferences.overlayCorner = $0 })) {
                    ForEach(OverlayCorner.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("自動で閉じるまで", selection: pref({ Preferences.overlayAutoCloseSeconds }, { Preferences.overlayAutoCloseSeconds = $0 })) {
                    ForEach(Self.options(including: Preferences.overlayAutoCloseSeconds), id: \.self) { seconds in
                        Text(seconds == 0 ? "閉じない" : "\(seconds) 秒").tag(seconds)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// 選べる秒数。保存されている値が一覧に無い（手で書き換えた等）ときは、その値も並べて、選択が空にならないようにする。
    static func options(including current: Int) -> [Int] {
        let base = [0, 3, 5, 10, 30]
        return base.contains(current) ? base : (base + [current]).sorted()
    }
}

extension OverlayCorner {
    var title: String {
        switch self {
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        case .topLeft: return "左上"
        case .topRight: return "右上"
        }
    }
}

// MARK: 保存

private struct StorageTab: View {
    @ObservedObject var model: SettingsModel

    private var libraryRoot: URL { LibraryStore.defaultRoot() }

    var body: some View {
        Form {
            Section("書き出し") {
                LabeledContent("書き出し先") {
                    HStack(spacing: 8) {
                        Text(Preferences.exportFolder.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(Preferences.exportFolder.path)
                        Button("選択…") { chooseFolder() }
                    }
                }
                Picker("形式", selection: pref({ Preferences.exportFormat }, { Preferences.exportFormat = $0 })) {
                    Text("PNG").tag(ImageFormat.png)
                    Text("JPEG").tag(ImageFormat.jpeg)
                }
                .pickerStyle(.segmented)
            }
            Section("履歴") {
                Picker("履歴を残す日数", selection: pref({ Preferences.retentionDays }, { Preferences.retentionDays = $0 })) {
                    ForEach(Self.retentionOptions(including: Preferences.retentionDays), id: \.self) { days in
                        Text(days == 0 ? "消さない" : "\(days) 日").tag(days)
                    }
                }
                Text("お気に入りは消えません。古いものの整理は、次に起動したときに行います。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("ライブラリの場所") {
                LabeledContent("保存先") {
                    HStack(spacing: 8) {
                        Text(libraryRoot.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .help(libraryRoot.path)
                        Button("Finder で開く") { NSWorkspace.shared.open(libraryRoot) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    static func retentionOptions(including current: Int) -> [Int] {
        let base = [0, 7, 30, 90]
        return base.contains(current) ? base : (base + [current]).sorted()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選択"
        panel.directoryURL = Preferences.exportFolder
        if panel.runModal() == .OK, let url = panel.url {
            Preferences.exportFolder = url
        }
    }
}
