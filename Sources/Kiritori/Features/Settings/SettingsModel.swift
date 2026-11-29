import AppKit
import Combine
import KiritoriCore
import ServiceManagement

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, capture, shortcuts, thumbnail, storage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "一般"
        case .capture: return "撮影"
        case .shortcuts: return "ショートカット"
        case .thumbnail: return "サムネイル"
        case .storage: return "保存"
        }
    }

    static let contentWidth: CGFloat = 560

    /// 窓の中身の高さ。タブごとの量に合わせる（足りなければ中でスクロールする）。
    var contentHeight: CGFloat {
        switch self {
        case .general: return 480
        case .capture: return 250
        case .shortcuts: return 480
        case .thumbnail: return 250
        case .storage: return 450
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .capture: return "camera.viewfinder"
        case .shortcuts: return "keyboard"
        case .thumbnail: return "rectangle.on.rectangle"
        case .storage: return "externaldrive"
        }
    }
}

/// 設定の画面の状態。値そのものは `Preferences` が持ち、ここは画面だけの状態（選んだタブ・記録中・メッセージ）を持つ。
/// 組み立てや表示の時点では `Preferences` に何も書かない（書くのは、本人が操作したときだけ）。
@MainActor
final class SettingsModel: ObservableObject {
    @Published var tab: SettingsTab = .general

    /// ショートカットを記録中の操作。
    @Published private(set) var recording: HotKeyAction?
    /// 記録中・記録後の知らせ（ほかの行と同じ組み合わせ、修飾キーが無い、など）。
    @Published private(set) var shortcutMessage: String?
    @Published private(set) var loginMessage: String?

    private var monitor: Any?
    private var observer: NSObjectProtocol?

    init() {
        // `Preferences` が変わったら描き直す（ほかから変わった場合も、ショートカットの登録結果も）。
        observer = NotificationCenter.default.addObserver(forName: Preferences.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.objectWillChange.send()
                // 登録のやり直し（AppDelegate）は少し後に終わるので、結果の表示もう一度描く。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.objectWillChange.send() }
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: ログイン時に起動

    var loginStatus: SMAppService.Status { SMAppService.mainApp.status }

    var loginEnabled: Bool {
        let status = loginStatus
        return status == .enabled || status == .requiresApproval
    }

    func setLoginEnabled(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginMessage = nil
        } catch {
            loginMessage = "登録できませんでした: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }

    /// 状態から出す補足（登録できない理由・許可が要ること）。
    var loginNote: String? {
        if let loginMessage { return loginMessage }
        switch loginStatus {
        case .requiresApproval: return "システム設定の「ログイン項目」で Kiritori を許可してください。"
        case .notFound: return "アプリとして配置されていない起動のため、ログイン時の起動は登録できません。"
        default: return nil
        }
    }

    // MARK: ショートカットの記録

    func startRecording(_ action: HotKeyAction) {
        stopRecording(restore: false)
        shortcutMessage = nil
        recording = action
        // 登録済みのショートカットは、窓にキーが届く前に OS が拾ってしまう（押した組み合わせで撮影が始まる）。
        // 記録の間は外し、終わったら `Preferences.didChange` で戻す。
        HotKeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording != nil else { return event }
            return MainActor.assumeIsolated { self.handleRecorded(event) ? nil : event }
        }
    }

    /// 記録をやめる。`restore` なら、外していたショートカットを戻す。
    func stopRecording(restore: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let wasRecording = recording != nil
        recording = nil
        if restore && wasRecording { NotificationCenter.default.post(name: Preferences.didChange, object: nil) }
    }

    /// 記録中に押されたキーを扱う。扱ったら true（そのキーは他へ渡さない）。
    private func handleRecorded(_ event: NSEvent) -> Bool {
        guard let action = recording else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        // Esc: やめる。⌫: 割り当てを外す。
        if flags.isEmpty && event.keyCode == 53 {
            stopRecording()
            return true
        }
        if flags.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
            Preferences.setCombo(nil, for: action)
            shortcutMessage = "「\(action.title)」の割り当てを外しました"
            stopRecording(restore: false)  // setCombo が通知して、登録をやり直す
            return true
        }
        guard let combo = KeyCombo(event: event) else {
            shortcutMessage = "⌘・⌃・⌥ のどれかと一緒に押してください（Esc でやめる、⌫ で割り当てを外す）"
            return true
        }
        if let other = HotKeyAction.allCases.first(where: { $0 != action && Preferences.combo(for: $0) == combo }) {
            shortcutMessage = "\(combo.displayString) は「\(other.title)」と同じです。別の組み合わせを押してください"
            return true
        }
        Preferences.setCombo(combo, for: action)
        shortcutMessage = nil
        stopRecording(restore: false)
        return true
    }

    /// すべて既定に戻す（保存されている値を消すので、既定が変わっても追従する）。
    func resetShortcuts() {
        stopRecording(restore: false)
        for action in HotKeyAction.allCases { Preferences.set(nil, "hotkey.\(action.rawValue)") }
        shortcutMessage = nil
    }

    /// 登録できなかったショートカット（ほかのアプリが使っている等）。
    var unavailableHotKeys: [HotKeyAction] {
        (NSApp.delegate as? AppDelegate)?.unavailableHotKeys ?? []
    }
}
