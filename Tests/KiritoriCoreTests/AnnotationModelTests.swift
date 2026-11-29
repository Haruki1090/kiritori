import CoreGraphics
import Foundation
import Testing

@testable import KiritoriCore

@Suite struct AnnotationModelTests {
    /// 全種類の Shape（arrow は 4 スタイル、text は 3 スタイル）を入れた文書。
    static func fullDocument() -> AnnotationDocument {
        let id = { UUID() }
        var items: [Annotation] = []
        for (i, style) in ArrowStyle.allCases.enumerated() {
            items.append(
                Annotation(
                    id: id(),
                    shape: .arrow(
                        from: CGPoint(x: 1.5, y: 2), to: CGPoint(x: 100.25, y: 50 + Double(i)),
                        control: style == .curved ? CGPoint(x: 40, y: 80.5) : nil, style: style),
                    color: .red, lineWidth: 4))
        }
        // control が nil の curved も
        items.append(
            annotItem(.arrow(from: .zero, to: CGPoint(x: 10, y: 10), control: nil, style: .curved)))
        items += [
            annotItem(.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 5, y: 9)), color: .orange, lineWidth: 2),
            annotItem(.rectangle(rect: CGRect(x: 10, y: 20, width: 30, height: 40), filled: false), color: .yellow),
            annotItem(.rectangle(rect: CGRect(x: 10, y: 20, width: 30, height: 40), filled: true), color: .green),
            annotItem(.ellipse(rect: CGRect(x: 1, y: 2, width: 3, height: 4), filled: true), color: .blue),
            annotItem(.ellipse(rect: CGRect(x: 1, y: 2, width: 3, height: 4), filled: false), color: .purple),
            annotItem(.pencil(points: [CGPoint(x: 1, y: 1), CGPoint(x: 2.5, y: 3), CGPoint(x: 9, y: 4)]), color: .black),
            annotItem(.highlighter(points: [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 6)]), color: .yellow, lineWidth: 3),
            annotItem(.counter(center: CGPoint(x: 70, y: 70), number: 12), color: .red),
            annotItem(.pixelate(rect: CGRect(x: 0, y: 0, width: 50, height: 50), blockSize: 12)),
            annotItem(.blur(rect: CGRect(x: 5, y: 5, width: 60, height: 40), radius: 7.5)),
            annotItem(.spotlight(rect: CGRect(x: 20, y: 20, width: 100, height: 60))),
        ]
        for style in TextStyle.allCases {
            items.append(
                annotItem(.text(origin: CGPoint(x: 3, y: 4), string: "日本語 abc\n2行目 \"q\"", fontSize: 24.5, style: style)))
        }
        return AnnotationDocument(
            canvasSize: CGSize(width: 1600, height: 1000), crop: CGRect(x: 10, y: 20, width: 300, height: 200),
            items: items)
    }

    @Test func allShapesRoundTrip() throws {
        let document = Self.fullDocument()
        let data = try document.encoded()
        let decoded = try AnnotationDocument.decode(data)
        #expect(decoded == document)
        // 全種類が入っていることの確認
        let kinds = Set(document.items.map { String(describing: $0.shape).prefix(while: { $0 != "(" }) })
        #expect(kinds.count == 11)
        #expect(Set(ArrowStyle.allCases.map(\.rawValue)) == ["filled", "line", "double", "curved"])
    }

    @Test func nilCropRoundTrips() throws {
        let document = AnnotationDocument(canvasSize: CGSize(width: 10, height: 20))
        #expect(try AnnotationDocument.decode(document.encoded()) == document)
        #expect(document.version == 1)
    }

    @Test func encodingIsStable() throws {
        let document = Self.fullDocument()
        #expect(try document.encoded() == document.encoded())
    }

    @Test func rejectsNewerVersion() throws {
        var document = AnnotationDocument(canvasSize: CGSize(width: 1, height: 1))
        document.version = 2
        let data = try JSONEncoder().encode(document)
        #expect(throws: AnnotationDocumentError.unsupportedVersion(2)) { try AnnotationDocument.decode(data) }
    }

    @Test func presetColors() {
        #expect(RGBAColor.red == RGBAColor(r: 1, g: 59.0 / 255, b: 48.0 / 255))
        #expect(RGBAColor.presets.count == 8)
        #expect(RGBAColor.white.isLight && !RGBAColor.black.isLight)
        let c = RGBAColor.blue.cgColor
        #expect(c.alpha == 1 && c.numberOfComponents == 4)
    }
}
