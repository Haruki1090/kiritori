import AppKit

// `Kiritori --probe …` は画面を出さずに撮影だけを試す（検証用）。それ以外は通常の起動。
MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    let app = NSApplication.shared

    if let index = arguments.firstIndex(of: "--probe") {
        Probe.run(Array(arguments[(index + 1)...]))
        app.setActivationPolicy(.prohibited)
        app.run()
    } else {
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
