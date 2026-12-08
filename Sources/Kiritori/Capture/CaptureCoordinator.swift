import AppKit
import KiritoriCore

/// 撮ったあとに何をするか。nil なら設定に従う。URL スキームの `action` と同じ名前。
enum PostCaptureAction: String {
    case copy
    case save
    case annotate
    case pin
}

/// 撮る目的。
enum CapturePurpose {
    case screenshot(PostCaptureAction?)
    /// 選んだ範囲の文字を読んでクリップボードへ入れる。
    case text
    /// 選んだ範囲をスクロールしながら撮り、縦に長い 1 枚にする。
    case scrolling(PostCaptureAction?)
}

/// 撮影の進行役。ショートカット・メニュー・URL スキームのどこから来ても、ここを通る。
@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    private var session: SelectionSession?
    private var starting = false
    private var scrolling: ScrollingCaptureSession?

    // MARK: 入口

    /// 範囲かウィンドウを選んで撮る。選択中にもう一度呼ぶと取り消す。
    func captureInteractive(_ mode: SelectionMode, purpose: CapturePurpose = .screenshot(nil)) {
        if let session {
            session.cancel()
            return
        }
        // スクロールキャプチャの間は、範囲選択の幕を出さない（撮っている絵に写り込む）。
        guard scrolling == nil else {
            NSSound.beep()
            return
        }
        guard !starting, ensurePermission() else { return }
        starting = true
        let t0 = Perf.now()
        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName
        // ウィンドウの一覧は、自分のパネルを出す前に取る。
        let windows = WindowList.onScreen()
        Task { @MainActor in
            defer { starting = false }
            do {
                let shots = try await ScreenCapturer.shared.captureAllDisplays()
                let t1 = Perf.now()
                let frozen = shots.map { FrozenScreen(screen: $0.screen, image: $0.image) }
                let hint: String
                switch purpose {
                case .text:
                    hint = "文字を読み取る範囲をドラッグ　·　Esc でやめる"
                case .scrolling:
                    hint = "スクロールして撮る範囲をドラッグ　·　Esc でやめる"
                case .screenshot:
                    hint = "ドラッグで範囲を選ぶ　·　Space でウィンドウ　·　F で全画面　·　Esc でやめる"
                }
                let session = SelectionSession(frozen: frozen, mode: mode, windows: windows, hint: hint) {
                    [weak self] outcome in
                    self?.session = nil
                    self?.handle(outcome, purpose: purpose, frontApp: frontApp)
                }
                self.session = session
                session.start()
                Perf.log("overlay", [("capture", t1 - t0), ("total", Perf.now() - t0)])
            } catch {
                report(error)
            }
        }
    }

    /// 範囲を選んで、スクロールしながら撮る。撮っている間にもう一度呼ぶと、そこまでで仕上げる。
    func captureScrolling(action: PostCaptureAction? = nil) {
        if let scrolling {
            scrolling.finish()
            return
        }
        captureInteractive(.area, purpose: .scrolling(action))
    }

    /// カーソルのある画面（または指定の画面）をそのまま撮る。
    func captureFullscreen(displayID: CGDirectDisplayID? = nil, action: PostCaptureAction? = nil) {
        guard ensurePermission() else { return }
        guard let screen = displayID.flatMap(NSScreen.withDisplayID) ?? NSScreen.underMouse else { return }
        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName
        Task { @MainActor in
            do {
                let image = try await ScreenCapturer.shared.captureDisplay(screen)
                let scale = Double(image.width) / Double(screen.frame.width)
                deliver(
                    CaptureResult(image: image, scale: scale, kind: .fullscreen, appName: frontApp),
                    purpose: .screenshot(action))
            } catch {
                report(error)
            }
        }
    }

    /// 前回と同じ範囲を、選び直さずに撮る。
    func capturePreviousArea(action: PostCaptureAction? = nil) {
        guard let last = Preferences.lastArea else {
            Toast.show("前回の範囲がまだありません", symbol: "exclamationmark.circle")
            return
        }
        captureRect(displayID: last.displayID, rect: last.rect, purpose: .screenshot(action))
    }

    /// 画面の左上を原点にした pt の矩形を、選択なしで撮る。
    func captureRect(displayID: CGDirectDisplayID?, rect: CGRect, purpose: CapturePurpose) {
        guard ensurePermission() else { return }
        let screen: NSScreen
        if let displayID {
            // 画面を指定されたのに見つからないとき（外したディスプレイなど）は、別の画面を黙って撮らない。
            guard let found = NSScreen.withDisplayID(displayID) else {
                Toast.show("その画面が見つかりません。範囲を選び直してください", symbol: "exclamationmark.circle", seconds: 3)
                return
            }
            screen = found
        } else {
            guard let main = NSScreen.main else { return }
            screen = main
        }
        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName
        Task { @MainActor in
            do {
                let image = try await ScreenCapturer.shared.captureDisplay(screen)
                let frozen = FrozenScreen(screen: screen, image: image)
                guard let cropped = Self.crop(frozen, rect) else { return }
                Preferences.lastArea = (screen.displayID, rect)
                deliver(
                    CaptureResult(image: cropped, scale: Double(frozen.scale), kind: .area, appName: frontApp),
                    purpose: purpose)
            } catch {
                report(error)
            }
        }
    }

    /// 進行中の範囲選択・スクロールキャプチャを取り消す。
    func cancel() {
        session?.cancel()
        scrolling?.cancel()
    }

    // MARK: 選択のあと

    private func handle(_ outcome: SelectionOutcome, purpose: CapturePurpose, frontApp: String?) {
        if case .scrolling(let action) = purpose {
            startScrolling(outcome, action: action, frontApp: frontApp)
            return
        }
        switch outcome {
        case .cancelled:
            break
        case .area(let frozen, let rect):
            guard let image = Self.crop(frozen, rect) else { return }
            Preferences.lastArea = (frozen.screen.displayID, rect)
            deliver(
                CaptureResult(image: image, scale: Double(frozen.scale), kind: .area, appName: frontApp),
                purpose: purpose)
        case .fullscreen(let frozen):
            deliver(
                CaptureResult(image: frozen.image, scale: Double(frozen.scale), kind: .fullscreen, appName: frontApp),
                purpose: purpose)
        case .window(let info, let frozen):
            Task { @MainActor in
                do {
                    // ウィンドウだけを、後ろを透明にして撮り直す（重なった別のウィンドウが写らない）。
                    let shot = try await ScreenCapturer.shared.captureWindow(info.id, shadow: Preferences.windowShadow)
                    deliver(
                        CaptureResult(
                            image: shot.image, scale: Double(shot.scale), kind: .window,
                            appName: info.appName, windowTitle: info.title),
                        purpose: purpose)
                } catch {
                    // 撮り直せなければ、止めた画面から枠の形に切り抜く。
                    let origin = frozen.screen.cgFrame.origin
                    let local = info.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                    guard let image = Self.crop(frozen, local) else { return }
                    deliver(
                        CaptureResult(
                            image: image, scale: Double(frozen.scale), kind: .window,
                            appName: info.appName, windowTitle: info.title),
                        purpose: purpose)
                }
            }
        }
    }

    /// 選ばれた範囲で、スクロールキャプチャを始める。「前回の範囲」は書き換えない。
    private func startScrolling(_ outcome: SelectionOutcome, action: PostCaptureAction?, frontApp: String?) {
        let screen: NSScreen
        let rect: CGRect
        switch outcome {
        case .cancelled:
            return
        case .area(let frozen, let selected):
            screen = frozen.screen
            rect = selected
        case .fullscreen(let frozen):
            screen = frozen.screen
            rect = CGRect(origin: .zero, size: frozen.screen.frame.size)
        case .window(let info, let frozen):
            screen = frozen.screen
            let origin = frozen.screen.cgFrame.origin
            rect = info.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        let session = ScrollingCaptureSession(screen: screen, rect: rect, action: action)
        scrolling = session
        session.start { [weak self] outcome in
            guard let self else { return }
            self.scrolling = nil
            switch outcome {
            case .cancelled:
                break
            case .finished(let image, let scale, let action, let stoppedEarly):
                self.deliver(
                    CaptureResult(image: image, scale: scale, kind: .scrolling, appName: frontApp),
                    purpose: .scrolling(action))
                // 通知は 1 つしか出ない。先に出すと「コピーしました」に置き換わるので、渡したあとに出す。
                if stoppedEarly {
                    Toast.show("途中から繋げられなかったので、そこまでで止めました", symbol: "exclamationmark.triangle.fill", seconds: 3)
                }
            case .failed(let error):
                self.report(error)
            }
        }
    }

    private func deliver(_ result: CaptureResult, purpose: CapturePurpose) {
        switch purpose {
        case .screenshot(let action), .scrolling(let action):
            CapturePipeline.shared.process(result, action: action)
        case .text:
            Task { @MainActor in
                let text = await OCRService.recognize(result.image)
                if text.isEmpty {
                    Toast.show("文字が見つかりませんでした", symbol: "text.magnifyingglass")
                } else {
                    Clipboard.copy(text: text)
                    Toast.show("\(text.count) 文字をコピーしました", symbol: "doc.on.clipboard.fill")
                }
            }
        }
    }

    /// 止めた画面から、左上原点の pt の矩形を切り抜く。元の大きな画像を抱えないよう描き直して返す。
    static func crop(_ frozen: FrozenScreen, _ rect: CGRect) -> CGImage? {
        let s = frozen.scale
        let full = CGRect(x: 0, y: 0, width: frozen.image.width, height: frozen.image.height)
        let pixelRect = CGRect(
            x: (rect.minX * s).rounded(), y: (rect.minY * s).rounded(),
            width: (rect.width * s).rounded(), height: (rect.height * s).rounded()
        ).intersection(full)
        guard pixelRect.width >= 1, pixelRect.height >= 1,
            let cropped = frozen.image.cropping(to: pixelRect)
        else { return nil }
        let space = cropped.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let ctx = CGContext(
                data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return cropped }
        ctx.interpolationQuality = .none
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return ctx.makeImage() ?? cropped
    }

    // MARK: 許可とエラー

    private func ensurePermission() -> Bool {
        if ScreenCapturer.hasPermission { return true }
        ScreenCapturer.requestPermission()
        PermissionGuide.show()
        return false
    }

    private func report(_ error: Error) {
        NSLog("Kiritori: 撮影に失敗: \(error)")
        if !ScreenCapturer.hasPermission {
            PermissionGuide.show()
        } else {
            Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 3)
        }
    }
}

/// 画面収録の許可が無いときの案内。
@MainActor
enum PermissionGuide {
    private static var showing = false

    static func show() {
        guard !showing else { return }
        showing = true
        defer { showing = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText =
            "システム設定の「プライバシーとセキュリティ › 画面収録とシステムオーディオ録音」で Kiritori を許可してください。許可したあと、Kiritori を開き直すと撮れるようになります。"
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "Kiritori を開き直す")
        alert.addButton(withTitle: "あとで")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
