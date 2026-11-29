import CoreGraphics
import Foundation
import Testing

@testable import KiritoriCore

@Suite struct AnnotationGeometryTests {
    private func line() -> Annotation { annotItem(.line(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 10)), lineWidth: 4) }

    @Test func lineHitTestNearAndFar() {
        let a = line()
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 10), tolerance: 0))
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 11.9), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 13), tolerance: 0))
        #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 13), tolerance: 2))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 50, y: 40), tolerance: 5))
        #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 130, y: 10), tolerance: 5))  // 端点の先
    }

    @Test func lineBoundsIncludeStroke() {
        let b = AnnotationGeometry.bounds(of: line())
        #expect(b == CGRect(x: 8, y: 8, width: 104, height: 4))
    }

    @Test func rectangleOutlineVersusFill() {
        let rect = CGRect(x: 20, y: 20, width: 100, height: 60)
        let outline = annotItem(.rectangle(rect: rect, filled: false), lineWidth: 4)
        let filled = annotItem(.rectangle(rect: rect, filled: true), lineWidth: 4)
        let center = CGPoint(x: 70, y: 50)
        #expect(!AnnotationGeometry.hitTest(outline, at: center, tolerance: 2))  // 枠だけなら中は当たらない
        #expect(AnnotationGeometry.hitTest(filled, at: center, tolerance: 0))
        #expect(AnnotationGeometry.hitTest(outline, at: CGPoint(x: 21, y: 50), tolerance: 0))  // 枠の上
        #expect(AnnotationGeometry.hitTest(outline, at: CGPoint(x: 70, y: 19), tolerance: 2))  // 枠の外すぐ
        #expect(!AnnotationGeometry.hitTest(filled, at: CGPoint(x: 200, y: 50), tolerance: 5))
        #expect(AnnotationGeometry.bounds(of: filled) == rect)
    }

    @Test func ellipseHitTest() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        let outline = annotItem(.ellipse(rect: rect, filled: false), lineWidth: 4)
        let filled = annotItem(.ellipse(rect: rect, filled: true), lineWidth: 4)
        #expect(AnnotationGeometry.hitTest(outline, at: CGPoint(x: 99, y: 30), tolerance: 1))
        #expect(!AnnotationGeometry.hitTest(outline, at: CGPoint(x: 50, y: 30), tolerance: 1))
        #expect(AnnotationGeometry.hitTest(filled, at: CGPoint(x: 50, y: 30), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(filled, at: CGPoint(x: 2, y: 2), tolerance: 0))  // 外接矩形の隅は楕円の外
    }

    @Test func effectsHitInsideTheirRect() {
        let rect = CGRect(x: 10, y: 10, width: 50, height: 40)
        for shape in [Shape.pixelate(rect: rect, blockSize: 8), .blur(rect: rect, radius: 4), .spotlight(rect: rect)] {
            let a = annotItem(shape)
            #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 30, y: 30), tolerance: 0))
            #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 80, y: 30), tolerance: 3))
            #expect(AnnotationGeometry.bounds(of: a) == rect)
            #expect(AnnotationGeometry.handles(of: a).count == 8)
        }
    }

    @Test func textAndCounterHitInsideTheirBox() {
        let text = annotItem(.text(origin: CGPoint(x: 100, y: 100), string: "Hello", fontSize: 20, style: .plain))
        let size = AnnotationGeometry.textSize("Hello", fontSize: 20, style: .plain)
        #expect(size.width > 20 && size.height >= 20)
        #expect(AnnotationGeometry.hitTest(text, at: CGPoint(x: 100 + size.width / 2, y: 100 + size.height / 2), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(text, at: CGPoint(x: 100 + size.width + 20, y: 110), tolerance: 2))
        #expect(AnnotationGeometry.bounds(of: text) == CGRect(origin: CGPoint(x: 100, y: 100), size: size))
        #expect(AnnotationGeometry.handles(of: text).isEmpty)

        let counter = annotItem(.counter(center: CGPoint(x: 50, y: 50), number: 3), lineWidth: 5)  // 半径 20
        #expect(AnnotationGeometry.hitTest(counter, at: CGPoint(x: 65, y: 50), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(counter, at: CGPoint(x: 75, y: 50), tolerance: 2))
        #expect(AnnotationGeometry.bounds(of: counter) == CGRect(x: 30, y: 30, width: 40, height: 40))
        #expect(AnnotationGeometry.handles(of: counter).isEmpty)
    }

    @Test func textSizeGrowsWithContentAndStyle() {
        let one = AnnotationGeometry.textSize("abc", fontSize: 20, style: .plain)
        let two = AnnotationGeometry.textSize("abc\nabc", fontSize: 20, style: .plain)
        let wide = AnnotationGeometry.textSize("abcabc", fontSize: 20, style: .plain)
        let big = AnnotationGeometry.textSize("abc", fontSize: 40, style: .plain)
        let boxed = AnnotationGeometry.textSize("abc", fontSize: 20, style: .boxed)
        #expect(abs(two.height - one.height * 2) < 0.01 && abs(two.width - one.width) < 0.01)
        #expect(wide.width > one.width * 1.8)
        #expect(big.width > one.width * 1.9 && big.height > one.height * 1.9)
        #expect(boxed.width > one.width && boxed.height > one.height)
        #expect(AnnotationGeometry.textSize("", fontSize: 20, style: .plain).width == 0)
    }

    @Test func outlinedTextBoundsIncludeOutline() {
        let origin = CGPoint(x: 5, y: 5)
        let plain = annotItem(.text(origin: origin, string: "Ab", fontSize: 30, style: .plain))
        let outlined = annotItem(.text(origin: origin, string: "Ab", fontSize: 30, style: .outlined))
        let p = AnnotationGeometry.bounds(of: plain)
        let o = AnnotationGeometry.bounds(of: outlined)
        #expect(o.minX < p.minX && o.maxY > p.maxY)
    }

    @Test func pencilAndHighlighterHitNearThePath() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 50)]
        let pencil = annotItem(.pencil(points: points), lineWidth: 4)
        #expect(AnnotationGeometry.hitTest(pencil, at: CGPoint(x: 25, y: 1), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(pencil, at: CGPoint(x: 25, y: 30), tolerance: 3))
        #expect(AnnotationGeometry.bounds(of: pencil) == CGRect(x: -2, y: -2, width: 54, height: 54))
        let highlighter = annotItem(.highlighter(points: points), lineWidth: 4)  // 太さ 24
        #expect(AnnotationGeometry.hitTest(highlighter, at: CGPoint(x: 25, y: 10), tolerance: 0))
        #expect(AnnotationGeometry.bounds(of: highlighter) == CGRect(x: -12, y: -12, width: 74, height: 74))
        #expect(AnnotationGeometry.handles(of: pencil).isEmpty)
        #expect(!AnnotationGeometry.hitTest(annotItem(.pencil(points: [])), at: .zero, tolerance: 5))
    }

    @Test func arrowHitAndBounds() {
        let from = CGPoint(x: 0, y: 100)
        let to = CGPoint(x: 200, y: 100)
        for style in ArrowStyle.allCases {
            let a = annotItem(.arrow(from: from, to: to, control: nil, style: style), lineWidth: 4)
            let b = AnnotationGeometry.bounds(of: a)
            #expect(b.contains(from) && b.contains(to), "\(style)")
            if style == .curved {
                #expect(b.minY < 100 || b.maxY > 100)  // 曲がる分だけ外枠も縦に広がる
                #expect(AnnotationGeometry.handles(of: a).count == 3)
            } else {
                #expect(AnnotationGeometry.hitTest(a, at: CGPoint(x: 100, y: 101), tolerance: 0), "\(style)")
                #expect(!AnnotationGeometry.hitTest(a, at: CGPoint(x: 100, y: 130), tolerance: 3), "\(style)")
                #expect(AnnotationGeometry.handles(of: a).count == 2)
            }
        }
        // 矢じりの近くも当たる（頭の長さ 18・半幅 9。x=185 では半幅 7.5 なので、軸から 6px 離れていても内側）
        let filled = annotItem(.arrow(from: from, to: to, control: nil, style: .filled), lineWidth: 4)
        #expect(AnnotationGeometry.hitTest(filled, at: CGPoint(x: 185, y: 106), tolerance: 0))
        #expect(!AnnotationGeometry.hitTest(filled, at: CGPoint(x: 185, y: 110), tolerance: 0))  // 矢じりの外
    }

    @Test func curvedArrowPassesThroughControl() {
        let from = CGPoint(x: 0, y: 0)
        let to = CGPoint(x: 100, y: 0)
        let control = CGPoint(x: 50, y: 40)
        let a = annotItem(.arrow(from: from, to: to, control: control, style: .curved), lineWidth: 2)
        #expect(AnnotationGeometry.hitTest(a, at: control, tolerance: 1))  // 曲線は control を通る
        #expect(AnnotationGeometry.handles(of: a)[2].point == control)
        // nil なら中点から長さの 20% ずらした点
        let auto = annotItem(.arrow(from: from, to: to, control: nil, style: .curved), lineWidth: 2)
        let handle = AnnotationGeometry.handles(of: auto)[2].point
        #expect(abs(handle.x - 50) < 1e-9 && abs(abs(handle.y) - 20) < 1e-9)
        #expect(AnnotationGeometry.hitTest(auto, at: handle, tolerance: 1))
    }

    @Test func translatedMovesEveryShape() {
        let delta = CGVector(dx: 7, dy: -3)
        let shapes: [Shape] = [
            .arrow(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4), control: CGPoint(x: 5, y: 6), style: .curved),
            .arrow(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4), control: nil, style: .filled),
            .line(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4)),
            .rectangle(rect: CGRect(x: 1, y: 2, width: 3, height: 4), filled: true),
            .ellipse(rect: CGRect(x: 1, y: 2, width: 3, height: 4), filled: false),
            .pencil(points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]),
            .highlighter(points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]),
            .text(origin: CGPoint(x: 1, y: 2), string: "a", fontSize: 12, style: .boxed),
            .counter(center: CGPoint(x: 1, y: 2), number: 4),
            .pixelate(rect: CGRect(x: 1, y: 2, width: 3, height: 4), blockSize: 5),
            .blur(rect: CGRect(x: 1, y: 2, width: 3, height: 4), radius: 5),
            .spotlight(rect: CGRect(x: 1, y: 2, width: 3, height: 4)),
        ]
        for shape in shapes {
            let a = annotItem(shape)
            let moved = AnnotationGeometry.translated(a, by: delta)
            #expect(moved.id == a.id && moved.color == a.color && moved.lineWidth == a.lineWidth)
            #expect(moved != a)
            let before = AnnotationGeometry.bounds(of: a)
            let after = AnnotationGeometry.bounds(of: moved)
            #expect(abs(after.minX - before.minX - 7) < 1e-9 && abs(after.minY - before.minY + 3) < 1e-9)
            #expect(abs(after.width - before.width) < 1e-9)
            #expect(AnnotationGeometry.translated(moved, by: CGVector(dx: -7, dy: 3)) == a)
        }
    }

    @Test func rectangleHandlesAreEightPointsOnTheRect() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        let handles = AnnotationGeometry.handles(of: annotItem(.rectangle(rect: rect, filled: false)))
        #expect(handles.count == 8)
        #expect(Set(handles.map(\.id)).count == 8)
        #expect(handles.map(\.point).contains(CGPoint(x: 10, y: 20)))
        #expect(handles.map(\.point).contains(CGPoint(x: 110, y: 80)))
        #expect(handles.map(\.point).contains(CGPoint(x: 60, y: 20)))
        #expect(handles.map(\.point).contains(CGPoint(x: 10, y: 50)))
    }

    @Test func movingCornerAndEdgeHandles() throws {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        let a = annotItem(.rectangle(rect: rect, filled: true))
        let handles = AnnotationGeometry.handles(of: a)
        let bottomRight = try #require(handles.first { $0.point == CGPoint(x: 110, y: 80) })
        let top = try #require(handles.first { $0.point == CGPoint(x: 60, y: 20) })

        let grown = AnnotationGeometry.moving(bottomRight, of: a, to: CGPoint(x: 150, y: 100))
        #expect(grown.shape == .rectangle(rect: CGRect(x: 10, y: 20, width: 140, height: 80), filled: true))
        let edge = AnnotationGeometry.moving(top, of: a, to: CGPoint(x: 999, y: 5))  // 上辺は y だけ動く
        #expect(edge.shape == .rectangle(rect: CGRect(x: 10, y: 5, width: 100, height: 75), filled: true))
        #expect(grown.id == a.id)
    }

    @Test func movingHandleAcrossTheOppositeSideNormalizesRect() throws {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        for make in [
            { Shape.rectangle(rect: $0, filled: false) }, { Shape.ellipse(rect: $0, filled: true) },
            { Shape.pixelate(rect: $0, blockSize: 8) }, { Shape.blur(rect: $0, radius: 3) }, { Shape.spotlight(rect: $0) },
        ] as [(CGRect) -> Shape] {
            let a = annotItem(make(rect))
            let topLeft = try #require(AnnotationGeometry.handles(of: a).first { $0.point == CGPoint(x: 10, y: 20) })
            // 左上を、右下より先（右・下）へ引っ張る
            let moved = AnnotationGeometry.moving(topLeft, of: a, to: CGPoint(x: 160, y: 120))
            let result = AnnotationGeometry.bounds(of: moved)
            #expect(result == CGRect(x: 110, y: 80, width: 50, height: 40))
            #expect(result.width > 0 && result.height > 0)
            // 上辺を下辺の先へ
            let top = try #require(AnnotationGeometry.handles(of: a).first { $0.point == CGPoint(x: 60, y: 20) })
            let flipped = AnnotationGeometry.bounds(of: AnnotationGeometry.moving(top, of: a, to: CGPoint(x: 0, y: 100)))
            #expect(flipped == CGRect(x: 10, y: 80, width: 100, height: 20))
        }
    }

    @Test func movingLineAndArrowEndpoints() throws {
        let a = annotItem(.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 10, y: 10)))
        let handles = AnnotationGeometry.handles(of: a)
        #expect(handles.map(\.point) == [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)])
        #expect(AnnotationGeometry.moving(handles[1], of: a, to: CGPoint(x: 50, y: 5)).shape == .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 50, y: 5)))
        #expect(AnnotationGeometry.moving(handles[0], of: a, to: CGPoint(x: -5, y: 5)).shape == .line(from: CGPoint(x: -5, y: 5), to: CGPoint(x: 10, y: 10)))

        let arrow = annotItem(.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), control: nil, style: .curved))
        let ah = AnnotationGeometry.handles(of: arrow)
        #expect(ah.count == 3)
        let moved = AnnotationGeometry.moving(ah[2], of: arrow, to: CGPoint(x: 50, y: -30))
        #expect(moved.shape == .arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), control: CGPoint(x: 50, y: -30), style: .curved))
        // control は curved のときだけ
        let straight = annotItem(.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), control: nil, style: .filled))
        #expect(AnnotationGeometry.handles(of: straight).count == 2)
        #expect(AnnotationGeometry.moving(Handle(id: 2, point: .zero), of: straight, to: CGPoint(x: 1, y: 1)) == straight)
    }

    @Test func unknownHandleLeavesAnnotationAsIs() {
        let a = annotItem(.rectangle(rect: CGRect(x: 0, y: 0, width: 10, height: 10), filled: true))
        #expect(AnnotationGeometry.moving(Handle(id: 99, point: .zero), of: a, to: CGPoint(x: 5, y: 5)) == a)
        let text = annotItem(.text(origin: .zero, string: "x", fontSize: 12, style: .plain))
        #expect(AnnotationGeometry.moving(Handle(id: 0, point: .zero), of: text, to: CGPoint(x: 5, y: 5)) == text)
    }
}
