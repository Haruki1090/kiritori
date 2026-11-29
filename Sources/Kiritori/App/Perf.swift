import Foundation

/// 速さの記録。`~/Library/Logs/Kiritori/perf.log` に 1 行ずつ足す。
enum Perf {
    static func now() -> Double { CFAbsoluteTimeGetCurrent() }

    static func log(_ label: String, _ values: [(String, Double)]) {
        let parts = values.map { "\($0.0)=\(String(format: "%.1f", $0.1 * 1000))ms" }.joined(separator: " ")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(label) \(parts)\n"
        FileHandle.standardError.write(Data(line.utf8))
        queue.async {
            let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Logs/Kiritori", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("perf.log")
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }

    private static let queue = DispatchQueue(label: "kiritori.perf", qos: .utility)
}
