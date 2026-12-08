import CoreGraphics
import Foundation
import Testing

@testable import KiritoriCore

/// 正解の縦長画像を作り、そこから窓を切り出してフレームにして、繋いだ結果が正解と一致するかを見る。
@Suite struct ScrollStitcherTests {
    private static let width = 640
    private static let frameHeight = 800
    /// 比較に使わない右端（640px では max(3%, 24) = 24）。
    private static let margin = 24

    /// 文字に似た模様：白地に、行ごとに位置も幅も濃さも違う小さな四角を並べる（RGBA、上の行から）。
    private static func textPage(height: Int, seed: UInt64) -> [UInt8] {
        var state = seed
        func random(_ range: ClosedRange<Int>) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Int((state >> 33) % UInt64(range.count))
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var y = random(0...6)
        while y < height {
            let glyphHeight = random(10...18)
            var x = random(4...40)
            let lineEnd = random(width / 3...width - 40)
            while x < lineEnd {
                let glyphWidth = random(3...12)
                let color = [UInt8(random(0...120)), UInt8(random(0...120)), UInt8(random(0...160))]
                let top = random(0...4)
                for gy in min(y + top, height)..<min(y + glyphHeight, height) {
                    for gx in x..<min(x + glyphWidth, width) where (gx + gy * 3) % 7 != 0 {
                        let i = (gy * width + gx) * 4
                        bytes[i] = color[0]
                        bytes[i + 1] = color[1]
                        bytes[i + 2] = color[2]
                    }
                }
                x += glyphWidth + random(2...14)
            }
            y += glyphHeight + random(4...16)
        }
        return bytes
    }

    private static func rows(_ page: [UInt8], _ range: Range<Int>) -> [UInt8] {
        Array(page[(range.lowerBound * width * 4)..<(range.upperBound * width * 4)])
    }

    private static func image(_ bytes: [UInt8]) -> CGImage {
        annotImage(bytes: bytes, width: width, height: bytes.count / (width * 4))
    }

    /// 本文を `offsets` の位置で切り出し、固定のヘッダ・フッタで挟んだフレーム。
    private static func frames(body: [UInt8], offsets: [Int], header: [UInt8] = [], footer: [UInt8] = []) -> [CGImage] {
        let window = frameHeight - (header.count + footer.count) / (width * 4)
        return offsets.map { image(header + rows(body, $0..<($0 + window)) + footer) }
    }

    /// 食い違う行の数（右端 `ignoringRight` px を除く）。高さが違えば nil。
    private static func differingRows(_ result: CGImage?, _ expected: [UInt8], ignoringRight: Int = 0) -> Int? {
        guard let result, result.width == width, result.height == expected.count / (width * 4) else { return nil }
        let actual = AnnotPixels(result).bytes
        let compared = (width - ignoringRight) * 4
        return (0..<result.height).filter { y in
            let start = y * width * 4
            return actual[start..<(start + compared)] != expected[start..<(start + compared)]
        }.count
    }

    @Test func plainScroll() {
        let offsets = [0, 300, 600, 900, 1200, 1500, 1637]  // 最後は半端なずれ
        let truth = Self.textPage(height: 1637 + Self.frameHeight, seed: 1)
        let stitcher = ScrollStitcher()
        let results = Self.frames(body: truth, offsets: offsets).map { stitcher.add($0) }
        #expect(
            results == [.first] + [300, 300, 300, 300, 300, 137].map { ScrollStitcher.AddResult.appended(rows: $0) })
        #expect(stitcher.pixelHeight == 1637 + Self.frameHeight)
        #expect(Self.differingRows(stitcher.makeImage(), truth) == 0)
    }

    @Test func fixedHeaderAndFooter() {
        let header = Self.textPage(height: 60, seed: 2)
        let footer = Self.textPage(height: 40, seed: 3)
        let window = Self.frameHeight - 100
        let offsets = [0, 300, 600, 900, 1013]
        let body = Self.textPage(height: 1013 + window, seed: 4)
        let stitcher = ScrollStitcher()
        for frame in Self.frames(body: body, offsets: offsets, header: header, footer: footer) {
            #expect(stitcher.add(frame) != .noMatch)
        }
        #expect(Self.differingRows(stitcher.makeImage(), header + body + footer) == 0)
    }

    @Test func changingScrollbarAtRightEdge() {
        let offsets = [0, 300, 600, 837]
        let truth = Self.textPage(height: 837 + Self.frameHeight, seed: 5)
        let stitcher = ScrollStitcher()
        for (index, offset) in offsets.enumerated() {
            var bytes = Self.rows(truth, offset..<(offset + Self.frameHeight))
            // 毎回違う位置と濃さの、スクロールバーのような帯。
            for y in (index * 170)..<(index * 170 + 220) {
                for x in (Self.width - 14)..<(Self.width - 4) {
                    let i = (y * Self.width + x) * 4
                    for c in 0..<3 { bytes[i + c] = UInt8(60 + index * 30) }
                }
            }
            let result = stitcher.add(Self.image(bytes))
            #expect(index == 0 ? result == .first : result == .appended(rows: offset - offsets[index - 1]))
        }
        #expect(Self.differingRows(stitcher.makeImage(), truth, ignoringRight: Self.margin) == 0)
    }

    @Test func sameFrameAndUnrelatedFrame() {
        let page = Self.textPage(height: Self.frameHeight, seed: 6)
        let other = Self.textPage(height: Self.frameHeight, seed: 7)
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(Self.image(page)) == .first)
        #expect(stitcher.add(Self.image(page)) == .unchanged)
        #expect(stitcher.add(Self.image(other)) == .noMatch)
        // 大きさの違うフレームも繋がない。
        #expect(stitcher.add(Self.image(Self.textPage(height: 400, seed: 6))) == .noMatch)
        #expect(stitcher.pixelHeight == Self.frameHeight)
        #expect(Self.differingRows(stitcher.makeImage(), page) == 0)
    }

    /// 上へ戻ったフレームは繋がず、また下へ進めば続きから繋がる（手動スクロール）。
    @Test func scrollingBackIsIgnored() {
        let truth = Self.textPage(height: 600 + Self.frameHeight, seed: 8)
        let frames = Self.frames(body: truth, offsets: [0, 300, 100, 600])
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(frames[0]) == .first)
        #expect(stitcher.add(frames[1]) == .appended(rows: 300))
        #expect(stitcher.add(frames[2]) == .noMatch)
        #expect(stitcher.add(frames[3]) == .appended(rows: 300))
        #expect(Self.differingRows(stitcher.makeImage(), truth) == 0)
    }

    /// 無地どうしの重なりでは判断しない。
    @Test func blankOverlapIsNotJoined() {
        let blank = [UInt8](repeating: 255, count: Self.width * Self.frameHeight * 4)
        let upper = Self.rows(Self.textPage(height: 200, seed: 9), 0..<200)
        let lower = Self.rows(Self.textPage(height: 200, seed: 10), 0..<200)
        let rest = Array(blank[0..<(Self.width * (Self.frameHeight - 200) * 4)])
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(Self.image(upper + rest)) == .first)
        #expect(stitcher.add(Self.image(rest + lower)) == .noMatch)
    }

    @Test(arguments: [nil, 300, 250, 5000] as [Int?])
    func expectedShiftDoesNotChangeTheResult(expected: Int?) {
        let truth = Self.textPage(height: 737 + Self.frameHeight, seed: 11)
        let stitcher = ScrollStitcher()
        let results = Self.frames(body: truth, offsets: [0, 300, 600, 737]).map {
            stitcher.add($0, expectedShift: expected)
        }
        #expect(results == [.first, .appended(rows: 300), .appended(rows: 300), .appended(rows: 137)])
        #expect(Self.differingRows(stitcher.makeImage(), truth) == 0)
    }

    @Test func respectsMaxPixelHeight() {
        let truth = Self.textPage(height: 1500 + Self.frameHeight, seed: 12)
        let stitcher = ScrollStitcher(maxPixelHeight: 1500)
        let results = Self.frames(body: truth, offsets: [0, 300, 600, 900, 1200]).map { stitcher.add($0) }
        // 4 枚目で上限に届き（足す行数は下の帯の取り方で決まる）、5 枚目は 1 行も足さない。
        #expect(Array(results[1...2]) == [.appended(rows: 300), .appended(rows: 300)])
        #expect(results[4] == .appended(rows: 0))
        #expect(stitcher.pixelHeight == 1500)
        #expect(Self.differingRows(stitcher.makeImage(), Self.rows(truth, 0..<1500)) == 0)

        // 最初の 1 枚が上限より高いときも超えない。
        let small = ScrollStitcher(maxPixelHeight: 500)
        _ = small.add(Self.image(Self.rows(truth, 0..<Self.frameHeight)))
        #expect(small.pixelHeight == 500)
        #expect(small.makeImage()?.height == 500)
    }

    /// 余白の多いページ：`every` px ごとに、短い 1 行（高さ 24px・幅 `lineWidth`）だけがある（RGBA）。
    private static func sparsePage(width: Int, height: Int, every: Int, lineWidth: Int) -> [UInt8] {
        var state: UInt64 = 7
        func random(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(count))
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var y = 40
        while y + 24 < height {
            var x = 80
            while x < 80 + lineWidth {
                let glyphWidth = 4 + random(10)
                let top = random(8)
                for gy in (y + top)..<(y + 24) {
                    for gx in x..<min(x + glyphWidth, width) {
                        let i = (gy * width + gx) * 4
                        for c in 0..<3 { bytes[i + c] = 30 }
                    }
                }
                x += glyphWidth + 3 + random(6)
            }
            y += every
        }
        return bytes
    }

    struct SparseCase: CustomTestStringConvertible {
        let every: Int
        let lineWidth: Int
        let shift: Int
        let expected: Int?
        let frames: Int

        var testDescription: String {
            "\(every)px ごとに 1 行・実際 \(shift)・期待値 \(expected.map(String.init) ?? "なし")"
        }
    }

    /// 完全一致のずれがあるのに、近い cost の別のずれを選んで繋いでしまわないこと。
    @Test(arguments: [
        SparseCase(every: 200, lineWidth: 900, shift: 400, expected: 960, frames: 9),
        SparseCase(every: 500, lineWidth: 600, shift: 100, expected: nil, frames: 8),
        SparseCase(every: 500, lineWidth: 600, shift: 400, expected: 960, frames: 7),
    ])
    func sparsePageIsNotJoinedAtAWrongShift(sample: SparseCase) {
        let width = 1600
        let window = 1600
        let height = window + sample.shift * (sample.frames - 1)
        let truth = Self.sparsePage(width: width, height: height, every: sample.every, lineWidth: sample.lineWidth)
        let stitcher = ScrollStitcher()
        let results = (0..<sample.frames).map { index in
            let start = index * sample.shift * width * 4
            let frame = annotImage(bytes: Array(truth[start..<(start + window * width * 4)]), width: width, height: window)
            return stitcher.add(frame, expectedShift: sample.expected)
        }
        #expect(
            results == [.first] + Array(repeating: .appended(rows: sample.shift), count: sample.frames - 1))
        guard let image = stitcher.makeImage(), image.height == height else {
            Issue.record("高さが正解と違う: \(stitcher.pixelHeight) / \(height)")
            return
        }
        #expect(AnnotPixels(image).bytes == truth)
    }

    /// 偶数行は縦 4px 周期の模様、奇数行は行ごとに違うグレー。比べる行を間引くと、4px の倍数だけ違うずれが区別できない。
    private static func stripedPage(width: Int, height: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value: Int
                if y % 2 == 0 {
                    value = (x % 4 < 2) == (y % 4 == 0) ? 0 : 255
                } else {
                    value = (y * 37) % 251
                }
                let i = (y * width + x) * 4
                for c in 0..<3 { bytes[i + c] = UInt8(value) }
            }
        }
        return bytes
    }

    /// 縞のページを `offsets` の順に撮って繋ぐ。繋がないのはよいが、違うずれで繋ぐのと、
    /// 動いたのに「動いていない」とするのは誤り。
    private static func checkStripes(offsets: [Int], expected: Int?) {
        let width = 88
        let truth = stripedPage(width: width, height: frameHeight + offsets[offsets.count - 1])
        func rows(_ range: Range<Int>) -> [UInt8] {
            Array(truth[(range.lowerBound * width * 4)..<(range.upperBound * width * 4)])
        }
        let stitcher = ScrollStitcher()
        var reached = 0
        for (index, offset) in offsets.enumerated() {
            let image = annotImage(bytes: rows(offset..<(offset + frameHeight)), width: width, height: frameHeight)
            let result = stitcher.add(image, expectedShift: expected)
            if index == 0 {
                #expect(result == .first)
            } else if result != .noMatch {
                #expect(result == .appended(rows: offset - reached))
                reached = offset
            }
        }
        #expect(stitcher.makeImage().map { AnnotPixels($0).bytes } == rows(0..<(reached + frameHeight)))
    }

    /// 同点の候補がたくさんできるので、期待値との近さを比べる経路も通る（極端な値で桁あふれしない）。
    @Test(arguments: [Int?.none, 480, Int.min, Int.max])
    func rowsSkippedByTheSearchAreCheckedBeforeJoining(expected: Int?) {
        Self.checkStripes(offsets: [0, 302], expected: expected)
    }

    /// 帯が決まった後の 300px の移動は、模様の行だけを見ると動いていないように見える。
    @Test func rowsSkippedByTheSearchAreCheckedBeforeCallingItStill() {
        Self.checkStripes(offsets: [0, 302, 602], expected: nil)
    }

    @Test(arguments: [Int.min, -1, 0, Int.max])
    func extremeExpectedShiftIsIgnored(expected: Int) {
        let truth = Self.textPage(height: 437 + Self.frameHeight, seed: 13)
        let stitcher = ScrollStitcher()
        let results = Self.frames(body: truth, offsets: [0, 300, 437]).map {
            stitcher.add($0, expectedShift: expected)
        }
        #expect(results == [.first, .appended(rows: 300), .appended(rows: 137)])
        #expect(Self.differingRows(stitcher.makeImage(), truth) == 0)
    }

    @Test func scrollStepHalvesDownToTheMinimum() {
        var step = ScrollStep(viewHeight: 800)
        #expect(step.points == 480)
        step.matched(bandHeight: nil)
        #expect(step.points == 480)
        var sizes: [Int] = []
        while step.missed() { sizes.append(step.points) }
        #expect(sizes == [240, 120, 60, 40])
        // 帯に合わせるのは初めて分かったときの 1 回だけ。
        step.matched(bandHeight: 480)
        #expect(step.points == 288)
        _ = step.missed()
        step.matched(bandHeight: 480)
        #expect(step.points == 144)
        // 低い範囲では、最初の量より増やさない。
        var small = ScrollStep(viewHeight: 50)
        #expect(small.points == 30)
        let halved = small.missed()
        #expect(!halved)
    }

    /// 固定の帯が大きくて最初の送り量では重ならなくても、戻して小さく送り直せば最後まで繋がる。
    @Test func largeFixedBandsAreStitchedBySmallerSteps() {
        let header = Self.textPage(height: 160, seed: 14)
        let footer = Self.textPage(height: 160, seed: 15)
        let window = Self.frameHeight - 320
        let body = Self.textPage(height: window + 1500, seed: 16)
        let stitcher = ScrollStitcher()
        var step = ScrollStep(viewHeight: Double(Self.frameHeight))
        var position = 0
        var misses = 0
        func frame() -> CGImage { Self.frames(body: body, offsets: [position], header: header, footer: footer)[0] }
        #expect(stitcher.add(frame()) == .first)
        for _ in 0..<30 where position < 1500 {
            let start = position
            position = min(position + step.points, 1500)  // ページの終わりでは、送った量より少なく動く
            switch stitcher.add(frame(), expectedShift: step.points) {
            case .appended:
                step.matched(bandHeight: stitcher.bandPixelHeight.map(Double.init))
            case .noMatch:
                misses += 1
                let halved = step.missed()
                #expect(halved)
                position = start
            case .first, .unchanged:
                Issue.record("位置 \(position) で動いていないことにされた")
            }
        }
        #expect(position == 1500)
        #expect(misses == 1)
        #expect(stitcher.bandPixelHeight == window)
        #expect(Self.differingRows(stitcher.makeImage(), header + body + footer) == 0)
    }

    /// 1 行の画素を `pixel(x, y)`（グレー）で作ったページ。
    private static func grayPage(width: Int, height: Int, _ pixel: (Int, Int) -> Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = UInt8(pixel(x, y))
                for c in 0..<3 { bytes[(y * width + x) * 4 + c] = value }
            }
        }
        return bytes
    }

    private static func window(_ page: [UInt8], width: Int, at offset: Int) -> [UInt8] {
        Array(page[(offset * width * 4)..<((offset + frameHeight) * width * 4)])
    }

    /// 奇数行は、列ブロックの平均にすると全部同じになる。特徴だけを比べると 478px でも差が 0 になる。
    @Test(arguments: [Int?.none, 480, Int.min, Int.max])
    func detailLostInBlockAveragesStillDecidesTheShift(expected: Int?) {
        let width = 152
        let truth = Self.grayPage(width: width, height: Self.frameHeight + 302) { x, y in
            if y % 2 == 0 {
                return (x % 4 < 2) == (y % 4 != 2) ? 0 : 255
            }
            let v = (37 * y) % 101
            return x % 2 == 0 ? v : 200 - v
        }
        let stitcher = ScrollStitcher()
        let first = annotImage(
            bytes: Self.window(truth, width: width, at: 0), width: width, height: Self.frameHeight)
        let second = annotImage(
            bytes: Self.window(truth, width: width, at: 302), width: width, height: Self.frameHeight)
        #expect(stitcher.add(first) == .first)
        let result = stitcher.add(second, expectedShift: expected)
        if result != .noMatch {
            #expect(result == .appended(rows: 302))
            #expect(stitcher.makeImage().map { AnnotPixels($0).bytes } == truth)
        }
    }

    /// 完全一致が無いときに、1 行おきの比較では本当のずれ（全行の差 0.5）が捨てられ、310px（約 1.43）が選ばれていた。
    /// 全行で比べても 316px の差（0.375）のほうが小さいので、期待値に近いほうを選ぶと取り違える。
    @Test(arguments: [Int?.none, 310, 316, 480, Int.min, Int.max])
    func skippedRowsDoNotHideTheBestShift(expected: Int?) {
        let width = 88
        let truth = Self.grayPage(width: width, height: Self.frameHeight + 302) { x, y in
            y % 2 == 0 ? (x % 4 < 2 ? 50 : 100) + y / 8 : 100 + (37 * y) % 7
        }
        var later = Self.window(truth, width: width, at: 302)
        for y in stride(from: 0, to: Self.frameHeight, by: 2) {
            for x in 0..<width {
                for c in 0..<3 { later[(y * width + x) * 4 + c] += 1 }
            }
        }
        Self.checkJoinedOrNot(
            first: Self.window(truth, width: width, at: 0), later: later, width: width, shift: 302, expected: expected)
    }

    /// 2 枚を繋ぐ。繋がないのはよいが、繋ぐなら正しいずれで、1 枚目の下に 2 枚目の新しい行が並ぶこと。
    private static func checkJoinedOrNot(first: [UInt8], later: [UInt8], width: Int, shift: Int, expected: Int?) {
        let height = first.count / (width * 4)
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(annotImage(bytes: first, width: width, height: height)) == .first)
        let result = stitcher.add(annotImage(bytes: later, width: width, height: height), expectedShift: expected)
        if result != .noMatch {
            #expect(result == .appended(rows: shift))
            let joined = first + later[((height - shift) * width * 4)...]
            #expect(stitcher.makeImage().map { AnnotPixels($0).bytes } == joined)
        }
    }

    /// 800 行目まで 80px 周期の行が続き、その下は黒。画素まで一致するずれが 80px おきにいくつもできる。
    private static func periodicListPage() -> [UInt8] {
        grayPage(width: 88, height: frameHeight + 380) { x, y in
            y < 800 ? (x < 32 ? 20 : 150) + y % 80 : 0
        }
    }

    /// 期待値に近いだけの候補は採らない（480 なら 462 を採って 160 行が重複していた）。期待値が無くても決めない。
    @Test(arguments: [(302, 480), (302, Int?.none), (380, Int?.none), (302, Int.max)] as [(Int, Int?)])
    func repeatedRowsAreNotJoinedByGuessing(offset: Int, expected: Int?) {
        let truth = Self.periodicListPage()
        let stitcher = ScrollStitcher()
        let first = annotImage(bytes: Self.window(truth, width: 88, at: 0), width: 88, height: Self.frameHeight)
        let later = annotImage(bytes: Self.window(truth, width: 88, at: offset), width: 88, height: Self.frameHeight)
        #expect(stitcher.add(first) == .first)
        #expect(stitcher.add(later, expectedShift: expected) == .noMatch)
        #expect(stitcher.pixelHeight == Self.frameHeight)
    }

    /// 送った量どおりに動いていれば、候補がいくつあっても決められる。
    @Test(arguments: [302, 380])
    func repeatedRowsAreJoinedWhenTheyMovedAsExpected(offset: Int) {
        let truth = Self.periodicListPage()
        let stitcher = ScrollStitcher()
        let first = annotImage(bytes: Self.window(truth, width: 88, at: 0), width: 88, height: Self.frameHeight)
        let later = annotImage(bytes: Self.window(truth, width: 88, at: offset), width: 88, height: Self.frameHeight)
        #expect(stitcher.add(first) == .first)
        #expect(stitcher.add(later, expectedShift: offset) == .appended(rows: offset))
        #expect(stitcher.lastStage == .exact)
        #expect(
            stitcher.makeImage().map { AnnotPixels($0).bytes }
                == Array(truth[0..<((Self.frameHeight + offset) * 88 * 4)]))
    }

    /// `every` px ごとに、縦棒の並んだ 24px の行だけがある余白の多いページ。1 つの行の中は画素の行がすべて同じ。
    private static func stripedLinesPage(width: Int, height: Int, every: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt64 = 7
        for y in stride(from: 40, to: height - 24, by: every) {
            for x in 80..<680 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                guard (seed >> 40) % 3 == 0 else { continue }
                for gy in y..<(y + 24) {
                    for c in 0..<3 { bytes[(gy * width + x) * 4 + c] = 30 }
                }
            }
        }
        return bytes
    }

    /// 正しいずれの 1px 隣なども 9 割以上合うが、全部の行が一致する正しいずれで繋ぐ。
    @Test(arguments: [(200, Int?(400)), (700, Int?(400)), (200, Int?.none), (700, Int?.none)] as [(Int, Int?)])
    func sparsePageIsJoinedWhenNeighbouringShiftsAlsoFit(every: Int, expected: Int?) {
        let width = 1600
        let window = 2000
        let shift = 400
        let steps = 3
        let truth = Self.stripedLinesPage(width: width, height: window + shift * steps, every: every)
        let stitcher = ScrollStitcher()
        for step in 0...steps {
            let start = step * shift * width * 4
            let frame = annotImage(
                bytes: Array(truth[start..<(start + window * width * 4)]), width: width, height: window)
            let result = stitcher.add(frame, expectedShift: step == 0 ? nil : expected)
            #expect(result == (step == 0 ? .first : .appended(rows: shift)))
        }
        #expect(stitcher.makeImage().map { AnnotPixels($0).bytes } == truth)
    }

    /// 余白の多いページで、2 枚目の全体が 1 暗い（完全一致が無い）。近い差のずれがいくつもできる。
    @Test(arguments: [(200, Int?.none), (200, 1200), (700, Int?.none), (700, 1200)] as [(Int, Int?)])
    func dimmedSparsePageIsNotJoinedAtAWrongShift(every: Int, expected: Int?) {
        let width = 1600
        let window = 2000
        let shift = 400
        let truth = Self.stripedLinesPage(width: width, height: window + shift, every: every)
        var later = Array(truth[(shift * width * 4)...])
        for i in stride(from: 0, to: later.count, by: 4) {
            for c in 0..<3 { later[i + c] -= 1 }
        }
        Self.checkJoinedOrNot(
            first: Array(truth[0..<(window * width * 4)]), later: later, width: width, shift: shift, expected: expected)
    }

    /// 全体の明るさが変わると、どの行も一致しない。繋がないのはよいが、違うずれでは繋がない。
    @Test(arguments: [Int?.none, 300, 480])
    func wholeBrightnessChangeIsNotJoinedAtAWrongShift(expected: Int?) {
        // 明るさを 1 足せるように、白を 254 にしておく。
        var truth = Self.textPage(height: 300 + Self.frameHeight, seed: 17)
        for i in stride(from: 0, to: truth.count, by: 4) {
            for c in 0..<3 { truth[i + c] = min(truth[i + c], 254) }
        }
        var later = Self.rows(truth, 300..<(300 + Self.frameHeight))
        for i in stride(from: 0, to: later.count, by: 4) {
            for c in 0..<3 { later[i + c] += 1 }
        }
        Self.checkJoinedOrNot(
            first: Self.rows(truth, 0..<Self.frameHeight), later: later, width: Self.width, shift: 300,
            expected: expected)
    }

    /// 列ごとの平均にすると打ち消し合う模様。全体が 1 明るいと、平均では 8px ずれた行がよく合って見える。
    @Test(arguments: [Int?.none, 300, 308, Int.min, Int.max])
    func averagingDoesNotHideDetailWhenBrightnessChanges(expected: Int?) {
        let width = 152
        let truth = Self.grayPage(width: width, height: Self.frameHeight + 300) { x, y in
            let base = (x < 32 ? 30 : 100) + y / 8
            let detail = (37 * y) % 17 - 8
            return base + (x % 2 == 0 ? detail : -detail)
        }
        var later = Self.window(truth, width: width, at: 300)
        for i in stride(from: 0, to: later.count, by: 4) {
            for c in 0..<3 { later[i + c] += 1 }
        }
        Self.checkJoinedOrNot(
            first: Self.window(truth, width: width, at: 0), later: later, width: width, shift: 300, expected: expected)
    }

    /// `rows` の行の左端を塗り替える（入力カーソルやホバーのような、一部の行だけの変化）。
    private static func tint(_ frame: inout [UInt8], rows: Range<Int>) {
        for y in rows {
            for x in 40..<80 {
                frame[(y * width + x) * 4] = 200
                frame[(y * width + x) * 4 + 1] = 40
                frame[(y * width + x) * 4 + 2] = 40
            }
        }
    }

    /// 重なる部分の数行が変わっただけなら、正しいずれで繋ぐ。
    @Test(arguments: [Int?.none, 300, 480])
    func fewChangedRowsAreStillStitched(expected: Int?) {
        let truth = Self.textPage(height: 300 + Self.frameHeight, seed: 17)
        var later = Self.rows(truth, 300..<(300 + Self.frameHeight))
        // 重なりは 500 行。そのうち 12 行を変える。
        Self.tint(&later, rows: 200..<212)
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(Self.image(Self.rows(truth, 0..<Self.frameHeight))) == .first)
        #expect(stitcher.lastStage == nil)
        #expect(stitcher.add(Self.image(later), expectedShift: expected) == .appended(rows: 300))
        #expect(stitcher.lastStage == .approximate)
        // 変えた行は重なりの中なので、結果は元のページのまま。
        #expect(Self.differingRows(stitcher.makeImage(), truth) == 0)
    }

    /// 180px 周期の行に、1 度だけの赤い印があるページ。2 枚目の数行も変わる。違うずれ（480px）の割合が
    /// 正しいずれ（300px）を上回るので、送った量や割合で選ぶと 180 行が重複する。
    @Test(arguments: [Int?.none, 120, 300, 480, Int.min, Int.max])
    func severalPartialMatchesAreNotJoined(expected: Int?) {
        let width = 88
        var truth = Self.grayPage(width: width, height: Self.frameHeight + 300) { x, y in
            (x < 32 ? 20 : 60) + y % 180
        }
        func fill(_ bytes: inout [UInt8], rows: Range<Int>, _ color: [UInt8]) {
            for y in rows {
                for x in 40..<80 {
                    for c in 0..<3 { bytes[(y * width + x) * 4 + c] = color[c] }
                }
            }
        }
        fill(&truth, rows: 320..<336, [255, 0, 0])
        var later = Self.window(truth, width: width, at: 300)
        fill(&later, rows: 390..<420, [0, 0, 255])
        Self.checkNotJoined(
            first: Self.window(truth, width: width, at: 0), later: later, width: width, expected: expected)
    }

    /// 2 枚を繋がない（`.noMatch` で、高さが増えない）こと。
    private static func checkNotJoined(first: [UInt8], later: [UInt8], width: Int, expected: Int?) {
        let height = first.count / (width * 4)
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(annotImage(bytes: first, width: width, height: height)) == .first)
        let result = stitcher.add(annotImage(bytes: later, width: width, height: height), expectedShift: expected)
        #expect(result == .noMatch)
        #expect(stitcher.pixelHeight == height)
    }

    /// 同じ 180 行（A）が 2 か所にあるページ。2 枚目の 1 行が変わると、正しいずれ（300px）は完全一致でなくなり、
    /// A どうしが重なる 620px だけが完全一致に残る。620px を採ると 320 行が重複する。
    @Test(arguments: [Int?.none, 300, 620])
    func oneChangedRowDoesNotLeaveARepeatedBlockAsTheOnlyMatch(expected: Int?) {
        let width = 88
        // P(300) + A(180) + B(140) + A(180) + Q(300)。行の番号が同じなら、画素も同じ。
        let rows = Array(0..<300) + Array(300..<480) + Array(480..<620) + Array(300..<480) + Array(620..<920)
        let truth = Self.grayPage(width: width, height: rows.count) { x, y in
            x < 32 ? rows[y] % 200 : 220 + rows[y] / 200
        }
        var later = Self.window(truth, width: width, at: 300)
        for x in 0..<8 {
            for c in 0..<3 { later[(400 * width + x) * 4 + c] = 255 }
        }
        Self.checkNotJoined(
            first: Self.window(truth, width: width, at: 0), later: later, width: width, expected: expected)
    }

    /// 動いていない画面で数行だけが変わっても、動いたことにしない。
    @Test func fewChangedRowsWithoutScrollingAreUnchanged() {
        let first = Self.rows(Self.textPage(height: Self.frameHeight, seed: 19), 0..<Self.frameHeight)
        var later = first
        Self.tint(&later, rows: 400..<412)
        let stitcher = ScrollStitcher()
        #expect(stitcher.add(Self.image(first)) == .first)
        #expect(stitcher.add(Self.image(later), expectedShift: 300) == .unchanged)
        #expect(stitcher.lastStage == .approximate)
    }

    @Test func unchangedPixelsAreStitchedExactly() {
        let truth = Self.textPage(height: 300 + Self.frameHeight, seed: 18)
        let stitcher = ScrollStitcher()
        for frame in Self.frames(body: truth, offsets: [0, 300]) { _ = stitcher.add(frame) }
        #expect(stitcher.lastStage == .exact)
    }
}
