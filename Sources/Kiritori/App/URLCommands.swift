import AppKit
import KiritoriCore

/// `kiritori://<命令>?<引数>` で外から操作するための入口（Raycast やシェルから呼べる）。
///
///     kiritori://capture-area[?x=&y=&width=&height=&display=&action=]   x,y は画面の左上が原点の pt
///     kiritori://capture-window[?action=]
///     kiritori://capture-fullscreen[?display=&action=]
///     kiritori://capture-previous-area[?action=]
///     kiritori://capture-scrolling[?action=]                            範囲を選び、スクロールしながら撮る
///     kiritori://capture-text
///     kiritori://open-annotate[?filepath=]
///     kiritori://open-from-clipboard
///     kiritori://pin[?filepath=]
///     kiritori://add-quick-access-overlay?filepath=
///     kiritori://open-history
///     kiritori://restore-recently-closed
///     kiritori://open-settings
///     kiritori://cancel
///
/// action は copy / save / annotate / pin。display は 1 が主画面、2 以降は並び順。
@MainActor
enum URLCommands {
    /// 検証用の置き場所（`KIRITORI_DATA_ROOT`）で動いているか。`debug-…` の命令はこのときだけ受ける。
    static var isVerifying: Bool {
        ProcessInfo.processInfo.environment["KIRITORI_DATA_ROOT"]?.isEmpty == false
    }

    static func handle(_ url: URL) {
        let command = url.host ?? ""
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value
        }
        let action = query["action"].flatMap(PostCaptureAction.init(rawValue:))
        let displayID: CGDirectDisplayID? = query["display"].flatMap { Int($0) }.flatMap { index in
            let screens = NSScreen.screens
            return (1...screens.count).contains(index) ? screens[index - 1].displayID : nil
        }
        let file = query["filepath"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }

        switch command {
        case "capture-area":
            if let x = query["x"].flatMap(Double.init), let y = query["y"].flatMap(Double.init),
                let w = query["width"].flatMap(Double.init), let h = query["height"].flatMap(Double.init)
            {
                CaptureCoordinator.shared.captureRect(
                    displayID: displayID, rect: CGRect(x: x, y: y, width: w, height: h),
                    purpose: .screenshot(action))
            } else {
                CaptureCoordinator.shared.captureInteractive(.area, purpose: .screenshot(action))
            }
        case "capture-window":
            CaptureCoordinator.shared.captureInteractive(.window, purpose: .screenshot(action))
        case "capture-fullscreen":
            CaptureCoordinator.shared.captureFullscreen(displayID: displayID, action: action)
        case "capture-previous-area":
            CaptureCoordinator.shared.capturePreviousArea(action: action)
        case "capture-scrolling":
            CaptureCoordinator.shared.captureScrolling(action: action)
        case "capture-text":
            CaptureCoordinator.shared.captureInteractive(.area, purpose: .text)
        case "open-annotate":
            // id を渡すと、ライブラリのその件を開く。
            if let id = query["id"] {
                if Library.shared.item(id) != nil {
                    EditorController.shared.open(itemID: id)
                } else {
                    Toast.show("その画像は見つかりません", symbol: "exclamationmark.triangle.fill")
                }
            } else {
                openAnnotate(fileURL: file)
            }
        case "open-from-clipboard":
            openFromClipboard()
        case "pin":
            pin(fileURL: file)
        case "add-quick-access-overlay":
            if let file, let item = importImage(at: file) {
                QuickAccessController.shared.present(itemID: item.id)
            }
        case "open-history":
            HistoryController.shared.show()
        case "restore-recently-closed":
            QuickAccessController.shared.restoreRecentlyClosed()
        case "open-settings":
            SettingsController.shared.show()
        case "debug-edit":
            // 検証用。開いているエディタに、マウスで描いたのと同じ経路で四角を 1 つ足す（保存はしない）。
            guard Self.isVerifying else { return }
            EditorController.shared.debugDrawRectangle()
        case "debug-close":
            // 検証用。開いているエディタの窓を、閉じるボタンと同じ経路で閉じる。
            guard Self.isVerifying else { return }
            EditorController.shared.debugCloseAll()
        case "debug-quit":
            // 検証用。メニューの「終了」と同じ経路で終わる。
            guard Self.isVerifying else { return }
            NSApp.terminate(nil)
        case "debug-deliver":
            // 検証用。画面は撮らず、合成した画像を「撮ったもの」として後処理へ流す（速さの計測用）。
            // 本物のライブラリに合成画像を入れないよう、置き場所を別にしているときだけ受ける。
            guard Self.isVerifying else { return }
            let w = query["width"].flatMap(Int.init) ?? 1200
            let h = query["height"].flatMap(Int.init) ?? 800
            if let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            {
                ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1))
                ctx.fill(CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
                if let image = ctx.makeImage() {
                    CapturePipeline.shared.process(CaptureResult(image: image, scale: 2, kind: .area), action: action)
                }
            }
        case "cancel":
            CaptureCoordinator.shared.cancel()
        default:
            NSLog("Kiritori: 知らない命令: \(command)")
        }
    }

    /// 画像ファイルをライブラリへ取り込む。
    static func importImage(at url: URL) -> ShotRecord? {
        guard let image = ImageCodec.load(url) else {
            Toast.show("画像を開けませんでした", symbol: "exclamationmark.triangle.fill")
            return nil
        }
        return Library.shared.add(CaptureResult(image: image, scale: 1, kind: .imported))
    }

    /// 画像ファイルを注釈エディタで開く。`fileURL` が nil なら選ばせる。
    static func openAnnotate(fileURL: URL?) {
        guard let url = fileURL ?? chooseImage(), let item = importImage(at: url) else { return }
        EditorController.shared.open(itemID: item.id)
    }

    static func openFromClipboard() {
        guard let image = Clipboard.image() else {
            Toast.show("クリップボードに画像がありません", symbol: "exclamationmark.circle")
            return
        }
        let scale = Double(NSScreen.main?.backingScaleFactor ?? 2)
        let item = Library.shared.add(CaptureResult(image: image, scale: scale, kind: .imported))
        EditorController.shared.open(itemID: item.id)
    }

    static func pin(fileURL: URL?) {
        guard let url = fileURL ?? chooseImage(), let item = importImage(at: url) else { return }
        PinController.shared.pin(itemID: item.id)
    }

    private static func chooseImage() -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .gif, .bmp]
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
