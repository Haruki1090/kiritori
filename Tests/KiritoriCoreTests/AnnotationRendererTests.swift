import CoreGraphics
import Foundation
import Testing

@testable import KiritoriCore

@Suite struct AnnotationRendererTests {
    // MARK: 2. モザイク

    /// 矩形の内側は各ブロックが 1 色で、その色が原本のブロック平均と一致し、外側は原本と同じ。
    private func checkPixelate(base: CGImage, rect: CGRect, blockSize: Int, expectManyChanged: Double) throws {
        let document = annotDocument(base, [annotItem(.pixelate(rect: rect, blockSize: Double(blockSize)))])
        let output = try #require(AnnotationRenderer.render(document, base: base))
        #expect(output.width == base.width && output.height == base.height)
        let src = AnnotPixels(base)
        let out = AnnotPixels(output)

        let x0 = Int(rect.minX), y0 = Int(rect.minY), x1 = Int(rect.maxX), y1 = Int(rect.maxY)
        var changed = 0
        var inside = 0
        for y in 0..<src.height {
            for x in 0..<src.width {
                let isInside = x >= x0 && x < x1 && y >= y0 && y < y1
                if isInside {
                    inside += 1
                    if out.pixel(x, y) != src.pixel(x, y) { changed += 1 }
                } else {
                    #expect(out.pixel(x, y) == src.pixel(x, y), "外側が変わった (\(x),\(y))")
                    if out.pixel(x, y) != src.pixel(x, y) { return }
                }
            }
        }
        #expect(Double(changed) >= Double(inside) * expectManyChanged, "内側が原本と違う画素が少ない \(changed)/\(inside)")

        // ブロックごとに 1 色、かつ原本の平均 ±2
        var blocks = 0
        var partialBlocks = 0
        for by in stride(from: y0, to: y1, by: blockSize) {
            for bx in stride(from: x0, to: x1, by: blockSize) {
                let ex = min(bx + blockSize, x1)
                let ey = min(by + blockSize, y1)
                blocks += 1
                if ex - bx < blockSize || ey - by < blockSize { partialBlocks += 1 }
                let first = out.pixel(bx, by)
                var sum = [0, 0, 0]
                for y in by..<ey {
                    for x in bx..<ex {
                        #expect(out.pixel(x, y) == first, "ブロック (\(bx),\(by)) が 1 色でない")
                        for c in 0..<3 { sum[c] += src.channel(x, y, c) }
                    }
                }
                let n = (ex - bx) * (ey - by)
                for c in 0..<3 {
                    let mean = Double(sum[c]) / Double(n)
                    #expect(abs(Double(first[c]) - mean) <= 2, "ブロック平均が合わない")
                }
                #expect(first[3] == 255)
            }
        }
        #expect(blocks > 4)
        #expect(partialBlocks > 0, "半端なブロックを含むテストになっていない")
    }

    @Test func pixelateOnNoise() throws {
        // 幅 101・高さ 83 は 16 で割り切れない（端に半端なブロックができる）
        try checkPixelate(
            base: annotNoiseImage(width: 203, height: 157), rect: CGRect(x: 13, y: 9, width: 101, height: 83),
            blockSize: 16, expectManyChanged: 0.9)
    }

    @Test func pixelateOnGradient() throws {
        try checkPixelate(
            base: annotGradientImage(width: 220, height: 180), rect: CGRect(x: 7, y: 11, width: 130, height: 97),
            blockSize: 10, expectManyChanged: 0.5)
    }

    @Test func pixelateClampsAndRoundsRect() throws {
        let base = annotNoiseImage(width: 100, height: 80)
        // はみ出す矩形は原本の範囲に切り詰める。小数は最寄りのピクセル境界へ。
        let rect = CGRect(x: 70.4, y: 50.6, width: 100, height: 100)
        let document = annotDocument(base, [annotItem(.pixelate(rect: rect, blockSize: 8))])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        let src = AnnotPixels(base)
        #expect(out.pixel(69, 60) == src.pixel(69, 60))  // x=70 より左は変わらない
        #expect(out.pixel(80, 50) == src.pixel(80, 50))  // y=51 より上は変わらない
        #expect(out.pixel(99, 79) != src.pixel(99, 79) || out.pixel(98, 78) != src.pixel(98, 78))
        #expect(out.pixel(70, 51) == out.pixel(77, 58))  // 起点は丸めた (70,51)
    }

    @Test func pixelateBlockSizeHasFloor() throws {
        let base = annotNoiseImage(width: 40, height: 40)
        let document = annotDocument(
            base, [annotItem(.pixelate(rect: CGRect(x: 0, y: 0, width: 40, height: 40), blockSize: 0))])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        // blockSize は 2 未満にしない：2×2 が 1 色になる
        #expect(out.pixel(0, 0) == out.pixel(1, 1))
        #expect(out.pixel(0, 0) != out.pixel(2, 0))
    }

    // MARK: 3. ぼかし

    @Test func blurReducesVarianceKeepsOutsideAndOpaque() throws {
        let base = annotNoiseImage(width: 220, height: 160)
        let rect = CGRect(x: 30, y: 25, width: 120, height: 90)
        let document = annotDocument(base, [annotItem(.blur(rect: rect, radius: 6))])
        let output = try #require(AnnotationRenderer.render(document, base: base))
        let src = AnnotPixels(base)
        let out = AnnotPixels(output)
        let x0 = Int(rect.minX), y0 = Int(rect.minY), x1 = Int(rect.maxX), y1 = Int(rect.maxY)

        var changed = 0
        var inside = 0
        var varSrc = 0.0, varOut = 0.0, meanSrc = 0.0, meanOut = 0.0
        for y in 0..<out.height {
            for x in 0..<out.width {
                #expect(out.channel(x, y, 3) == 255, "不透明でない画素 (\(x),\(y))")
                if x >= x0 && x < x1 && y >= y0 && y < y1 {
                    inside += 1
                    if out.pixel(x, y) != src.pixel(x, y) { changed += 1 }
                    meanSrc += src.luma(x, y)
                    meanOut += out.luma(x, y)
                } else if out.pixel(x, y) != src.pixel(x, y) {
                    Issue.record("外側が変わった (\(x),\(y))")
                    return
                }
            }
        }
        meanSrc /= Double(inside)
        meanOut /= Double(inside)
        for y in y0..<y1 {
            for x in x0..<x1 {
                varSrc += pow(src.luma(x, y) - meanSrc, 2)
                varOut += pow(out.luma(x, y) - meanOut, 2)
            }
        }
        varSrc /= Double(inside)
        varOut /= Double(inside)
        #expect(Double(changed) > Double(inside) * 0.95)
        #expect(varOut < varSrc * 0.1, "分散が十分減っていない \(varSrc) → \(varOut)")
        // 縁が暗く／明るくならない（外側のピクセルを延ばして計算している）
        #expect(abs(meanOut - meanSrc) < 4)
    }

    @Test func blurOfUniformColorStaysUniformEvenAtEdges() throws {
        let base = annotSolidImage(width: 90, height: 70, r: 200, g: 120, b: 40)
        let document = annotDocument(
            base, [annotItem(.blur(rect: CGRect(x: 0, y: 0, width: 90, height: 70), radius: 12))])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        for (x, y) in [(0, 0), (89, 0), (0, 69), (89, 69), (45, 35), (0, 35), (45, 0)] {
            for (c, v) in [200, 120, 40].enumerated() {
                #expect(abs(out.channel(x, y, c) - v) <= 1, "端の色が変わった (\(x),\(y))")
            }
            #expect(out.channel(x, y, 3) == 255)
        }
    }

    @Test func blurBoxWidthsAreOddAndSpreadLikeGaussian() {
        // 整数幅の箱 3 つでは、sigma が小さいほど分散がずれる（sigma=1 で 33%、2 で 17%）。3 以上は 12% 以内。
        for sigma in [1.0, 2.0, 3.0, 8.0, 20.0, 60.0] {
            let widths = AnnotationEffects.boxWidths(sigma: sigma)
            #expect(widths.count == 3 && widths.allSatisfy { $0 % 2 == 1 && $0 >= 1 })
            // 3 回の箱ぼかしの分散 Σ(w²-1)/12 が sigma² に近い
            let variance = widths.reduce(0.0) { $0 + Double($1 * $1 - 1) / 12 }
            let limit = sigma < 3 ? 0.35 : 0.12
            #expect(abs(variance - sigma * sigma) / (sigma * sigma) < limit, "sigma=\(sigma) 分散 \(variance)")
        }
    }

    // MARK: 4. スポットライト

    @Test func spotlightDimsOutsideOnly() throws {
        let base = annotNoiseImage(width: 200, height: 150)
        let a = CGRect(x: 20, y: 20, width: 60, height: 50)
        let b = CGRect(x: 120, y: 60, width: 50, height: 70)
        let document = annotDocument(base, [annotItem(.spotlight(rect: a)), annotItem(.spotlight(rect: b))])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        let src = AnnotPixels(base)
        for y in 0..<src.height {
            for x in 0..<src.width {
                let p = CGPoint(x: x, y: y)
                if a.contains(p) || b.contains(p) {
                    #expect(out.pixel(x, y) == src.pixel(x, y), "内側が変わった (\(x),\(y))")
                } else {
                    for c in 0..<3 {
                        let s = Double(src.channel(x, y, c))
                        // 黒 55% → 元の 45%
                        #expect(abs(Double(out.channel(x, y, c)) - s * 0.45) <= 2, "外側が 45% になっていない (\(x),\(y))")
                    }
                    #expect(out.luma(x, y) <= src.luma(x, y))
                }
            }
        }
    }

    @Test func overlappingSpotlightsAreUnionNotInverted() throws {
        let base = annotSolidImage(width: 100, height: 100, r: 200, g: 200, b: 200)
        let document = annotDocument(
            base,
            [
                annotItem(.spotlight(rect: CGRect(x: 10, y: 10, width: 50, height: 50))),
                annotItem(.spotlight(rect: CGRect(x: 30, y: 30, width: 50, height: 50))),
            ])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        #expect(out.pixel(40, 40) == [200, 200, 200, 255])  // 重なり部分も明るいまま
        #expect(out.pixel(15, 15) == [200, 200, 200, 255])
        #expect(out.pixel(75, 75) == [200, 200, 200, 255])
        #expect(out.channel(5, 5, 0) < 100)
        #expect(out.channel(75, 15, 0) < 100)
    }

    // MARK: 5. 切り抜き

    @Test func cropSizeAndOrigin() throws {
        let base = annotNoiseImage(width: 300, height: 200)
        let crop = CGRect(x: 40, y: 30, width: 120, height: 80)
        // 切り抜きの中に注釈を 1 つ置く（元の座標 (100,70) → 出力 (60,40)）
        let marker = CGRect(x: 100, y: 70, width: 20, height: 20)
        let document = annotDocument(base, [annotItem(.rectangle(rect: marker, filled: true), color: .red)], crop: crop)
        let output = try #require(AnnotationRenderer.render(document, base: base))
        #expect(output.width == 120 && output.height == 80)
        let out = AnnotPixels(output)
        let src = AnnotPixels(base)
        #expect(out.pixel(0, 0) == src.pixel(40, 30))
        #expect(out.pixel(119, 79) == src.pixel(159, 109))
        for y in 0..<80 {
            for x in 0..<120 where !(x >= 60 && x < 80 && y >= 40 && y < 60) {
                #expect(out.pixel(x, y) == src.pixel(x + 40, y + 30), "切り抜きがずれている (\(x),\(y))")
            }
        }
        #expect(out.pixel(70, 50) == [255, 59, 48, 255])  // 注釈も切り抜き後の位置に出る
    }

    @Test func cropClampsToBase() throws {
        let base = annotNoiseImage(width: 100, height: 60)
        let document = annotDocument(base, [], crop: CGRect(x: 80, y: 40, width: 100, height: 100))
        let output = try #require(AnnotationRenderer.render(document, base: base))
        #expect(output.width == 20 && output.height == 20)
        let empty = annotDocument(base, [], crop: CGRect(x: 500, y: 500, width: 10, height: 10))
        #expect(AnnotationRenderer.render(empty, base: base) == nil)
    }

    @Test func spotlightOutsideCropStillDimsCrop() throws {
        let base = annotSolidImage(width: 200, height: 100, r: 200, g: 200, b: 200)
        let document = annotDocument(
            base, [annotItem(.spotlight(rect: CGRect(x: 150, y: 10, width: 30, height: 30)))],
            crop: CGRect(x: 0, y: 0, width: 100, height: 100))
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        #expect(out.channel(50, 50, 0) < 100)
    }

    // MARK: 6. 向き

    @Test func topLeftStaysTopLeft() throws {
        let base = annotSolidImage(width: 100, height: 100, r: 255, g: 255, b: 255)
        let document = annotDocument(
            base, [annotItem(.rectangle(rect: CGRect(x: 10, y: 10, width: 20, height: 20), filled: true), color: .red)])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        #expect(out.pixel(20, 20) == [255, 59, 48, 255])  // 画像の左上に出る
        #expect(out.pixel(20, 80) == [255, 255, 255, 255])  // 左下には出ない（上下逆でない）
        #expect(out.pixel(80, 20) == [255, 255, 255, 255])  // 右上には出ない（左右逆でない）
        #expect(out.pixel(9, 9) == [255, 255, 255, 255])
        #expect(out.pixel(30, 30) == [255, 255, 255, 255])
    }

    @Test func baseImageIsNotFlipped() throws {
        let base = annotGradientImage(width: 64, height: 48)
        let out = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(base, []), base: base)))
        #expect(out.pixel(0, 0) == AnnotPixels(base).pixel(0, 0))
        #expect(out.pixel(63, 47) == AnnotPixels(base).pixel(63, 47))
        #expect(out.pixel(0, 47) == AnnotPixels(base).pixel(0, 47))
    }

    @Test func textIsUprightAndNotMirrored() throws {
        // 「L」は縦棒が左、横棒が下。上下・左右が逆ならこの偏りが逆になる。
        let base = annotSolidImage(width: 200, height: 200, r: 255, g: 255, b: 255)
        let document = annotDocument(
            base,
            [annotItem(.text(origin: CGPoint(x: 40, y: 30), string: "L", fontSize: 120, style: .plain), color: .black)])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        func dark(_ x: Int, _ y: Int) -> Bool { out.luma(x, y) < 100 }
        var topBand = 0, bottomBand = 0, topLeftHalf = 0, topRightHalf = 0
        var minY = 200, maxY = 0, minX = 200, maxX = 0
        for y in 0..<200 {
            for x in 0..<200 where dark(x, y) {
                minY = min(minY, y); maxY = max(maxY, y); minX = min(minX, x); maxX = max(maxX, x)
            }
        }
        #expect(maxY > minY && maxX > minX)
        let height = maxY - minY
        let midX = (minX + maxX) / 2
        for y in 0..<200 {
            for x in 0..<200 where dark(x, y) {
                if y < minY + height / 5 {
                    topBand += 1
                    if x < midX { topLeftHalf += 1 } else { topRightHalf += 1 }
                }
                if y > maxY - height / 5 { bottomBand += 1 }
            }
        }
        #expect(bottomBand > topBand * 2, "下が太い（横棒）はず: 上 \(topBand) 下 \(bottomBand)")
        #expect(topLeftHalf > topRightHalf * 3, "上の部分は左（縦棒）に寄るはず")
        #expect(minY >= 30 && minX >= 40, "origin は箱の左上")
    }

    // MARK: 8. EffectCache

    @Test func cacheGivesSameImageAndReusesResults() throws {
        let base = annotNoiseImage(width: 240, height: 180)
        let document = annotDocument(
            base,
            [
                annotItem(.pixelate(rect: CGRect(x: 10, y: 10, width: 90, height: 70), blockSize: 9)),
                annotItem(.blur(rect: CGRect(x: 120, y: 50, width: 100, height: 100), radius: 5)),
                annotItem(.rectangle(rect: CGRect(x: 30, y: 30, width: 100, height: 60), filled: false)),
            ])
        let plain = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        let cache = EffectCache()
        let first = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base, cache: cache)))
        #expect(cache.misses == 2 && cache.hits == 0 && cache.count == 2)
        let second = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base, cache: cache)))
        #expect(cache.misses == 2 && cache.hits == 2, "2 回目は作り直さない")
        #expect(first.bytes == plain.bytes)
        #expect(second.bytes == plain.bytes)

        // 強さが違えば別物として作る
        var changed = document
        changed.items[0].shape = .pixelate(rect: CGRect(x: 10, y: 10, width: 90, height: 70), blockSize: 12)
        let third = AnnotPixels(try #require(AnnotationRenderer.render(changed, base: base, cache: cache)))
        #expect(cache.misses == 3)
        #expect(third.bytes != plain.bytes)
        let thirdPlain = AnnotPixels(try #require(AnnotationRenderer.render(changed, base: base)))
        #expect(third.bytes == thirdPlain.bytes)
    }

    @Test func cacheDropsEntriesWhenBaseChangesOrOverBudget() throws {
        let baseA = annotNoiseImage(width: 120, height: 100, seed: 1)
        let baseB = annotNoiseImage(width: 120, height: 100, seed: 2)
        let item = annotItem(.pixelate(rect: CGRect(x: 0, y: 0, width: 100, height: 80), blockSize: 8))
        let cache = EffectCache()
        _ = AnnotationRenderer.render(annotDocument(baseA, [item]), base: baseA, cache: cache)
        let outB = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(baseB, [item]), base: baseB, cache: cache)))
        let plainB = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(baseB, [item]), base: baseB)))
        #expect(outB.bytes == plainB.bytes, "原本が替わったら古い結果を使わない")
        #expect(cache.count == 1)

        // 上限が小さいと、古いものから捨てる（ドラッグ中に矩形が毎回変わっても増え続けない）
        let small = EffectCache(byteLimit: 100 * 80 * 4 * 3)
        for w in 20..<60 {
            let rect = CGRect(x: 0, y: 0, width: w, height: 80)
            _ = AnnotationRenderer.render(
                annotDocument(baseA, [annotItem(.pixelate(rect: rect, blockSize: 8))]), base: baseA, cache: small)
        }
        #expect(small.count <= 4)
    }

    // MARK: その他

    @Test func skippingIdsAreNotDrawn() throws {
        let base = annotSolidImage(width: 60, height: 60, r: 255, g: 255, b: 255)
        let hidden = annotItem(.rectangle(rect: CGRect(x: 5, y: 5, width: 20, height: 20), filled: true))
        let shown = annotItem(.rectangle(rect: CGRect(x: 35, y: 35, width: 20, height: 20), filled: true))
        let document = annotDocument(base, [hidden, shown])
        let ctx = try #require(AnnotationEffects.makeContext(width: 60, height: 60, space: CGColorSpace(name: CGColorSpace.sRGB)!))
        ctx.translateBy(x: 0, y: 60)
        ctx.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(document, base: base, in: ctx, skipping: [hidden.id])
        let out = AnnotPixels(try #require(ctx.makeImage()))
        #expect(out.pixel(10, 10) == [255, 255, 255, 255])
        #expect(out.pixel(40, 40) == [255, 59, 48, 255])
    }

    @Test func effectsAreBelowOtherAnnotationsAndUseOnlyTheBase() throws {
        // 矩形（塗り）の下にモザイクがあっても、モザイクは矩形の色を混ぜない。
        let base = annotNoiseImage(width: 100, height: 100)
        let mosaic = annotItem(.pixelate(rect: CGRect(x: 0, y: 0, width: 100, height: 100), blockSize: 100))
        let cover = annotItem(.rectangle(rect: CGRect(x: 0, y: 0, width: 50, height: 100), filled: true), color: .black)
        let withCover = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(base, [mosaic, cover]), base: base)))
        let without = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(base, [mosaic]), base: base)))
        #expect(without.pixel(80, 50) == withCover.pixel(80, 50))
        #expect(withCover.pixel(10, 50) == [0, 0, 0, 255])
        // 配列の順が逆でも描く順は固定（効果が先、他が上）
        let reversed = AnnotPixels(try #require(AnnotationRenderer.render(annotDocument(base, [cover, mosaic]), base: base)))
        #expect(reversed.bytes == withCover.bytes)
    }

    @Test func highlighterMultipliesAndKeepsTextReadable() throws {
        let base = annotSolidImage(width: 100, height: 40, r: 100, g: 200, b: 255)
        let document = annotDocument(
            base, [annotItem(.highlighter(points: [CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 20)]), color: .yellow, lineWidth: 4)])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        // 乗算：黄 (255,204,0) を 0.4 で重ねる → 青成分が大きく下がり、赤成分は変わらない
        #expect(abs(out.channel(50, 20, 0) - 100) <= 2)
        #expect(out.channel(50, 20, 2) < 255 * 7 / 10)
        #expect(out.pixel(50, 5) == [100, 200, 255, 255])  // 太さ 24 の外
        // 端は平ら（丸くない）：始点より左には出ない
        #expect(out.pixel(8, 20) == [100, 200, 255, 255])
    }

    @Test func counterIsFilledCircleWithWhiteRim() throws {
        let base = annotSolidImage(width: 100, height: 100, r: 30, g: 30, b: 30)
        let document = annotDocument(base, [annotItem(.counter(center: CGPoint(x: 50, y: 50), number: 7), color: .blue, lineWidth: 5)])
        let out = AnnotPixels(try #require(AnnotationRenderer.render(document, base: base)))
        // 半径 = max(5*4, 14) = 20
        #expect(out.pixel(50, 50 - 19)[0] > 200)  // 縁は白
        #expect(out.pixel(50 + 22, 50) == [30, 30, 30, 255])  // 円の外
        #expect(out.pixel(50 + 12, 50 + 12 + 3) == [0, 122, 255, 255] || out.channel(62, 65, 2) > 200)
    }
}
