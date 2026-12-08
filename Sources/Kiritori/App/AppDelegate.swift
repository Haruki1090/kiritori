import AppKit
import KiritoriCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var failedHotKeys: [HotKeyAction] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupMainMenu()
        registerHotKeys()
        NotificationCenter.default.addObserver(
            forName: Preferences.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerHotKeys() }
        }
        _ = Library.shared  // 一覧を先に読んでおく
        CapturePipeline.shared.prepare()
        // 最初の 1 枚で待たされないよう、サムネイルの部品を先に 1 回作っておく。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated { QuickAccessController.shared.prewarm() }
        }
        HistoryController.shared.startBackgroundWork()
        if ScreenCapturer.hasPermission {
            ScreenCapturer.shared.prewarm()
        }
        debugAutoCapture()
    }

    /// 検証用（`KIRITORI_DEBUG_AUTOCAPTURE=<秒>`）。ショートカットを押したときと同じ入口から範囲選択を始め、指定の秒数で取り消す。
    /// アプリを前面にしないまま始まるので、ショートカットから呼ばれたときの窓の状態を確かめられる。
    private func debugAutoCapture() {
        guard URLCommands.isVerifying,
            let seconds = ProcessInfo.processInfo.environment["KIRITORI_DEBUG_AUTOCAPTURE"].flatMap(Double.init)
        else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.perform(.captureArea) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2 + seconds) {
            MainActor.assumeIsolated { CaptureCoordinator.shared.cancel() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// `kiritori://…` を受ける。
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "kiritori" {
                URLCommands.handle(url)
            } else if url.isFileURL {
                URLCommands.openAnnotate(fileURL: url)
            }
        }
    }

    // MARK: メニューバー

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Kiritori")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// 開くたびに作り直す（ショートカットの表示を最新にするため）。
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ selector: Selector, hotKey: HotKeyAction? = nil, symbol: String? = nil) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            if let hotKey, let combo = Preferences.combo(for: hotKey), !failedHotKeys.contains(hotKey) {
                item.keyEquivalent = KeyCombo.keyName(combo.keyCode).lowercased()
                item.keyEquivalentModifierMask = combo.menuModifierMask
            }
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        add("範囲を撮影", #selector(captureArea), hotKey: .captureArea, symbol: "rectangle.dashed")
        add("ウィンドウを撮影", #selector(captureWindow), hotKey: .captureWindow, symbol: "macwindow")
        add("全画面を撮影", #selector(captureFullscreen), hotKey: .captureFullscreen, symbol: "display")
        add("スクロールキャプチャ", #selector(captureScrolling), hotKey: .captureScrolling, symbol: "arrow.up.and.down.text.horizontal")
        add("前回と同じ範囲を撮影", #selector(capturePrevious), hotKey: .capturePreviousArea, symbol: "arrow.counterclockwise")
        menu.addItem(.separator())
        add("文字を読み取る（OCR）", #selector(captureText), hotKey: .captureText, symbol: "text.viewfinder")
        add("クリップボードの画像に注釈", #selector(annotateClipboard), symbol: "pencil.tip.crop.circle")
        add("画像を固定表示…", #selector(pinFile), symbol: "pin")
        if PinController.shared.count > 0 {
            add("固定表示のロックを解除", #selector(unlockPins), symbol: "lock.open")
            add("固定表示をすべて閉じる", #selector(closePins), symbol: "pin.slash")
        }
        menu.addItem(.separator())
        add("履歴", #selector(openHistory), hotKey: .openHistory, symbol: "clock.arrow.circlepath")
        add("閉じたサムネイルを戻す", #selector(restoreClosed), symbol: "arrow.uturn.backward")
        menu.addItem(.separator())
        add("設定…", #selector(openSettings), symbol: "gearshape")
        if !ScreenCapturer.hasPermission {
            add("画面収録の許可を確認…", #selector(showPermissionGuide), symbol: "exclamationmark.triangle")
        }
        menu.addItem(.separator())
        add("Kiritori を終了", #selector(quit))
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.unregisterAll()
        failedHotKeys = []
        for action in HotKeyAction.allCases {
            guard let combo = Preferences.combo(for: action) else { continue }
            let ok = HotKeyCenter.shared.register(combo) { [weak self] in
                self?.perform(action)
            }
            if !ok { failedHotKeys.append(action) }
        }
        if !failedHotKeys.isEmpty {
            NSLog("Kiritori: 登録できなかったショートカット: \(failedHotKeys.map(\.rawValue))")
        }
        let registered = HotKeyAction.allCases.filter { Preferences.combo(for: $0) != nil }.count - failedHotKeys.count
        FileHandle.standardError.write(Data("hotkeys registered=\(registered) failed=\(failedHotKeys.count)\n".utf8))
    }

    /// 登録できなかったショートカット（ほかのアプリが使っている等）。設定画面で見せる。
    var unavailableHotKeys: [HotKeyAction] { failedHotKeys }

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .captureArea: captureArea()
        case .captureWindow: captureWindow()
        case .captureFullscreen: captureFullscreen()
        case .capturePreviousArea: capturePrevious()
        case .captureScrolling: captureScrolling()
        case .captureText: captureText()
        case .openHistory: openHistory()
        }
    }

    // MARK: 操作

    @objc private func captureArea() { CaptureCoordinator.shared.captureInteractive(.area) }
    @objc private func captureWindow() { CaptureCoordinator.shared.captureInteractive(.window) }
    @objc private func captureFullscreen() { CaptureCoordinator.shared.captureFullscreen() }
    @objc private func capturePrevious() { CaptureCoordinator.shared.capturePreviousArea() }
    @objc private func captureScrolling() { CaptureCoordinator.shared.captureScrolling() }
    @objc private func captureText() { CaptureCoordinator.shared.captureInteractive(.area, purpose: .text) }
    @objc private func annotateClipboard() { URLCommands.openFromClipboard() }
    @objc private func pinFile() { URLCommands.pin(fileURL: nil) }
    /// 終了の前に、エディタの未保存の注釈を保存し、頼んである書き込み（撮った直後の原本など）が終わるのを待つ。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            let saved = await EditorController.shared.saveAll()
            await Library.shared.flush()
            if !saved || Library.shared.hasUnsavedData {
                // ディスクに書けていないものがある。終了すると失われるので、確かめてから終わる。
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "保存できていない画像や注釈があります"
                alert.informativeText = "このまま終了すると失われます。空き容量を確かめてから、エディタで保存し直すか、必要な画像を書き出してください。"
                alert.addButton(withTitle: "キャンセル")
                alert.addButton(withTitle: "保存せずに終了")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSApp.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// メニューバーには出ない（Dock に出ないアプリなので）が、窓が前にあるときの標準のキーを効かせるために置く。
    /// これが無いと、保存パネルや入力欄で ⌘V・⌘A が効かず、履歴や設定の窓を ⌘W で閉じられない。
    /// 各窓が自分で受けるキー（エディタの ⌘C など）は、窓のほうが先に処理する。
    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        // ⌘Q は割り当てない。固定表示の画像をクリックした直後など、気づかないうちにこのアプリがキーを受けていて、
        // 前面のアプリを終了するつもりの ⌘Q で Kiritori が終了してしまうのを避ける。終了はメニューバーのアイコンから。
        appMenu.addItem(withTitle: "Kiritori を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "ウィンドウ")
        window.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    @objc private func unlockPins() { PinController.shared.unlockAll() }
    @objc private func closePins() { PinController.shared.closeAll() }
    @objc private func openHistory() { HistoryController.shared.show() }
    @objc private func restoreClosed() { QuickAccessController.shared.restoreRecentlyClosed() }
    @objc private func openSettings() { SettingsController.shared.show() }
    @objc private func showPermissionGuide() {
        ScreenCapturer.requestPermission()
        PermissionGuide.show()
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
