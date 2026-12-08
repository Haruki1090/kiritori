import CoreGraphics
import Foundation

/// 自動スクロールで 1 回に送る量（pt）の決め方。
public struct ScrollStep: Equatable {
    private static let fraction = 0.6
    private static let minimum = 40

    public private(set) var points: Int
    /// これより小さくはしない。範囲が低くて最初の量が 40pt に満たないときは、その量。
    private let floor: Int
    private var fittedToBand = false

    /// 固定の帯がまだ分からないうちは、範囲の高さから決める。
    public init(viewHeight: Double) {
        points = max(1, Int(viewHeight * Self.fraction))
        floor = min(points, Self.minimum)
    }

    /// 繋がった。帯が初めて分かったら、スクロールする部分の高さ（pt）に合わせる。
    public mutating func matched(bandHeight: Double?) {
        guard !fittedToBand, let bandHeight else { return }
        fittedToBand = true
        points = max(floor, Int(bandHeight * Self.fraction))
    }

    /// 繋がらなかった。半分にする。もう下限なら false。
    public mutating func missed() -> Bool {
        guard points > floor else { return false }
        points = max(floor, points / 2)
        return true
    }
}

/// 縦にスクロールしながら撮ったフレームを、1 枚の縦長の画像に繋ぐ。
///
/// 同じ大きさのフレームが、上から順に（下へスクロールして）来る前提。
/// 追従するヘッダ・フッタ（固定の帯）は最初に繋がった 1 組で決め、その間の行（band）だけでずれを探す。
/// 出力 = 最初のフレームの上の帯 + これまでの band の行 + 最新のフレームの下の帯。画素は縮小せずそのまま積む。
///
/// ずれの候補は、重なる全部の行が画素まで一致するものと、内容のある行のほとんどが画素まで一致するもの
/// （一部の行だけが変わる、点滅やホバーのため）。両方を合わせて、どれが正しいか決められなければ繋がない。
/// 行を平均などに縮めて「近い」ずれを推定することはしない。細部が落ちて、違うずれを選ぶ。
///
/// スレッドの安全性は持たない。呼ぶ側で 1 本の流れ（actor など）から使う。メインスレッドでは呼ばない。
public final class ScrollStitcher {
    public enum AddResult: Equatable {
        /// 最初の 1 枚。
        case first
        /// 下へ `rows` 行ぶん足した（上限に達していると 0）。
        case appended(rows: Int)
        /// 動いていない。
        case unchanged
        /// どこに繋がるか分からない（何も足さない）。
        case noMatch
    }

    /// ずれをどう決めたか。
    public enum Stage: Equatable {
        /// 採ったずれは、重なる全部の行が画素まで一致した。
        case exact
        /// 採ったずれには食い違う行がある（決められなかった場合も含む）。
        case approximate
    }

    /// 直前の `add` がずれをどう決めたか。探さなかった（最初の 1 枚・まったく同じ・大きさ違い）なら nil。
    public private(set) var lastStage: Stage?

    private let maxPixelHeight: Int

    private var width = 0
    private var height = 0
    private var colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 直前に繋がったフレーム。次のフレームはこれと比べる。
    private var previous: Frame?
    /// 固定の帯の行数。最初に繋がるまで nil。
    private var bands: (top: Int, bottom: Int)?
    /// 上の帯 + これまでの band の行（BGRA）。繋がるまでは空。
    private var body: [UInt8] = []
    private var bodyRows = 0

    /// 食い違う行があるずれを候補にする条件：内容のある行がこの数以上あり、
    /// 数える行（内容があって一致した行と、食い違う行）のうち一致する行がこの百分率以上。
    private static let minContentRows = 16
    private static let minMatchPercent = 90
    /// 固定の帯は、それぞれ高さのこの割合まで。
    private static let maxBandFraction = 0.3

    public init(maxPixelHeight: Int = 30000) {
        self.maxPixelHeight = max(1, maxPixelHeight)
    }

    /// いま `makeImage` したときの高さ。
    public var pixelHeight: Int {
        guard previous != nil else { return 0 }
        guard let bands else { return min(height, maxPixelHeight) }
        return min(bodyRows + bands.bottom, maxPixelHeight)
    }

    /// 固定の帯を除いた、スクロールする部分の高さ（px）。帯が決まる（最初に繋がる）までは nil。
    public var bandPixelHeight: Int? {
        bands.map { height - $0.top - $0.bottom }
    }

    public func add(_ image: CGImage, expectedShift: Int? = nil) -> AddResult {
        lastStage = nil
        guard let previous else {
            guard image.width > 0, image.height > 0 else { return .noMatch }
            width = image.width
            height = image.height
            if let space = image.colorSpace, space.model == .rgb, space.supportsOutput { colorSpace = space }
            guard let frame = Frame(image, colorSpace: colorSpace) else { return .noMatch }
            self.previous = frame
            return .first
        }
        guard image.width == width, image.height == height,
            let next = Frame(image, colorSpace: colorSpace)
        else { return .noMatch }
        if next.hashes == previous.hashes { return .unchanged }

        let (top, bottom) = bands ?? fixedBands(previous, next)
        let bandHeight = height - top - bottom
        let shift: Int
        let found = findShift(previous, next, top: top, bandHeight: bandHeight, expected: expectedShift)
        lastStage = found.stage
        switch found.shift {
        case .moved(let dy): shift = dy
        case .still: return .unchanged
        case .unknown: return .noMatch
        }

        let rowBytes = width * 4
        if bands == nil {
            // 上の帯と最初の band は、最初のフレームから取る。
            bands = (top, bottom)
            bodyRows = min(height - bottom, maxPixelHeight)
            body = Array(previous.pixels[0..<(bodyRows * rowBytes)])
        }
        // 上限を超える分は、繋いだ結果の末尾から切り捨てる。下の帯の分を先に空けると、
        // 余白を帯とみなしていた場合に、切れ目の先の行が末尾に混じる。
        let rows = max(0, min(shift, maxPixelHeight - bodyRows))
        if rows > 0 {
            let start = (height - bottom - shift) * rowBytes
            body.append(contentsOf: next.pixels[start..<(start + rows * rowBytes)])
            bodyRows += rows
            self.previous = next
        }
        return .appended(rows: rows)
    }

    public func makeImage() -> CGImage? {
        guard let previous else { return nil }
        let rowBytes = width * 4
        let outHeight = pixelHeight
        var data = Data(capacity: outHeight * rowBytes)
        if let bands {
            data.append(contentsOf: body[0..<(min(bodyRows, outHeight) * rowBytes)])
            // 下の帯は最新のフレームのもの。
            let rest = outHeight - min(bodyRows, outHeight)
            let start = (height - bands.bottom) * rowBytes
            data.append(contentsOf: previous.pixels[start..<(start + rest * rowBytes)])
        } else {
            data.append(contentsOf: previous.pixels[0..<(outHeight * rowBytes)])
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: outHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
            space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Frame.bitmapInfo), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: 固定の帯

    /// 同じ位置の行が上から・下から続けて一致する行数。
    private func fixedBands(_ a: Frame, _ b: Frame) -> (top: Int, bottom: Int) {
        let limit = Int(Double(height) * Self.maxBandFraction)
        var top = 0
        while top < limit, a.hashes[top] == b.hashes[top] { top += 1 }
        var bottom = 0
        while bottom < limit, a.hashes[height - 1 - bottom] == b.hashes[height - 1 - bottom] { bottom += 1 }
        return (top, bottom)
    }

    // MARK: ずれの探索

    private enum Shift {
        case moved(Int)
        case still
        case unknown
    }

    /// `prev` の band 行 [dy+i] と `next` の band 行 [i] を重ねたときの、行の合い方。
    private struct Overlap {
        let dy: Int
        /// 内容のある行（どちらかが無地でない）の数。
        let content: Int
        /// そのうち一致した数。無地の行どうしの一致は、判断の根拠にならないので数えない。
        let matched: Int
        /// 食い違う行の数。無地の行でも「このずれではない」根拠になる。
        let mismatched: Int

        /// 重なる全部の行が一致する。
        var isExact: Bool { mismatched == 0 }

        var isCandidate: Bool {
            if isExact { return content > 0 }
            return content >= ScrollStitcher.minContentRows
                && matched * 100 >= (matched + mismatched) * ScrollStitcher.minMatchPercent
        }

        /// 一致した行の割合が `other` より高い。
        func isBetter(than other: Overlap) -> Bool {
            matched * (other.matched + other.mismatched) > other.matched * (matched + mismatched)
        }
    }

    /// `prev` の band 行 [dy+i] と `next` の band 行 [i] が合う dy を探す（右端は比べない）。
    private func findShift(
        _ prev: Frame, _ next: Frame, top: Int, bandHeight: Int, expected: Int?
    ) -> (shift: Shift, stage: Stage?) {
        let minOverlap = max(16, bandHeight / 10)
        let maxShift = bandHeight - minOverlap
        guard maxShift >= 1 else { return (.unknown, nil) }
        // 探せる範囲の外の期待値は、無いものとして扱う。
        let hint = expected.flatMap { (1...maxShift).contains($0) ? $0 : nil }

        /// 行ハッシュで比べる。食い違いが多くて候補になれないと分かれば nil。
        func measure(_ dy: Int) -> Overlap? {
            let rows = bandHeight - dy
            var content = 0
            var matched = 0
            var mismatched = 0
            var i = 0
            while i < rows {
                let a = top + dy + i
                let b = top + i
                i += 1
                let hasContent = prev.hasContent[a] || next.hasContent[b]
                if hasContent { content += 1 }
                if prev.hashes[a] == next.hashes[b] {
                    if hasContent { matched += 1 }
                } else {
                    mismatched += 1
                    // 残りが全部一致しても届かない。
                    if mismatched * 100 > (matched + mismatched + rows - i) * (100 - Self.minMatchPercent) { return nil }
                }
            }
            return Overlap(dy: dy, content: content, matched: matched, mismatched: mismatched)
        }
        /// ハッシュの衝突に備えて、一致したことにした行の画素を比べる。
        func verified(_ dy: Int) -> Bool {
            let rowBytes = width * 4
            return prev.pixels.withUnsafeBytes { p in
                next.pixels.withUnsafeBytes { n in
                    (0..<(bandHeight - dy)).allSatisfy { i in
                        prev.hashes[top + dy + i] != next.hashes[top + i]
                            || memcmp(
                                p.baseAddress! + (top + dy + i) * rowBytes, n.baseAddress! + (top + i) * rowBytes,
                                prev.comparedBytes) == 0
                    }
                }
            }
        }

        let still = measure(0)
        if let still, still.isExact, verified(0) { return (.still, .exact) }
        let candidates = (1...maxShift).compactMap(measure).filter(\.isCandidate)
        if let still, still.isCandidate, candidates.allSatisfy({ !$0.isBetter(than: still) }) {
            return (verified(0) ? .still : .unknown, .approximate)
        }

        // 候補が 2 つ以上のときに採れるのは、全部の行が一致する候補で、唯一のものか送った量どおりのものだけ。
        // - 候補がすべて完全一致（周期的な内容）なら、送った量どおりのもの。
        // - 食い違いのある候補が混じるなら、そのどれよりも多くの行が一致しているときだけ。完全一致という
        //   だけで採ると、1 行が変わって正しいずれが外れたときに、別の場所の同じ短い内容を採ってしまう。
        //   混じること自体は珍しくない（余白の多いページでは、正しいずれの 1px 隣なども 9 割以上合う）。
        let chosen: Overlap?
        if candidates.count == 1 {
            chosen = candidates[0]
        } else if candidates.allSatisfy(\.isExact) {
            chosen = candidates.first { $0.dy == hint }
        } else {
            let exact = candidates.filter(\.isExact)
            let pick = exact.count == 1 ? exact[0] : exact.first { $0.dy == hint }
            chosen = pick.flatMap { pick in
                candidates.allSatisfy { $0.isExact || $0.matched < pick.matched } ? pick : nil
            }
        }
        guard let chosen, verified(chosen.dy) else { return (.unknown, .approximate) }
        return (.moved(chosen.dy), chosen.isExact ? .exact : .approximate)
    }

    // MARK: 1 枚ぶんのデータ

    private struct Frame {
        static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        /// BGRA。行は上から。
        let pixels: [UInt8]
        /// 1 行のうち、比較に使うバイト数（右端を除く）。
        let comparedBytes: Int
        /// 行ごとの完全一致の判定用（右端を除く）。
        let hashes: [UInt64]
        /// 無地でない行（右端を除いて、先頭の画素と違う画素がある）。
        let hasContent: [Bool]

        init?(_ image: CGImage, colorSpace: CGColorSpace) {
            let width = image.width
            let height = image.height
            let rowBytes = width * 4
            var pixels = [UInt8](repeating: 0, count: rowBytes * height)
            let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard
                    let ctx = CGContext(
                        data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: Self.bitmapInfo)
                else { return false }
                ctx.interpolationQuality = .none
                ctx.setBlendMode(.copy)
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }

            // 右端はオーバーレイのスクロールバーが出るので、比較に使わない。
            let margin = max(Int(Double(width) * 0.03), 24)
            let usable = width > margin ? width - margin : width

            var hashes = [UInt64](repeating: 0, count: height)
            var hasContent = [Bool](repeating: false, count: height)

            pixels.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                let end = usable * 4
                for y in 0..<height {
                    let rowStart = y * rowBytes
                    // FNV-1a を 8 バイトずつ。
                    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                    var offset = 0
                    while offset + 8 <= end {
                        hash = (hash ^ raw.loadUnaligned(fromByteOffset: rowStart + offset, as: UInt64.self))
                            &* 0x0000_0100_0000_01b3
                        offset += 8
                    }
                    while offset < end {
                        hash = (hash ^ UInt64(bytes[rowStart + offset])) &* 0x0000_0100_0000_01b3
                        offset += 1
                    }
                    hashes[y] = hash

                    let first = raw.loadUnaligned(fromByteOffset: rowStart, as: UInt32.self)
                    var x = 4
                    while x < end, raw.loadUnaligned(fromByteOffset: rowStart + x, as: UInt32.self) == first { x += 4 }
                    hasContent[y] = x < end
                }
            }

            self.pixels = pixels
            comparedBytes = usable * 4
            self.hashes = hashes
            self.hasContent = hasContent
        }
    }
}
