// アプリのアイコンを描いて Resources/AppIcon.icns を作る。
//   swift scripts/make-icon.swift
// 図柄：角の切り取り線（ファインダー）と、中央のモザイクのマス目。
import AppKit

func drawIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    // 角丸の土台（周囲に余白を残す macOS の形）
    let inset = s * 0.1
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.20, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        CGColor(red: 0.16, green: 0.20, blue: 0.36, alpha: 1), CGColor(red: 0.07, green: 0.09, blue: 0.16, alpha: 1),
    ]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])
    ctx.restoreGState()

    // 中央のモザイク（4×4 のマス目。色と明るさを変える）
    let grid = body.insetBy(dx: body.width * 0.27, dy: body.height * 0.27)
    let cell = grid.width / 4
    let shades: [[CGFloat]] = [
        [0.95, 0.55, 0.75, 0.40], [0.50, 0.85, 0.35, 0.70], [0.70, 0.30, 0.90, 0.55], [0.35, 0.65, 0.50, 0.80],
    ]
    for row in 0..<4 {
        for col in 0..<4 {
            let v = shades[row][col]
            ctx.setFillColor(CGColor(red: 0.25 + 0.20 * v, green: 0.55 + 0.35 * v, blue: 0.95, alpha: 0.35 + 0.65 * v))
            let r = CGRect(x: grid.minX + CGFloat(col) * cell, y: grid.minY + CGFloat(row) * cell, width: cell, height: cell)
            ctx.fill(r.insetBy(dx: cell * 0.06, dy: cell * 0.06))
        }
    }

    // 四隅の切り取り線
    let frame = body.insetBy(dx: body.width * 0.16, dy: body.height * 0.16)
    let arm = frame.width * 0.2
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.96))
    ctx.setLineWidth(s * 0.034)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for (cx, cy, dx, dy) in [
        (frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1.0, 1.0),
        (frame.minX, frame.maxY, 1.0, -1.0), (frame.maxX, frame.maxY, -1.0, -1.0),
    ] {
        ctx.move(to: CGPoint(x: cx + arm * dx, y: cy))
        ctx.addLine(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: cx, y: cy + arm * dy))
        ctx.strokePath()
    }

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try drawIcon(size: points * scale).write(to: iconset.appendingPathComponent(name))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try task.run()
task.waitUntilExit()
print("wrote Resources/AppIcon.icns (exit \(task.terminationStatus))")
