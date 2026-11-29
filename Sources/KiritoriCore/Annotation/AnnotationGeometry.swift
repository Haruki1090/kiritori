import CoreGraphics
import Foundation

public struct Handle: Equatable, Sendable {
    public var id: Int
    public var point: CGPoint

    public init(id: Int, point: CGPoint) {
        self.id = id
        self.point = point
    }
}

/// 当たり判定と変形（エディタが使う）。
public enum AnnotationGeometry {
    // 矩形類のハンドル番号：0 左上, 1 上, 2 右上, 3 右, 4 右下, 5 下, 6 左下, 7 左
    // 線・矢印：0 始点, 1 終点, 2 control（curved のみ）

    /// 線の太さ・矢じり・文字の大きさを含めた外枠。
    public static func bounds(of annotation: Annotation) -> CGRect {
        let lw = max(annotation.lineWidth, 0)
        switch annotation.shape {
        case .arrow(let from, let to, let control, let style):
            let points = ArrowMath.shaftPolyline(from: from, to: to, control: control, style: style)
            let margin = ArrowMath.headLength(lineWidth: lw) * 0.5 + lw / 2
            return boundingRect(of: points).insetBy(dx: -margin, dy: -margin)
        case .line(let from, let to):
            return boundingRect(of: [from, to]).insetBy(dx: -lw / 2, dy: -lw / 2)
        case .rectangle(let rect, _), .ellipse(let rect, _):
            return rect.standardized  // 線は内側に収めて描く
        case .pencil(let points):
            return boundingRect(of: points).insetBy(dx: -lw / 2, dy: -lw / 2)
        case .highlighter(let points):
            return boundingRect(of: points).insetBy(dx: -lw * 3, dy: -lw * 3)
        case .text(let origin, let string, let fontSize, let style):
            let box = CGRect(origin: origin, size: textSize(string, fontSize: fontSize, style: style))
            guard style == .outlined else { return box }
            let margin = AnnotationText.outlineWidth(fontSize)
            return box.insetBy(dx: -margin, dy: -margin)
        case .counter(let center, _):
            let r = AnnotationRenderer.counterRadius(lineWidth: lw)
            return CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        case .pixelate(let rect, _), .blur(let rect, _), .spotlight(let rect):
            return rect.standardized
        }
    }

    /// 線は線の近く、塗りと効果（pixelate/blur/spotlight）は矩形の内側、文字と番号は箱の内側。
    public static func hitTest(_ annotation: Annotation, at point: CGPoint, tolerance: Double) -> Bool {
        let lw = max(annotation.lineWidth, 0)
        let tol = max(tolerance, 0)
        switch annotation.shape {
        case .arrow(let from, let to, let control, let style):
            let reach = lw / 2 + tol
            let line = ArrowMath.shaftPolyline(from: from, to: to, control: control, style: style)
            if distance(from: point, toPolyline: line) <= reach { return true }
            if let layout = ArrowMath.layout(from: from, to: to, control: control, style: style, lineWidth: lw) {
                for head in layout.heads {
                    if contains(triangle: head.tip, head.left, head.right, point: point, margin: tol) { return true }
                }
            }
            return false
        case .line(let from, let to):
            return distance(from: point, toSegment: from, to) <= lw / 2 + tol
        case .rectangle(let rect, let filled):
            let r = rect.standardized
            if filled { return r.insetBy(dx: -tol, dy: -tol).contains(point) }
            // 枠の帯（内側に lw、外側に tol）
            guard r.insetBy(dx: -tol, dy: -tol).contains(point) else { return false }
            let inner = r.insetBy(dx: lw + tol, dy: lw + tol)
            return inner.width <= 0 || inner.height <= 0 || !inner.contains(point)
        case .ellipse(let rect, let filled):
            let r = rect.standardized
            if filled {
                let a = r.width / 2 + tol
                let b = r.height / 2 + tol
                guard a > 0, b > 0 else { return false }
                let dx = (point.x - r.midX) / a
                let dy = (point.y - r.midY) / b
                return dx * dx + dy * dy <= 1
            }
            let inset = min(lw / 2, min(r.width, r.height) / 2)
            let path = ellipsePolyline(r.insetBy(dx: inset, dy: inset))
            return distance(from: point, toPolyline: path) <= lw / 2 + tol
        case .pencil(let points):
            return distance(from: point, toPolyline: points) <= lw / 2 + tol
        case .highlighter(let points):
            return distance(from: point, toPolyline: points) <= lw * 3 + tol
        case .text(let origin, let string, let fontSize, let style):
            let box = CGRect(origin: origin, size: textSize(string, fontSize: fontSize, style: style))
            return box.insetBy(dx: -tol, dy: -tol).contains(point)
        case .counter(let center, _):
            let r = AnnotationRenderer.counterRadius(lineWidth: lw)
            return hypot(point.x - center.x, point.y - center.y) <= r + tol
        case .pixelate(let rect, _), .blur(let rect, _), .spotlight(let rect):
            return rect.standardized.insetBy(dx: -tol, dy: -tol).contains(point)
        }
    }

    public static func translated(_ annotation: Annotation, by delta: CGVector) -> Annotation {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + delta.dx, y: p.y + delta.dy) }
        func move(_ r: CGRect) -> CGRect { r.offsetBy(dx: delta.dx, dy: delta.dy) }
        var result = annotation
        switch annotation.shape {
        case .arrow(let from, let to, let control, let style):
            result.shape = .arrow(from: move(from), to: move(to), control: control.map(move), style: style)
        case .line(let from, let to):
            result.shape = .line(from: move(from), to: move(to))
        case .rectangle(let rect, let filled):
            result.shape = .rectangle(rect: move(rect), filled: filled)
        case .ellipse(let rect, let filled):
            result.shape = .ellipse(rect: move(rect), filled: filled)
        case .pencil(let points):
            result.shape = .pencil(points: points.map(move))
        case .highlighter(let points):
            result.shape = .highlighter(points: points.map(move))
        case .text(let origin, let string, let fontSize, let style):
            result.shape = .text(origin: move(origin), string: string, fontSize: fontSize, style: style)
        case .counter(let center, let number):
            result.shape = .counter(center: move(center), number: number)
        case .pixelate(let rect, let blockSize):
            result.shape = .pixelate(rect: move(rect), blockSize: blockSize)
        case .blur(let rect, let radius):
            result.shape = .blur(rect: move(rect), radius: radius)
        case .spotlight(let rect):
            result.shape = .spotlight(rect: move(rect))
        }
        return result
    }

    /// 線・矢印は端点（curved は control も）、矩形類は 8 点、文字・番号・手書きは無し。
    public static func handles(of annotation: Annotation) -> [Handle] {
        switch annotation.shape {
        case .arrow(let from, let to, let control, let style):
            var result = [Handle(id: 0, point: from), Handle(id: 1, point: to)]
            if style == .curved {
                result.append(Handle(id: 2, point: control ?? ArrowMath.defaultControl(from: from, to: to)))
            }
            return result
        case .line(let from, let to):
            return [Handle(id: 0, point: from), Handle(id: 1, point: to)]
        case .rectangle(let rect, _), .ellipse(let rect, _), .pixelate(let rect, _), .blur(let rect, _),
            .spotlight(let rect):
            let r = rect.standardized
            return [
                Handle(id: 0, point: CGPoint(x: r.minX, y: r.minY)),
                Handle(id: 1, point: CGPoint(x: r.midX, y: r.minY)),
                Handle(id: 2, point: CGPoint(x: r.maxX, y: r.minY)),
                Handle(id: 3, point: CGPoint(x: r.maxX, y: r.midY)),
                Handle(id: 4, point: CGPoint(x: r.maxX, y: r.maxY)),
                Handle(id: 5, point: CGPoint(x: r.midX, y: r.maxY)),
                Handle(id: 6, point: CGPoint(x: r.minX, y: r.maxY)),
                Handle(id: 7, point: CGPoint(x: r.minX, y: r.midY)),
            ]
        case .text, .counter, .pencil, .highlighter:
            return []
        }
    }

    /// ハンドルを point へ動かした注釈を返す。矩形類は、反対側へ引いて幅や高さが負になっても正しい矩形に直す。
    public static func moving(_ handle: Handle, of annotation: Annotation, to point: CGPoint) -> Annotation {
        var result = annotation
        switch annotation.shape {
        case .arrow(let from, let to, let control, let style):
            switch handle.id {
            case 0: result.shape = .arrow(from: point, to: to, control: control, style: style)
            case 1: result.shape = .arrow(from: from, to: point, control: control, style: style)
            case 2 where style == .curved: result.shape = .arrow(from: from, to: to, control: point, style: style)
            default: break
            }
        case .line(let from, let to):
            switch handle.id {
            case 0: result.shape = .line(from: point, to: to)
            case 1: result.shape = .line(from: from, to: point)
            default: break
            }
        case .rectangle(let rect, let filled):
            result.shape = .rectangle(rect: resized(rect, handle: handle.id, to: point), filled: filled)
        case .ellipse(let rect, let filled):
            result.shape = .ellipse(rect: resized(rect, handle: handle.id, to: point), filled: filled)
        case .pixelate(let rect, let blockSize):
            result.shape = .pixelate(rect: resized(rect, handle: handle.id, to: point), blockSize: blockSize)
        case .blur(let rect, let radius):
            result.shape = .blur(rect: resized(rect, handle: handle.id, to: point), radius: radius)
        case .spotlight(let rect):
            result.shape = .spotlight(rect: resized(rect, handle: handle.id, to: point))
        case .pencil, .highlighter, .text, .counter:
            break
        }
        return result
    }

    /// 描画と同じ計算で出した、文字の箱の大きさ（boxed は地の余白を含む）。
    public static func textSize(_ string: String, fontSize: Double, style: TextStyle) -> CGSize {
        AnnotationText.layout(string, fontSize: fontSize, style: style).boxSize
    }

    // MARK: - 下請け

    private static func resized(_ rect: CGRect, handle: Int, to p: CGPoint) -> CGRect {
        let r = rect.standardized
        var left = r.minX
        var right = r.maxX
        var top = r.minY
        var bottom = r.maxY
        switch handle {
        case 0: left = p.x; top = p.y
        case 1: top = p.y
        case 2: right = p.x; top = p.y
        case 3: right = p.x
        case 4: right = p.x; bottom = p.y
        case 5: bottom = p.y
        case 6: left = p.x; bottom = p.y
        case 7: left = p.x
        default: return rect
        }
        return CGRect(x: min(left, right), y: min(top, bottom), width: abs(right - left), height: abs(bottom - top))
    }

    private static func boundingRect(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func ellipsePolyline(_ r: CGRect, segments: Int = 72) -> [CGPoint] {
        (0...segments).map {
            let t = Double($0) / Double(segments) * 2 * .pi
            return CGPoint(x: r.midX + r.width / 2 * cos(t), y: r.midY + r.height / 2 * sin(t))
        }
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private static func distance(from p: CGPoint, toPolyline points: [CGPoint]) -> Double {
        guard let first = points.first else { return .infinity }
        if points.count == 1 { return hypot(p.x - first.x, p.y - first.y) }
        var best = Double.infinity
        for i in 0..<(points.count - 1) {
            best = min(best, distance(from: p, toSegment: points[i], points[i + 1]))
        }
        return best
    }

    private static func contains(triangle a: CGPoint, _ b: CGPoint, _ c: CGPoint, point p: CGPoint, margin: Double)
        -> Bool
    {
        if min(distance(from: p, toSegment: a, b), distance(from: p, toSegment: b, c), distance(from: p, toSegment: c, a))
            <= margin
        {
            return true
        }
        func side(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> Double {
            (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
        }
        let d1 = side(p, a, b)
        let d2 = side(p, b, c)
        let d3 = side(p, c, a)
        let hasNegative = d1 < 0 || d2 < 0 || d3 < 0
        let hasPositive = d1 > 0 || d2 > 0 || d3 > 0
        return !(hasNegative && hasPositive)
    }
}
