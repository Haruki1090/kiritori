import CoreGraphics
import CoreText
import Foundation

public enum AnnotationRenderer {
    /// 焼き込んだ画像を返す。大きさは crop があればその大きさ、無ければ原本と同じ。不透明。
    /// 切り抜きは原本の範囲に切り詰め、ピクセル境界に丸める。原本の大きさはこの `base` を正とする。
    public static func render(_ document: AnnotationDocument, base: CGImage, cache: EffectCache? = nil) -> CGImage? {
        var area = PixelRect(x: 0, y: 0, width: base.width, height: base.height)
        if let crop = document.crop {
            guard let clamped = PixelRect.clamped(crop, width: base.width, height: base.height) else { return nil }
            area = clamped
        }
        let space = AnnotationEffects.workingSpace(for: base)
        guard let ctx = AnnotationEffects.makeContext(width: area.width, height: area.height, space: space) else {
            return nil
        }
        // 原本の下地は白（原本に透明があっても出力は不透明にする）。
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: area.width, height: area.height))
        // 焼き込みでは文字を灰色の濃淡だけで描く（画面用の色にじみを出さない）。
        ctx.setAllowsFontSmoothing(false)
        // 原本ピクセル・左上原点・y 下向きにそろえる。
        ctx.translateBy(x: CGFloat(-area.x), y: CGFloat(area.height + area.y))
        ctx.scaleBy(x: 1, y: -1)
        draw(document, base: base, in: ctx, cache: cache)
        return ctx.makeImage()
    }

    /// ctx の座標が「原本ピクセル・左上原点・y 下向き」になっている前提で、原本と注釈を描く（切り抜きはしない）。
    /// `skipping` に入れた id は描かない（編集中の文字など）。エディタの画面表示にも使う。
    /// 描く順は固定：(1) 原本 → (2) pixelate と blur（配列の順）→ (3) spotlight → (4) それ以外（配列の順）。
    public static func draw(
        _ document: AnnotationDocument, base: CGImage, in ctx: CGContext, cache: EffectCache? = nil,
        skipping: Set<UUID> = []
    ) {
        // (1) 原本
        drawImage(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height), ctx: ctx)
        // (2)〜(4)
        drawAnnotations(document, base: base, in: ctx, cache: cache, skipping: skipping)
    }

    /// `draw` の (2)〜(4) だけ。原本は描かない（呼ぶ側が別のレイヤーに載せている前提）。
    /// モザイク・ぼかしの計算には `base` を使うので、原本は渡す。ctx は `draw` と同じ座標（原本ピクセル・左上原点・y 下向き）。
    /// 原本の上に重ねる前提の透明な ctx に描くときは、蛍光ペンの乗算が下の原本ではなく透明な地に掛かる点だけ `draw` と違う。
    public static func drawAnnotations(
        _ document: AnnotationDocument, base: CGImage, in ctx: CGContext, cache: EffectCache? = nil,
        skipping: Set<UUID> = []
    ) {
        let width = base.width
        let height = base.height
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let items = document.items.filter { !skipping.contains($0.id) }

        // (2) モザイクとぼかし：原本だけから作る
        let space = AnnotationEffects.workingSpace(for: base)
        for item in items {
            switch item.shape {
            case .pixelate(let rect, let blockSize):
                guard let region = PixelRect.clamped(rect, width: width, height: height) else { continue }
                // NaN や無限大でも落ちないよう、有限の値にしてから整数にする。
                let block = blockSize.isFinite ? max(Int(min(max(blockSize, 0), 1e6).rounded()), 2) : 16
                let key = EffectCache.Key(kind: 0, region: region, parameter: UInt64(block))
                drawEffect(region: region, ctx: ctx) {
                    cache?.image(for: key, base: base) {
                        AnnotationEffects.pixelate(base: base, region: region, blockSize: block, space: space)
                    } ?? AnnotationEffects.pixelate(base: base, region: region, blockSize: block, space: space)
                }
            case .blur(let rect, let radius):
                guard let region = PixelRect.clamped(rect, width: width, height: height) else { continue }
                let sigma = radius.isNaN ? 16 : min(max(radius, 0), 1e4)
                let key = EffectCache.Key(kind: 1, region: region, parameter: sigma.bitPattern)
                drawEffect(region: region, ctx: ctx) {
                    cache?.image(for: key, base: base) {
                        AnnotationEffects.blur(base: base, region: region, radius: sigma, space: space)
                    } ?? AnnotationEffects.blur(base: base, region: region, radius: sigma, space: space)
                }
            default:
                break
            }
        }

        // (3) スポットライト：全部の矩形を合わせた範囲の外側を黒 55% で暗くする
        let spots: [CGRect] = items.compactMap {
            if case .spotlight(let rect) = $0.shape { return rect.standardized }
            return nil
        }
        if !spots.isEmpty {
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
            ctx.fill(canvas)
            ctx.setBlendMode(.clear)
            for rect in spots { ctx.fill(rect) }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        // (4) それ以外
        for item in items {
            ctx.saveGState()
            drawItem(item, in: ctx)
            ctx.restoreGState()
        }
    }

    // MARK: - 下請け

    /// 左上原点・y 下向きの ctx に、画像を上下そのままで描く。
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    private static func drawEffect(region: PixelRect, ctx: CGContext, image: () -> CGImage?) {
        let rect = region.cgRect
        guard let result = image() else {
            // 効果を作れなかった（メモリが足りない、など）。隠すための注釈なので、元の画素を見せたままにせず塗りつぶす。
            ctx.saveGState()
            ctx.setBlendMode(.copy)
            ctx.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            ctx.fill(rect)
            ctx.restoreGState()
            return
        }
        ctx.saveGState()
        ctx.clip(to: rect)
        drawImage(result, in: rect, ctx: ctx)
        ctx.restoreGState()
    }

    private static func drawItem(_ item: Annotation, in ctx: CGContext) {
        let color = item.color.cgColor
        let lineWidth = CGFloat(max(item.lineWidth, 0))
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch item.shape {
        case .arrow(let from, let to, let control, let style):
            drawArrow(from: from, to: to, control: control, style: style, lineWidth: item.lineWidth, ctx: ctx)

        case .line(let from, let to):
            ctx.move(to: from)
            ctx.addLine(to: to)
            ctx.strokePath()
            if from == to {  // 点も見えるように丸い端を描く
                ctx.fillEllipse(in: CGRect(x: from.x - lineWidth / 2, y: from.y - lineWidth / 2, width: lineWidth, height: lineWidth))
            }

        case .rectangle(let rect, let filled):
            let r = rect.standardized
            if filled {
                ctx.fill(r)
            } else {
                // 線は矩形の内側に収める
                let inset = min(lineWidth / 2, min(r.width, r.height) / 2)
                ctx.setLineJoin(.miter)
                ctx.stroke(r.insetBy(dx: inset, dy: inset))
            }

        case .ellipse(let rect, let filled):
            let r = rect.standardized
            if filled {
                ctx.fillEllipse(in: r)
            } else {
                let inset = min(lineWidth / 2, min(r.width, r.height) / 2)
                ctx.strokeEllipse(in: r.insetBy(dx: inset, dy: inset))
            }

        case .pencil(let points):
            drawStroke(points: points, width: lineWidth, ctx: ctx)

        case .highlighter(let points):
            // 色は不透明度 0.4、乗算で重ねる。端は平ら。
            let tint = CGColor(
                srgbRed: CGFloat(item.color.r), green: CGFloat(item.color.g), blue: CGFloat(item.color.b),
                alpha: CGFloat(item.color.a * 0.4))
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(tint)
            ctx.setFillColor(tint)
            ctx.setLineCap(.butt)
            drawStroke(points: points, width: lineWidth * 6, ctx: ctx, dotForSinglePoint: false)

        case .text(let origin, let string, let fontSize, let style):
            drawText(origin: origin, string: string, fontSize: fontSize, style: style, color: item.color, ctx: ctx)

        case .counter(let center, let number):
            drawCounter(center: center, number: number, color: item.color, lineWidth: item.lineWidth, ctx: ctx)

        case .pixelate, .blur, .spotlight:
            break  // (2)(3) で描いた
        }
    }

    // MARK: 矢印

    private static func drawArrow(
        from: CGPoint, to: CGPoint, control: CGPoint?, style: ArrowStyle, lineWidth: Double, ctx: CGContext
    ) {
        guard let layout = ArrowMath.layout(from: from, to: to, control: control, style: style, lineWidth: lineWidth)
        else { return }
        // 軸
        ctx.setLineCap(layout.filledHeads ? .butt : .round)
        ctx.move(to: layout.shaftStart)
        if let c = layout.shaftControl {
            ctx.addQuadCurve(to: layout.shaftEnd, control: c)
        } else {
            ctx.addLine(to: layout.shaftEnd)
        }
        ctx.strokePath()
        // 矢じり
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for head in layout.heads {
            if layout.filledHeads {
                ctx.move(to: head.tip)
                ctx.addLine(to: head.left)
                ctx.addLine(to: head.right)
                ctx.closePath()
                ctx.fillPath()
            } else {
                ctx.move(to: head.left)
                ctx.addLine(to: head.tip)
                ctx.addLine(to: head.right)
                ctx.strokePath()
            }
        }
    }

    // MARK: 手書き

    /// 点列をなめらかな曲線にして線で描く（各点を制御点にして、隣との中点をつなぐ）。
    private static func drawStroke(points: [CGPoint], width: CGFloat, ctx: CGContext, dotForSinglePoint: Bool = true) {
        guard let first = points.first else { return }
        if points.count == 1 {
            if dotForSinglePoint {
                ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            }
            return
        }
        ctx.setLineWidth(width)
        ctx.move(to: first)
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
                if i == 1 {
                    // 最初の区間は、先頭から最初の中点へ直線に近づける
                    let start = CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
                    ctx.addLine(to: start)
                }
                ctx.addQuadCurve(to: mid, control: points[i])
            }
            ctx.addLine(to: points[points.count - 1])
        }
        ctx.strokePath()
    }

    // MARK: 文字

    /// 左上原点・y 下向きの ctx に、(x, baseline) を基点として 1 行を描く。
    private static func drawLine(_ line: CTLine, x: CGFloat, baseline: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: baseline)
        ctx.scaleBy(x: 1, y: -1)  // CoreText は y 上向きで字を作るので、局所的に戻す
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawText(
        origin: CGPoint, string: String, fontSize: Double, style: TextStyle, color: RGBAColor, ctx: CGContext
    ) {
        guard !string.isEmpty else { return }
        let layout = AnnotationText.layout(string, fontSize: fontSize, style: style)
        let contrast: RGBAColor = color.isLight ? .black : .white
        var textColor = color.cgColor
        var left = origin.x
        var top = origin.y

        switch style {
        case .plain:
            break
        case .outlined:
            let outline = AnnotationText.outlineWidth(fontSize)
            ctx.setTextDrawingMode(.stroke)
            ctx.setStrokeColor(contrast.cgColor)
            ctx.setLineWidth(CGFloat(outline * 2))
            ctx.setLineJoin(.round)
            for (i, line) in layout.lines.enumerated() {
                drawLine(line, x: left, baseline: top + CGFloat(i) * layout.lineHeight + layout.ascent, ctx: ctx)
            }
            ctx.setTextDrawingMode(.fill)
        case .boxed:
            let box = CGRect(origin: origin, size: layout.boxSize)
            let radius = min(AnnotationText.boxCornerRadius(fontSize), min(box.width, box.height) / 2)
            ctx.setFillColor(color.cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
            textColor = (color.isLight ? RGBAColor.black : RGBAColor.white).cgColor
            left += layout.padding.width
            top += layout.padding.height
        }

        ctx.setFillColor(textColor)
        ctx.setTextDrawingMode(.fill)
        for (i, line) in layout.lines.enumerated() {
            drawLine(line, x: left, baseline: top + CGFloat(i) * layout.lineHeight + layout.ascent, ctx: ctx)
        }
    }

    // MARK: 番号

    static func counterRadius(lineWidth: Double) -> Double { max(lineWidth * 4, 14) }

    private static func drawCounter(center: CGPoint, number: Int, color: RGBAColor, lineWidth: Double, ctx: CGContext) {
        let radius = CGFloat(counterRadius(lineWidth: lineWidth))
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: circle)
        // 白い縁（外側の半径を変えないよう内側に収める）
        let border = max(radius * 0.12, 1.5)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(border)
        ctx.strokeEllipse(in: circle.insetBy(dx: border / 2, dy: border / 2))

        let digits = String(number)
        let scale: Double = digits.count <= 1 ? 1.15 : (digits.count == 2 ? 0.95 : 0.75)
        let font = AnnotationText.font(size: Double(radius) * scale)
        let line = AnnotationText.line(digits, font: font)
        // 字の外形の中心を円の中心に合わせる
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.setFillColor((color.isLight ? RGBAColor.black : RGBAColor.white).cgColor)
        ctx.setTextDrawingMode(.fill)
        drawLine(line, x: center.x - glyphs.midX, baseline: center.y + glyphs.midY, ctx: ctx)
    }
}
