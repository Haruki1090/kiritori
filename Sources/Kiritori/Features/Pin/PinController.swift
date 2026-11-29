import AppKit
import KiritoriCore

/// 画像を最前面に浮かせて固定表示する。
@MainActor
final class PinController {
    static let shared = PinController()

    private(set) var pins: [PinWindow] = []
    private var observer: NSObjectProtocol?

    private init() {
        // 注釈を保存したら、出ている固定表示も新しい画像にする。
        observer = NotificationCenter.default.addObserver(forName: Library.imageDidChange, object: nil, queue: .main) {
            [weak self] note in
            let id = note.userInfo?["id"] as? String
            MainActor.assumeIsolated {
                guard let self, let id else { return }
                for pin in self.pins where pin.itemID == id { pin.reload() }
            }
        }
    }

    /// ライブラリの 1 件を固定表示する。画面上の大きさで、カーソルのある画面の中央に出す。
    func pin(itemID: String) {
        guard let record = Library.shared.item(itemID), let image = Library.shared.image(for: itemID) else {
            Toast.show("固定表示できませんでした", symbol: "exclamationmark.triangle.fill")
            return
        }
        let screen = NSScreen.underMouse ?? NSScreen.main
        let pin = PinWindow(record: record, image: image, screen: screen)
        pin.onClose = { [weak self] pin in self?.pins.removeAll { $0 === pin } }
        pins.append(pin)
        pin.show()
    }

    /// いま固定表示している枚数。
    var count: Int { pins.count }

    func closeAll() {
        for pin in pins { pin.close() }
        pins.removeAll()
    }

    /// クリックを下のアプリへ通す「ロック」を、全部の固定表示で解除する。
    func unlockAll() {
        for pin in pins { pin.setLocked(false) }
    }
}
