import AppKit

/// 画面上のウィンドウ 1 枚。
struct WindowInfo {
    let id: CGWindowID
    /// Quartz の全画面座標（主画面の左上が原点、pt）。
    let frame: CGRect
    let appName: String?
    let title: String?
    let pid: pid_t
}

enum WindowList {
    /// いま見えている通常のウィンドウを、手前から順に返す。自分のウィンドウは除く。
    static func onScreen() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var result: [WindowInfo] = []
        for entry in raw {
            guard
                let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                let number = entry[kCGWindowNumber as String] as? UInt32,
                let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01, bounds.width >= 60, bounds.height >= 40 else { continue }
            result.append(
                WindowInfo(
                    id: number, frame: bounds,
                    appName: entry[kCGWindowOwnerName as String] as? String,
                    title: entry[kCGWindowName as String] as? String,
                    pid: pid))
        }
        return result
    }
}
