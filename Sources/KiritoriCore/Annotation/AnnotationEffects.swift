import Accelerate
import CoreGraphics
import Foundation

/// 効果（モザイク・ぼかし）の対象範囲。原本のピクセル格子に丸めて、原本の範囲に切り詰めたもの。
struct PixelRect: Hashable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// 端をいちばん近いピクセル境界に丸め、原本の範囲に切り詰める。空なら nil。
    static func clamped(_ rect: CGRect, width: Int, height: Int) -> PixelRect? {
        let r = rect.standardized
        guard r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite else { return nil }
        func clamp(_ v: Double, _ upper: Int) -> Int { Int(min(max(v.rounded(), 0), Double(upper))) }
        let x0 = clamp(r.minX, width)
        let x1 = clamp(r.maxX, width)
        let y0 = clamp(r.minY, height)
        let y1 = clamp(r.maxY, height)
        guard x1 > x0, y1 > y0 else { return nil }
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// モザイク・ぼかしの計算結果を持っておく入れ物。
/// 同じ原本・同じ矩形・同じ強さなら作り直さない（ドラッグ中に毎フレーム計算しないため）。
/// 合計が `byteLimit` を超えたら、使われていない古いものから捨てる。
public final class EffectCache: @unchecked Sendable {
    struct Key: Hashable {
        var kind: UInt8  // 0 = pixelate, 1 = blur
        var region: PixelRect
        var parameter: UInt64
    }

    private struct Entry {
        var image: CGImage
        var bytes: Int
        var lastUsed: UInt64
    }

    private let lock = NSLock()
    private var baseImage: CGImage?
    private var entries: [Key: Entry] = [:]
    private var totalBytes = 0
    private var tick: UInt64 = 0
    private let byteLimit: Int
    private(set) var hits = 0
    private(set) var misses = 0

    public init(byteLimit: Int = 256 * 1024 * 1024) {
        self.byteLimit = byteLimit
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        totalBytes = 0
        baseImage = nil
    }

    /// 持っている結果の数。
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    func image(for key: Key, base: CGImage, compute: () -> CGImage?) -> CGImage? {
        lock.lock()
        // 原本が替わったら全部捨てる。
        if let held = baseImage, held !== base {
            entries.removeAll()
            totalBytes = 0
        }
        baseImage = base
        tick += 1
        if var entry = entries[key] {
            entry.lastUsed = tick
            entries[key] = entry
            hits += 1
            lock.unlock()
            return entry.image
        }
        misses += 1
        lock.unlock()

        guard let image = compute() else { return nil }

        lock.lock()
        defer { lock.unlock() }
        // 計算している間に原本が替わっていたら、結果は持たずに返すだけにする。
        guard baseImage === base else { return image }
        tick += 1
        let bytes = image.bytesPerRow * image.height
        if let old = entries[key] { totalBytes -= old.bytes }
        entries[key] = Entry(image: image, bytes: bytes, lastUsed: tick)
        totalBytes += bytes
        while totalBytes > byteLimit, entries.count > 1 {
            guard let oldest = entries.filter({ $0.key != key }).min(by: { $0.value.lastUsed < $1.value.lastUsed })
            else { break }
            totalBytes -= oldest.value.bytes
            entries[oldest.key] = nil
        }
        return image
    }
}

/// モザイク・ぼかしの計算。入力は原本だけ（他の注釈は混ぜない）。
enum AnnotationEffects {
    static func makeContext(width: Int, height: Int, space: CGColorSpace) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// 出力用の色空間。原本が RGB ならそれに合わせ、作れなければ sRGB。
    static func workingSpace(for base: CGImage) -> CGColorSpace {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let space = base.colorSpace, space.model == .rgb else { return srgb }
        if makeContext(width: 1, height: 1, space: space) != nil { return space }
        return srgb
    }

    /// 原本のその範囲を、不透明（白の上に重ねた）の画素として取り出す。
    private static func extract(base: CGImage, region: PixelRect, space: CGColorSpace) -> CGContext? {
        guard let cropped = base.cropping(to: region.cgRect),
            let ctx = makeContext(width: region.width, height: region.height, space: space)
        else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: region.width, height: region.height))
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: region.width, height: region.height))
        return ctx
    }

    /// モザイク。範囲の左上を起点に blockSize の格子に分け、各ブロックを平均色 1 色で塗る。
    static func pixelate(base: CGImage, region: PixelRect, blockSize: Int, space: CGColorSpace) -> CGImage? {
        guard let ctx = extract(base: base, region: region, space: space), let data = ctx.data else { return nil }
        let p = data.assumingMemoryBound(to: UInt8.self)
        let rowBytes = ctx.bytesPerRow
        let w = region.width
        let h = region.height
        let b = max(blockSize, 2)
        for by in stride(from: 0, to: h, by: b) {
            let bh = min(b, h - by)
            for bx in stride(from: 0, to: w, by: b) {
                let bw = min(b, w - bx)
                var sr = 0
                var sg = 0
                var sb = 0
                for y in by..<(by + bh) {
                    var q = p + y * rowBytes + bx * 4
                    for _ in 0..<bw {
                        sr += Int(q[0])
                        sg += Int(q[1])
                        sb += Int(q[2])
                        q += 4
                    }
                }
                let n = bw * bh
                let r = UInt8((sr + n / 2) / n)
                let g = UInt8((sg + n / 2) / n)
                let bl = UInt8((sb + n / 2) / n)
                for y in by..<(by + bh) {
                    var q = p + y * rowBytes + bx * 4
                    for _ in 0..<bw {
                        q[0] = r
                        q[1] = g
                        q[2] = bl
                        q[3] = 255
                        q += 4
                    }
                }
            }
        }
        return ctx.makeImage()
    }

    /// 3 回の箱ぼかしでガウスぼかし（標準偏差 sigma）に近づけるときの箱の幅。
    static func boxWidths(sigma: Double, passes n: Int = 3) -> [Int] {
        let ideal = (12 * sigma * sigma / Double(n) + 1).squareRoot()
        var lower = Int(ideal.rounded(.down))
        if lower % 2 == 0 { lower -= 1 }
        lower = max(lower, 1)
        let upper = lower + 2
        let m =
            ((12 * sigma * sigma - Double(n * lower * lower) - Double(4 * n * lower) - Double(3 * n))
            / Double(-4 * lower - 4)).rounded()
        return (0..<n).map { Double($0) < m ? lower : upper }
    }

    /// ぼかし。範囲の中の画素だけから計算し、端は外側の画素を延ばして扱う（縁が半透明にならない）。
    static func blur(base: CGImage, region: PixelRect, radius: Double, space: CGColorSpace) -> CGImage? {
        guard let source = extract(base: base, region: region, space: space) else { return nil }
        guard radius > 0.3 else { return source.makeImage() }
        guard let scratch = makeContext(width: region.width, height: region.height, space: space),
            let sourceData = source.data, let scratchData = scratch.data
        else { return nil }

        var a = vImage_Buffer(
            data: sourceData, height: vImagePixelCount(region.height), width: vImagePixelCount(region.width),
            rowBytes: source.bytesPerRow)
        var b = vImage_Buffer(
            data: scratchData, height: vImagePixelCount(region.height), width: vImagePixelCount(region.width),
            rowBytes: scratch.bytesPerRow)

        /// 箱の幅は奇数で、画像の大きさの 2 倍を超えない値にそろえる。
        func odd(_ v: Int, limit: Int) -> UInt32 {
            var k = min(v, max(1, 2 * limit - 1))
            if k % 2 == 0 { k -= 1 }
            return UInt32(max(k, 1))
        }
        var current = 0  // 0: 結果は a、1: 結果は b
        for width in boxWidths(sigma: radius) {
            let kw = odd(width, limit: region.width)
            let kh = odd(width, limit: region.height)
            let error: vImage_Error
            if current == 0 {
                error = vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, kh, kw, nil, vImage_Flags(kvImageEdgeExtend))
            } else {
                error = vImageBoxConvolve_ARGB8888(&b, &a, nil, 0, 0, kh, kw, nil, vImage_Flags(kvImageEdgeExtend))
            }
            guard error == kvImageNoError else { return nil }
            current ^= 1
        }
        let result = current == 0 ? source : scratch
        // 全画素を不透明にそろえる（箱ぼかしでアルファが 254 になることを避ける）。
        if let data = result.data {
            let p = data.assumingMemoryBound(to: UInt8.self)
            for y in 0..<region.height {
                var q = p + y * result.bytesPerRow + 3
                for _ in 0..<region.width {
                    q.pointee = 255
                    q += 4
                }
            }
        }
        return result.makeImage()
    }
}
