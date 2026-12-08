import AppKit
import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Quartz の全画面座標（主画面の左上が原点、下向きが正、単位は pt）での枠。
    var cgFrame: CGRect { CGDisplayBounds(displayID) }

    static func withDisplayID(_ id: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == id }
    }

    /// マウスカーソルがある画面。
    static var underMouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main
    }
}

enum CaptureError: LocalizedError {
    case noPermission
    case displayNotFound
    case windowNotFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noPermission: return "画面収録の許可がありません"
        case .displayNotFound: return "撮影する画面が見つかりません"
        case .windowNotFound: return "撮影するウィンドウが見つかりません"
        case .failed(let message): return "撮影に失敗しました: \(message)"
        }
    }
}

/// ScreenCaptureKit での撮影。
///
/// 速さのために、画面の一覧（SCDisplay）を起動時に取って持っておく。
/// ショートカットを押してから撮るまでに SCShareableContent の問い合わせを挟まない。
final class ScreenCapturer {
    static let shared = ScreenCapturer()

    private let lock = NSLock()
    private var displays: [CGDirectDisplayID: SCDisplay] = [:]
    private var observer: NSObjectProtocol?

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// 許可のダイアログを出す（初回だけシステムが表示する）。
    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// 起動時に呼ぶ。画面の一覧を先に取り、構成が変わったら取り直す。
    func prewarm() {
        Task {
            try? await self.refreshDisplays()
            // 最初の 1 枚だけ数百 ms かかるので、起動時に捨てる 1 枚を撮って済ませておく。
            if let screen = NSScreen.main { _ = try? await self.captureDisplay(screen) }
        }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { try? await self?.refreshDisplays() }
            }
        }
    }

    @discardableResult
    func refreshDisplays() async throws -> [CGDirectDisplayID: SCDisplay] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let map = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })
        lock.withLock { displays = map }
        return map
    }

    private func scDisplay(_ id: CGDirectDisplayID) async throws -> SCDisplay {
        if let cached = lock.withLock({ displays[id] }) { return cached }
        let fresh = try await refreshDisplays()
        guard let display = fresh[id] else { throw CaptureError.displayNotFound }
        return display
    }

    // MARK: 撮影に写さない自分の窓

    private let excluded = NSHashTable<NSWindow>.weakObjects()

    /// この窓を撮影に写さない（撮影後のサムネイルなど）。窓を作ったときに 1 回呼ぶ。
    @MainActor
    func excludeFromCapture(_ window: NSWindow) {
        excluded.add(window)
    }

    /// いま画面に出ている「写さない窓」を ScreenCaptureKit の窓として引く。無ければ問い合わせない。
    private func excludedWindows() async -> [SCWindow] {
        let ids: Set<CGWindowID> = await MainActor.run {
            Set(excluded.allObjects.filter(\.isVisible).map { CGWindowID($0.windowNumber) })
        }
        guard !ids.isEmpty, let content = try? await SCShareableContent.currentProcess else { return [] }
        return content.windows.filter { ids.contains($0.windowID) }
    }

    /// 画面 1 枚をピクセル等倍で撮る。
    func captureDisplay(_ screen: NSScreen, showsCursor: Bool = false) async throws -> CGImage {
        let display = try await scDisplay(screen.displayID)
        let filter = SCContentFilter(display: display, excludingWindows: await excludedWindows())
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.width = Int((screen.frame.width * scale).rounded())
        config.height = Int((screen.frame.height * scale).rounded())
        config.showsCursor = showsCursor
        config.captureResolution = .best
        config.scalesToFit = false
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            // 持っていた SCDisplay が古い場合に備えて、取り直して 1 回だけやり直す。
            lock.withLock { displays.removeAll() }
            let fresh = try await scDisplay(screen.displayID)
            let retryFilter = SCContentFilter(display: fresh, excludingWindows: [])
            return try await SCScreenshotManager.captureImage(contentFilter: retryFilter, configuration: config)
        }
    }

    /// 画面の一部だけをピクセル等倍で撮る。`rect` はその画面の左上を原点にした pt。
    func captureRegion(_ screen: NSScreen, rect: CGRect) async throws -> CGImage {
        let display = try await scDisplay(screen.displayID)
        let excluding = await excludedWindows()
        let filter = SCContentFilter(display: display, excludingWindows: excluding)
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.sourceRect = rect
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.scalesToFit = false
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            // 持っていた SCDisplay が古い場合に備えて、取り直して 1 回だけやり直す。
            lock.withLock { displays.removeAll() }
            let fresh = try await scDisplay(screen.displayID)
            // 操作パネルが範囲に重なることがあるので、やり直しでも写さない窓は外す。
            let retryFilter = SCContentFilter(display: fresh, excludingWindows: excluding)
            return try await SCScreenshotManager.captureImage(contentFilter: retryFilter, configuration: config)
        }
    }

    /// 全部の画面を同時に撮る。
    func captureAllDisplays() async throws -> [(screen: NSScreen, image: CGImage)] {
        let screens = NSScreen.screens
        return try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (index, screen) in screens.enumerated() {
                group.addTask { (index, try await self.captureDisplay(screen)) }
            }
            var images: [Int: CGImage] = [:]
            for try await (index, image) in group { images[index] = image }
            return screens.enumerated().compactMap { index, screen in
                images[index].map { (screen, $0) }
            }
        }
    }

    /// ウィンドウ 1 枚だけを、後ろを透明にして撮る。`shadow` が true なら影も含める。
    func captureWindow(_ windowID: CGWindowID, shadow: Bool) async throws -> (image: CGImage, scale: CGFloat) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        // 影つきのときは、影のぶんだけ広い枠を用意する。枠が窓と同じ大きさのままだと、
        // 影を収めるために窓のほうが縮められてしまう。余った透明な縁は後で切り落とす。
        let margin: CGFloat = shadow ? Self.shadowMargin : 0
        config.width = Int(((filter.contentRect.width + margin * 2) * scale).rounded())
        config.height = Int(((filter.contentRect.height + margin * 2) * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.scalesToFit = false
        config.ignoreShadowsSingleWindow = !shadow
        config.shouldBeOpaque = false
        config.backgroundColor = .clear
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (shadow ? (Self.trimTransparent(image) ?? image) : image, scale)
    }

    /// 影のために取っておく余白（pt）。
    static let shadowMargin: CGFloat = 100

    /// 完全に透明な縁を切り落とす。
    static func trimTransparent(_ image: CGImage) -> CGImage? {
        let w = image.width
        let h = image.height
        guard
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
            let data = { ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return ctx.data }()
        else { return nil }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = p + y * w
            var first = -1, last = -1
            for x in 0..<w where row[x] != 0 {
                if first < 0 { first = x }
                last = x
            }
            if first >= 0 {
                minX = min(minX, first)
                maxX = max(maxX, last)
                minY = min(minY, y)
                maxY = y
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // ビットマップの行は上から並ぶので、そのまま左上原点の矩形として切り抜ける。
        return image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }
}
