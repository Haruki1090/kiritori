import AppKit

/// 設定の各タブを PNG に書く（画面には出さない・値は変えない）。
@MainActor
enum SettingsSnapshots {
    static func write(prefix: String) async throws {
        let base = URL(fileURLWithPath: prefix)
        try FileManager.default.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
        for dark in [false, true] {
            HistoryProbe.setAppearance(dark: dark)
            for tab in SettingsTab.allCases {
                let model = SettingsModel()
                model.tab = tab
                let window = SettingsController.makeWindow(model: model)
                window.appearance = NSApp.appearance
                let size = NSSize(width: SettingsTab.contentWidth, height: tab.contentHeight)
                window.setContentSize(size)
                window.contentViewController?.view.frame = NSRect(origin: .zero, size: size)
                try await Task.sleep(nanoseconds: 350_000_000)
                let out = URL(fileURLWithPath: "\(prefix)-\(tab.rawValue)\(dark ? "-dark" : "").png")
                guard let view = window.contentView, Snapshot.write(view, to: out) else {
                    throw HistoryProbe.ProbeError(description: "snapshot failed: \(out.path)")
                }
                print("wrote \(out.path)")
            }
        }
        HistoryProbe.setAppearance(dark: false)
    }
}
