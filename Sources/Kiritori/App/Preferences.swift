import Foundation
import KiritoriCore

/// ショートカットを割り当てられる操作。
enum HotKeyAction: String, CaseIterable {
    case captureArea
    case captureWindow
    case captureFullscreen
    case capturePreviousArea
    case captureScrolling
    case captureText
    case openHistory

    var title: String {
        switch self {
        case .captureArea: return "範囲を撮影"
        case .captureWindow: return "ウィンドウを撮影"
        case .captureFullscreen: return "全画面を撮影"
        case .capturePreviousArea: return "前回と同じ範囲を撮影"
        case .captureScrolling: return "スクロールキャプチャ"
        case .captureText: return "文字を読み取る（OCR）"
        case .openHistory: return "履歴を開く"
        }
    }

    /// 既定値。どのアプリにいても効く操作は ⌥、アプリの中の操作は ⌘、と使い分ける（システムの ⌘⇧3/4/5 と同じ数字の並び）。
    var defaultCombo: KeyCombo {
        switch self {
        case .captureFullscreen: return KeyCombo(keyCode: 20, shift: true, option: true)  // ⌥⇧3
        case .captureArea: return KeyCombo(keyCode: 21, shift: true, option: true)  // ⌥⇧4
        case .captureWindow: return KeyCombo(keyCode: 23, shift: true, option: true)  // ⌥⇧5
        case .capturePreviousArea: return KeyCombo(keyCode: 22, shift: true, option: true)  // ⌥⇧6
        case .captureScrolling: return KeyCombo(keyCode: 26, shift: true, option: true)  // ⌥⇧7
        case .captureText: return KeyCombo(keyCode: 19, shift: true, option: true)  // ⌥⇧2
        case .openHistory: return KeyCombo(keyCode: 18, shift: true, option: true)  // ⌥⇧1
        }
    }
}

/// 撮影後のサムネイルを出す画面の隅。
enum OverlayCorner: String, CaseIterable {
    case bottomLeft, bottomRight, topLeft, topRight
}

/// 設定値。UserDefaults にそのまま置く。変えたら `Preferences.didChange` を通知する。
///
/// 機能ごとの設定を足すときは、その機能のフォルダで `extension Preferences` を書き、
/// 下の `defaults`・`bool`・`set` を使う。
enum Preferences {
    static let didChange = Notification.Name("KiritoriPreferencesDidChange")
    static var defaults: UserDefaults { .standard }

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    /// 値を書いて `didChange` を通知する。
    static func set(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    // 撮影後にすること
    static var copyAfterCapture: Bool {
        get { bool("copyAfterCapture", true) }
        set { set(newValue, "copyAfterCapture") }
    }
    static var showOverlayAfterCapture: Bool {
        get { bool("showOverlayAfterCapture", true) }
        set { set(newValue, "showOverlayAfterCapture") }
    }
    static var saveAfterCapture: Bool {
        get { bool("saveAfterCapture", false) }
        set { set(newValue, "saveAfterCapture") }
    }
    static var playSound: Bool {
        get { bool("playSound", true) }
        set { set(newValue, "playSound") }
    }

    // 書き出し
    static var exportFolder: URL {
        get {
            if let path = defaults.string(forKey: "exportFolder") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }
        set { set(newValue.path, "exportFolder") }
    }
    static var exportFormat: ImageFormat {
        get { ImageFormat(rawValue: defaults.string(forKey: "exportFormat") ?? "") ?? .png }
        set { set(newValue.rawValue, "exportFormat") }
    }

    // 撮影
    static var windowShadow: Bool {
        get { bool("windowShadow", true) }
        set { set(newValue, "windowShadow") }
    }
    static var showMagnifier: Bool {
        get { bool("showMagnifier", true) }
        set { set(newValue, "showMagnifier") }
    }

    // サムネイル
    static var overlayCorner: OverlayCorner {
        get { OverlayCorner(rawValue: defaults.string(forKey: "overlayCorner") ?? "") ?? .bottomLeft }
        set { set(newValue.rawValue, "overlayCorner") }
    }
    /// 0 なら自動では閉じない。
    static var overlayAutoCloseSeconds: Int {
        get { defaults.integer(forKey: "overlayAutoCloseSeconds") }
        set { set(newValue, "overlayAutoCloseSeconds") }
    }

    // 履歴
    /// 0 なら消さない。
    static var retentionDays: Int {
        get { defaults.integer(forKey: "retentionDays") }
        set { set(newValue, "retentionDays") }
    }

    // ショートカット
    static func combo(for action: HotKeyAction) -> KeyCombo? {
        let key = "hotkey.\(action.rawValue)"
        guard let data = defaults.data(forKey: key) else { return action.defaultCombo }
        if data.isEmpty { return nil }  // 空は「割り当てなし」
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }

    static func setCombo(_ combo: KeyCombo?, for action: HotKeyAction) {
        let data = combo.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        set(data, "hotkey.\(action.rawValue)")
    }

    // 前回の範囲（画面の ID と、その画面の左上を原点にした pt の矩形）
    static var lastArea: (displayID: UInt32, rect: CGRect)? {
        get {
            guard let d = defaults.dictionary(forKey: "lastArea") as? [String: Double],
                let id = d["display"], let x = d["x"], let y = d["y"], let w = d["w"], let h = d["h"]
            else { return nil }
            return (UInt32(id), CGRect(x: x, y: y, width: w, height: h))
        }
        set {
            guard let v = newValue else {
                defaults.removeObject(forKey: "lastArea")
                return
            }
            defaults.set(
                [
                    "display": Double(v.displayID), "x": v.rect.minX, "y": v.rect.minY,
                    "w": v.rect.width, "h": v.rect.height,
                ], forKey: "lastArea")
        }
    }
}
