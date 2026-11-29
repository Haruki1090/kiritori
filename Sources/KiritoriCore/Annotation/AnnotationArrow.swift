import CoreGraphics
import Foundation

/// 矢印の形を決める計算。描画と当たり判定が同じ形を見るために共有する。
enum ArrowMath {
    struct Head {
        var tip: CGPoint
        var left: CGPoint
        var right: CGPoint
    }

    struct Layout {
        /// 軸の線（矢じりの手前で止める）。shaftControl があれば 2 次曲線。
        var shaftStart: CGPoint
        var shaftEnd: CGPoint
        var shaftControl: CGPoint?
        var heads: [Head]
        /// true なら矢じりを塗りつぶす。false は開いた V 字。
        var filledHeads: Bool
    }

    /// 矢じりの長さ。線の太さに比例させ、小さすぎないよう下限を持つ。
    static func headLength(lineWidth: Double) -> Double { max(lineWidth * 4.5, 14) }

    /// curved の control が nil のときの通過点：中点から垂直方向に長さの 20% ずらした点。
    static func defaultControl(from: CGPoint, to: CGPoint) -> CGPoint {
        let dx = to.x - from.x
        let dy = to.y - from.y
        return CGPoint(x: (from.x + to.x) / 2 - dy * 0.2, y: (from.y + to.y) / 2 + dx * 0.2)
    }

    /// 曲線が t=0.5 で `through` を通るようにした 2 次ベジェの制御点。
    static func quadControl(from: CGPoint, to: CGPoint, through: CGPoint) -> CGPoint {
        CGPoint(x: 2 * through.x - (from.x + to.x) / 2, y: 2 * through.y - (from.y + to.y) / 2)
    }

    static func quadPoint(_ a: CGPoint, _ q: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * a.x + 2 * u * t * q.x + t * t * b.x,
            y: u * u * a.y + 2 * u * t * q.y + t * t * b.y)
    }

    static func normalized(_ v: CGVector) -> CGVector? {
        let len = hypot(v.dx, v.dy)
        guard len > 1e-9 else { return nil }
        return CGVector(dx: v.dx / len, dy: v.dy / len)
    }

    static func layout(
        from: CGPoint, to: CGPoint, control: CGPoint?, style: ArrowStyle, lineWidth: Double
    ) -> Layout? {
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 1e-6 else { return nil }
        let dir = CGVector(dx: (to.x - from.x) / length, dy: (to.y - from.y) / length)
        let headLen = min(headLength(lineWidth: lineWidth), length * (style == .double ? 0.45 : 0.8))
        let halfWidth = headLen * 0.5

        func head(tip: CGPoint, dir: CGVector) -> Head {
            let base = CGPoint(x: tip.x - dir.dx * headLen, y: tip.y - dir.dy * headLen)
            let perp = CGVector(dx: -dir.dy, dy: dir.dx)
            return Head(
                tip: tip,
                left: CGPoint(x: base.x + perp.dx * halfWidth, y: base.y + perp.dy * halfWidth),
                right: CGPoint(x: base.x - perp.dx * halfWidth, y: base.y - perp.dy * halfWidth))
        }
        // 軸は矢じりの内側（先端から headLen の 0.8）で止め、先端から線がはみ出さないようにする。
        let inset = headLen * 0.8

        switch style {
        case .line:
            return Layout(
                shaftStart: from, shaftEnd: to, shaftControl: nil, heads: [head(tip: to, dir: dir)],
                filledHeads: false)
        case .filled:
            return Layout(
                shaftStart: from,
                shaftEnd: CGPoint(x: to.x - dir.dx * inset, y: to.y - dir.dy * inset), shaftControl: nil,
                heads: [head(tip: to, dir: dir)], filledHeads: true)
        case .double:
            return Layout(
                shaftStart: CGPoint(x: from.x + dir.dx * inset, y: from.y + dir.dy * inset),
                shaftEnd: CGPoint(x: to.x - dir.dx * inset, y: to.y - dir.dy * inset), shaftControl: nil,
                heads: [
                    head(tip: to, dir: dir), head(tip: from, dir: CGVector(dx: -dir.dx, dy: -dir.dy)),
                ], filledHeads: true)
        case .curved:
            let through = control ?? defaultControl(from: from, to: to)
            let q = quadControl(from: from, to: to, through: through)
            let endDir = normalized(CGVector(dx: to.x - q.x, dy: to.y - q.y)) ?? dir
            // 先端から inset の距離になる t を二分法で探し、そこまでの曲線を軸にする。
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<30 {
                let mid = (lo + hi) / 2
                let p = quadPoint(from, q, to, mid)
                if hypot(p.x - to.x, p.y - to.y) > inset { lo = mid } else { hi = mid }
            }
            let t = lo
            let end = quadPoint(from, q, to, t)
            let c = CGPoint(x: from.x + (q.x - from.x) * t, y: from.y + (q.y - from.y) * t)
            return Layout(
                shaftStart: from, shaftEnd: end, shaftControl: c, heads: [head(tip: to, dir: endDir)],
                filledHeads: true)
        }
    }

    /// 当たり判定・外枠用に、軸の線を折れ線にしたもの。
    static func shaftPolyline(from: CGPoint, to: CGPoint, control: CGPoint?, style: ArrowStyle, samples: Int = 24)
        -> [CGPoint]
    {
        guard style == .curved else { return [from, to] }
        let through = control ?? defaultControl(from: from, to: to)
        let q = quadControl(from: from, to: to, through: through)
        return (0...samples).map { quadPoint(from, q, to, Double($0) / Double(samples)) }
    }
}
