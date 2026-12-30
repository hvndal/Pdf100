import Foundation
import Testing
@testable import QPDFKit

@Suite struct GeometryTests {
    @Test(arguments: [0, 90, 180, 270]) func cornersAndRoundTrip(_ r: Int) {
        let g = PageGeometry(x: 10, y: 20, width: 200, height: 100, rotation: r)
        #expect(g.displayWidth == (r % 180 == 0 ? 200 : 100))
        // Where the page's own top left corner ends up after a clockwise turn.
        let p = g.toDisplay.apply(10, 120)
        let want: [Int: (Double, Double)] = [0: (0, 100), 90: (100, 200), 180: (200, 0), 270: (0, 0)]
        #expect(p == want[r]!)
        let back = g.toPage.apply(p.x, p.y)
        #expect(abs(back.x - 10) < 1e-9 && abs(back.y - 120) < 1e-9)
        let rect = g.pageRect(left: 5, top: 6, width: 30, height: 12)
        let f = g.fromTop(rect)
        #expect(abs(f.left - 5) < 1e-9 && abs(f.top - 6) < 1e-9 && abs(f.width - 30) < 1e-9 && abs(f.height - 12) < 1e-9)
    }
    @Test func numbers() {
        #expect(PDFNumber.text(1) == "1" && PDFNumber.text(-0.5) == "-0.5" && PDFNumber.text(0.000001) == "0" && PDFNumber.text(.nan) == "0" && PDFNumber.text(1.23456789) == "1.23457")
    }
    @Test func stampKeepsOriginalTextAndOtherPages() throws {
        let doc = try sample(pages: 2), over = try sample(pages: 1, prefix: "Over")
        doc.page(0)["/Rotate"] = doc.newInt(90)
        try doc.stamp(page: 0, with: over)
        let out = try QPDFDocument(data: doc.write())
        let first = String(decoding: out.page(0).pageContent ?? Data(), as: UTF8.self)
        #expect(first.contains("(Page 1)") && first.contains("/P1000 Do"))
        let x = out.page(0)["/Resources"]?["/XObject"]?["/P1000"]
        let drawn = String(decoding: x?.streamData() ?? Data(), as: UTF8.self)
        #expect(drawn.contains("(Over 1)"))
        let other = out.page(1)["/Resources"]?.has("/XObject") ?? false
        #expect(!other)
    }
}
