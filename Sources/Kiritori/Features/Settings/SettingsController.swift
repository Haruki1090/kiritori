import AppKit
import Combine
import SwiftUI

/// 設定の画面。窓は 1 つだけで、2 回目以降の `show()` は同じ窓を前に出す。
@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    static let shared = SettingsController()

    private var window: NSWindow?
    private var model: SettingsModel?
    private var tabObserver: AnyCancellable?

    func show() {
        let window = self.window ?? makeSharedWindow()
        // メニューバー常駐（Dock に出ない）なので、先にアプリを前面にしてから窓を出す。
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func makeSharedWindow() -> NSWindow {
        let model = SettingsModel()
        let window = Self.makeWindow(model: model)
        window.delegate = self
        window.center()
        self.model = model
        self.window = window
        // タブを切り替えたら、そのタブの量に窓の高さを合わせる（上端は動かさない）。
        tabObserver = model.$tab.dropFirst().sink { [weak window] tab in
            guard let window else { return }
            let old = window.frame
            let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsTab.contentWidth, height: tab.contentHeight))
            let frame = NSRect(x: old.minX, y: old.maxY - target.height, width: old.width, height: target.height)
            window.setFrame(frame, display: true, animate: true)
        }
        return window
    }

    /// 窓を作る（画面には出さない）。検証用の命令も同じ作り方を使う。
    static func makeWindow(model: SettingsModel) -> NSWindow {
        let host = NSHostingController(rootView: SettingsView(model: model))
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.title = "設定"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: SettingsTab.contentWidth, height: model.tab.contentHeight))
        return window
    }

    // MARK: NSWindowDelegate

    /// ショートカットを記録している途中で窓を閉じる・離れたら、記録をやめて登録を戻す。
    func windowDidResignKey(_ notification: Notification) {
        model?.stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        model?.stopRecording()
    }
}
