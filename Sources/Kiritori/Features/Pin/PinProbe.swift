import AppKit
import KiritoriCore

/// `pin-snapshot` の中身。固定表示の「通常」と「ロック中」を 1 枚の PNG に書く（ダークは -dark.png）。
enum PinProbe {
    @MainActor
    static func snapshot(_ args: [String]) async throws {
        guard args.count >= 2 else { throw ProbeError("usage: pin-snapshot <出力.png>") }
        let out = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        let item = try await ProbeImages.addToLibrary(width: 800, height: 500, scale: 2, title: "固定表示", palette: 0)
        let cell = NSSize(width: 460, height: 330)

        for dark in [false, true] {
            let url = dark ? out.darkVariant : out
            try ProbeCanvas.render(dark: dark, size: NSSize(width: cell.width * 2, height: cell.height + 30), to: url) { canvas in
                canvas.addColumnTitle("通常", x: 0, width: cell.width, y: cell.height + 6)
                canvas.addColumnTitle("ロック中", x: cell.width, width: cell.width, y: cell.height + 6)
                for (column, locked) in [(0, false), (1, true)] {
                    guard let image = Library.shared.image(for: item.id) else { continue }
                    let size = item.pointSize
                    let view = PinContentView(image: image, size: size)
                    view.setLocked(locked)
                    let frame = NSRect(
                        x: CGFloat(column) * cell.width + (cell.width - size.width) / 2, y: (cell.height - size.height) / 2,
                        width: size.width, height: size.height)
                    canvas.addCard(view, frame: frame, cornerRadius: PinContentView.cornerRadius)
                }
            }
            print("wrote \(url.path)")
        }
    }
}
