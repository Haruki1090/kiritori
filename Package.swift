// swift-tools-version: 6.0
import PackageDescription

// 言語モードは Swift 5（厳密な並行性検査は使わない）。UI は @MainActor 前提で書く。
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Kiritori",
    platforms: [.macOS(.v15)],
    targets: [
        // AppKit に依存しない部分（モデル・ライブラリ・注釈の描画）。swift test の対象。
        .target(name: "KiritoriCore", swiftSettings: settings),
        .executableTarget(name: "Kiritori", dependencies: ["KiritoriCore"], swiftSettings: settings),
        .testTarget(name: "KiritoriCoreTests", dependencies: ["KiritoriCore"], swiftSettings: settings),
    ]
)
