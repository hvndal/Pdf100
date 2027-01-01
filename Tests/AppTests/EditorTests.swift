import Foundation
import Testing
import ToolModel
#if canImport(UIKit)
import PDFKit
import UIKit
#endif
@testable import PDF100

private typealias P = PageMark.Point
private typealias R = PageMark.Rect
private func near(_ a: Double, _ b: Double, _ by: Double = 0.01) -> Bool { abs(a - b) <= by }
private func near(_ a: P, _ b: P, _ by: Double = 0.01) -> Bool { near(a.x, b.x, by) && near(a.y, b.y, by) }
private func near(_ a: R, _ b: R, _ by: Double = 0.01) -> Bool { near(a.x, b.x, by) && near(a.y, b.y, by) && near(a.width, b.width, by) && near(a.height, b.height, by) }
private let a4 = CGSize(width: 595, height: 842)

@Suite struct PageSpaceTests {
    @Test func fitsAndCentersThePage() {
        let s = PageSpace(page: CGSize(width: 100, height: 200), view: CGSize(width: 232, height: 232), margin: 16)
        #expect(near(Double(s.scale), 1))
        #expect(s.frame == CGRect(x: 66, y: 16, width: 100, height: 200))
        #expect(near(s.toPage(CGPoint(x: 66, y: 16)), P(0, 0)))
        #expect(s.toView(P(100, 200)) == CGPoint(x: 166, y: 216))
    }
    @Test func goesThereAndBackAtAnyZoom() {
        var s = PageSpace(page: a4, view: CGSize(width: 393, height: 420))
        for step in 0..<6 {
            s.magnify(by: 1.6, around: CGPoint(x: 80 + step * 40, y: 300)); s.pan(by: CGPoint(x: -20, y: 35))
            let r = R(x: 72, y: 90, width: 140, height: 33)
            #expect(near(s.toPage(s.toView(r)), r))
            #expect(near(s.toPage(length: s.toView(r).width), 140))
        }
    }
    @Test func zoomKeepsThePlaceUnderTheFingers() {
        var s = PageSpace(page: a4, view: CGSize(width: 393, height: 600))
        let spot = CGPoint(x: 200, y: 280), before = s.toPage(spot)
        s.magnify(by: 3, around: spot)
        #expect(near(Double(s.zoom), 3))
        #expect(near(s.toPage(spot), before, 0.1))
    }
    @Test func zoomStopsAtItsLimitsAndIgnoresNonsense() {
        var s = PageSpace(page: a4, view: CGSize(width: 393, height: 600))
        s.magnify(by: 100, around: .zero); #expect(s.zoom == PageSpace.zoomRange.upperBound)
        s.magnify(by: 0.0001, around: .zero); #expect(s.zoom == 1)
        s.magnify(by: .nan, around: .zero); s.magnify(by: -2, around: .zero); #expect(s.zoom == 1)
        #expect(s.shift == .zero)
    }
    @Test func thePageCantBePushedAway() {
        var s = PageSpace(page: a4, view: CGSize(width: 393, height: 600))
        s.pan(by: CGPoint(x: 5000, y: 5000)); #expect(s.shift == .zero)
        s.magnify(by: 4, around: CGPoint(x: 196, y: 300)); s.pan(by: CGPoint(x: 5000, y: -5000))
        #expect(near(Double(s.frame.minX), 16)); #expect(near(Double(s.frame.maxY), 584))
        #expect(s.visible != nil)
    }
    @Test func revealsALineAboveTheKeyboard() {
        var s = PageSpace(page: a4, view: CGSize(width: 393, height: 600))
        s.magnify(by: 2, around: .zero); s.resize(to: CGSize(width: 393, height: 250))
        let line = R(x: 300, y: 800, width: 120, height: 14)
        s.reveal(line)
        let box = s.toView(line)
        #expect(box.maxY <= 250 - 23.9 && box.minY >= 0 && box.maxX <= 393)
    }
    @Test func emptySizesDontBreakTheMaths() {
        let s = PageSpace(page: .zero, view: .zero)
        #expect(s.scale > 0 && s.visible == nil)
    }
    @Test(arguments: [0, 90, 180, 270, -90, 450]) func pageCoordinatesGoBothWays(_ rotation: Int) {
        let f = PageFrame(box: CGRect(x: 20, y: 30, width: 400, height: 600), rotation: rotation)
        let r = CGRect(x: 60, y: 500, width: 100, height: 20)
        let back = f.user(f.display(r))
        #expect(abs(back.minX - r.minX) < 0.001 && abs(back.minY - r.minY) < 0.001 && abs(back.width - r.width) < 0.001 && abs(back.height - r.height) < 0.001)
    }
    @Test func turnedPagesLandWherePeopleSeeThem() {
        // The bottom left corner of the unturned page.
        let corner = CGPoint(x: 20, y: 30)
        func seen(_ r: Int) -> P { PageFrame(box: CGRect(x: 20, y: 30, width: 400, height: 600), rotation: r).display(corner) }
        #expect(seen(0) == P(0, 600)); #expect(seen(90) == P(0, 0)); #expect(seen(180) == P(400, 0)); #expect(seen(270) == P(600, 400))
        #expect(PageFrame(box: CGRect(x: 0, y: 0, width: 400, height: 600), rotation: 90).size == CGSize(width: 600, height: 400))
    }
}

@Suite struct UndoStackTests {
    @Test func stepsBackAndForth() {
        var u = UndoStack(0)
        u.change { $0 = 1 }; u.change { $0 = 2 }
        u.undo(); #expect(u.value == 1)
        u.undo(); #expect(u.value == 0)
        let more = u.undo(); #expect(!more && !u.canUndo)
        u.redo(); #expect(u.value == 1)
        u.change { $0 = 9 }
        #expect(!u.canRedo, "A new change replaces what was undone")
        u.undo(); #expect(u.value == 1)
    }
    @Test func nothingChangedIsNotAStep() { var u = UndoStack([1]); let changed = u.change { $0 = [1] }; #expect(!changed && !u.canUndo) }
    @Test func amendJoinsTheLastStep() {
        var u = UndoStack(0)
        u.change { $0 = 1 }; u.amend { $0 = 5 }
        #expect(u.value == 5); u.undo(); #expect(u.value == 0)
        u.change { $0 = 3 }; u.amend { $0 = 0 }
        #expect(!u.canUndo, "A step that was taken back entirely leaves nothing to undo")
    }
    @Test func forgetsTheOldest() { var u = UndoStack(0, limit: 3); for i in 1...10 { u.change { $0 = i } }; while u.undo() {}; #expect(u.value == 7) }
}

@Suite struct InkBrushTests {
    @Test func fastStrokesAreThinner() {
        func line(_ step: Double) -> [InkBrush.Touch] { (0..<30).map { InkBrush.Touch(x: Double($0) * step, y: 0, time: Double($0) / 120) } }
        func middle(_ d: [InkBrush.Dab]) -> Double { d[d.count / 2].width }
        let slow = InkBrush.signature(line(1.5)), fast = InkBrush.signature(line(16))
        #expect(middle(fast) < middle(slow) - 1)
        #expect((slow + fast).allSatisfy { $0.width > 0 && $0.width <= 4.2 })
    }
    @Test func widthNeverJumps() {
        let t = (0..<60).map { (i: Int) -> InkBrush.Touch in
            let step: Double = i % 7 == 0 ? 9 : 3
            return InkBrush.Touch(x: Double(i) * step, y: sin(Double(i) / 5) * 40, time: Double(i) / 120)
        }
        let d = InkBrush.signature(t)
        #expect(zip(d, d.dropFirst()).allSatisfy { abs($0.width - $1.width) < 0.8 })
    }
    @Test func aTapIsADot() {
        #expect(InkBrush.signature([InkBrush.Touch(x: 5, y: 5, time: 0)]).count == 1)
        #expect(InkBrush.signature([]).isEmpty)
    }
    @Test func smoothingKeepsTheEndsAndTheCorners() {
        let points = [P(0, 0), P(10, 0), P(20, 15), P(40, 15)], s = InkBrush.smooth(points)
        #expect(s.first == points.first); #expect(near(s[s.count - 1], points[3]))
        for p in points { #expect(s.contains { hypot($0.x - p.x, $0.y - p.y) < 0.8 }) }
        #expect(zip(s, s.dropFirst()).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 2.5 })
    }
    @Test func boundsIncludeTheLineWidth() {
        #expect(InkBrush.bounds([[InkBrush.Dab(x: 10, y: 10, width: 4), InkBrush.Dab(x: 30, y: 12, width: 2)]]) == R(x: 8, y: 8, width: 23, height: 5))
        #expect(InkBrush.bounds([]) == nil)
    }
}

@Suite struct SnapperTests {
    private let box = R(x: 100, y: 300, width: 160, height: 50)
    @Test func aSignatureRestsOnTheLine() {
        let s = Snapper(page: a4, lines: [RuledLine(x: 80, y: 356, length: 220)]).snap(box, reach: 6)
        #expect(s.dy == 6); #expect(s.guides == [Snapper.Guide(kind: .ruled, at: 356, from: 80, to: 300)])
    }
    @Test func aLineSomewhereElseIsIgnored() {
        #expect(Snapper(page: a4, lines: [RuledLine(x: 400, y: 352, length: 150)]).snap(box, reach: 6).guides.isEmpty)
    }
    @Test func snapsToTheMiddleAndToOtherMarks() {
        let middle = Snapper(page: a4).snap(R(x: 220, y: 100, width: 160, height: 50), reach: 6)
        #expect(near(middle.dx, -2.5) && middle.dy == 0)
        let beside = Snapper(page: a4, others: [R(x: 104, y: 500, width: 90, height: 20)]).snap(box, reach: 6)
        #expect(beside.dx == 4)
    }
    @Test func theNearestWins() {
        let s = Snapper(page: a4, others: [R(x: 105, y: 600, width: 10, height: 10), R(x: 98, y: 600, width: 10, height: 10)]).snap(box, reach: 6)
        #expect(s.dx == -2)
    }
    @Test func findsTheLineToSignOnButNotTheText() {
        let w = 400, h = 200
        var g = [UInt8](repeating: 255, count: w * h)
        for x in 40..<220 { g[120 * w + x] = 0; g[121 * w + x] = 30 }
        // A black block, a row of dots and a short dash.
        for y in 20..<60 { for x in 40..<300 { g[y * w + x] = 0 } }
        for x in stride(from: 40, to: 300, by: 3) { g[160 * w + x] = 0 }
        for x in 300..<320 { g[180 * w + x] = 0 }
        #expect(LineFinder.lines(gray: g, width: w, height: h) == [RuledLine(x: 40, y: 120, length: 180)])
        #expect(LineFinder.lines(gray: [], width: w, height: h).isEmpty)
    }
}

@Suite struct MarkGeometryTests {
    private func mark(_ kind: PageMark.Kind, _ r: R = R(x: 100, y: 100, width: 200, height: 80), turn: Double = 0) -> PageMark { PageMark(page: 0, rect: r, kind: kind, rotation: turn) }

    @Test func aLineKeepsItsDirection() {
        for (a, b) in [(P(10, 10), P(90, 70)), (P(90, 70), P(10, 10)), (P(10, 70), P(90, 10)), (P(50, 90), P(50, 10))] {
            let l = MarkGeometry.line(from: a, to: b), e = MarkGeometry.ends(mark(.shape(.arrow, lineWidth: 2, filled: false), l.rect, turn: l.rotation))
            #expect(near(e.start, a) && near(e.end, b))
        }
    }
    @Test func hitsFollowTheTurn() {
        let m = mark(.image(Data()), turn: 90)
        #expect(MarkGeometry.hits(m, P(200, 230), reach: 4)); #expect(!MarkGeometry.hits(m, P(290, 140), reach: 4))
    }
    @Test func aBigFrameCanBeReachedThrough() {
        let hollow = mark(.shape(.rectangle, lineWidth: 2, filled: false)), solid = mark(.shape(.rectangle, lineWidth: 2, filled: true))
        #expect(!MarkGeometry.hits(hollow, P(200, 140), reach: 10)); #expect(MarkGeometry.hits(hollow, P(101, 140), reach: 10)); #expect(MarkGeometry.hits(solid, P(200, 140), reach: 10))
    }
    @Test func movingTakesTheContentsAlong() {
        let ink = mark(.ink([PageMark.Stroke(points: [P(100, 100), P(300, 180)], width: 3)]))
        #expect(MarkGeometry.moved(ink, 10, -5).kind == .ink([PageMark.Stroke(points: [P(110, 95), P(310, 175)], width: 3)]))
        #expect(MarkGeometry.moved(mark(.highlight([R(x: 1, y: 1, width: 5, height: 5)])), 2, 3).kind == .highlight([R(x: 3, y: 4, width: 5, height: 5)]))
    }
    @Test(arguments: [0.0, 30, 90, 200]) func theOtherCornerStaysPut(_ turn: Double) {
        let r = R(x: 100, y: 100, width: 200, height: 80)
        for c in MarkGeometry.Corner.allCases {
            let from = MarkGeometry.corner(c, of: r, rotation: turn), held = MarkGeometry.corner(c.opposite, of: r, rotation: turn)
            let n = MarkGeometry.resized(r, rotation: turn, corner: c, to: P(from.x + 12, from.y + 7), keepsShape: true)
            #expect(near(MarkGeometry.corner(c.opposite, of: n, rotation: turn), held))
            #expect(near(n.width / n.height, 2.5))
        }
    }
    @Test func freeResizeFollowsTheFingerAndStopsAtTheMinimum() {
        let r = R(x: 100, y: 100, width: 200, height: 80)
        #expect(near(MarkGeometry.resized(r, rotation: 0, corner: .bottomRight, to: P(250, 300), keepsShape: false), R(x: 100, y: 100, width: 150, height: 200)))
        #expect(near(MarkGeometry.resized(r, rotation: 0, corner: .bottomRight, to: P(0, 0), keepsShape: false), R(x: 100, y: 100, width: 12, height: 12)))
    }
    @Test func scalingText() {
        let t = MarkGeometry.scaled(mark(.text("Hi", size: 12, bold: false, font: "sans")), by: 2)
        #expect(t.kind == .text("Hi", size: 24, bold: false, font: "sans")); #expect(near(t.rect, R(x: 0, y: 60, width: 400, height: 160)))
        #expect(MarkGeometry.scaled(mark(.check, R(x: 0, y: 0, width: 16, height: 16)), by: 0.01).rect.width == 8)
    }
    @Test func turnsSnapToRightAngles() {
        #expect(MarkGeometry.tidy(3) == 0); #expect(MarkGeometry.tidy(-2) == 0); #expect(MarkGeometry.tidy(357) == 0); #expect(MarkGeometry.tidy(88) == 90); #expect(MarkGeometry.tidy(-45) == 315)
    }
    @Test func aMarkCantBeLost() {
        let m = MarkGeometry.kept(MarkGeometry.moved(mark(.check), 5000, -5000), on: a4)
        #expect(near(m.rect.x, 595 - 16) && near(m.rect.maxY, 16))
        #expect(MarkGeometry.kept(mark(.check), on: a4) == mark(.check) || MarkGeometry.kept(mark(.check), on: a4).rect == mark(.check).rect)
    }
    @Test func copiesKeepTheirPlaceOnAnotherSize() {
        let m = mark(.image(Data([1])), R(x: 395, y: 742, width: 100, height: 50)), c = MarkGeometry.copy(m, to: 3, from: a4, size: CGSize(width: 1190, height: 1684))
        #expect(c.page == 3 && c.id != m.id && c.rect.width == 100); #expect(near(c.rect.center, P(890, 1534)))
        #expect(MarkGeometry.copy(m, to: 1, from: a4, size: CGSize(width: 50, height: 50)).rect.width <= 50)
    }
    /// A photo that became a page can be 3000 points wide. A signature of the usual size would be a speck there.
    @Test func hugePagesGetLargerThings() {
        for paper in [a4, CGSize(width: 842, height: 595), CGSize(width: 612, height: 792), CGSize(width: 842, height: 1191)] { #expect(MarkGeometry.unit(paper) == 1, "Real paper keeps real sizes") }
        let photo = CGSize(width: 3024, height: 4032)
        #expect(near(MarkGeometry.unit(photo), 3024.0 / 612)); #expect(MarkGeometry.unit(.zero) == 1)
        let m = mark(.text("Hi", size: 14 * MarkGeometry.unit(photo), bold: false, font: "sans"), R(x: 1000, y: 1000, width: 200, height: 80)), c = MarkGeometry.copy(m, to: 1, from: photo, size: a4)
        guard case let .text(_, size, _, _) = c.kind else { Issue.record("No text"); return }
        #expect(near(size, 14), "Copied to a normal page it has a normal size again")
        guard case let .text(_, big, _, _) = MarkGeometry.scaled(m, by: 8).kind else { Issue.record("No text"); return }
        #expect(near(big, 14 * 8 * MarkGeometry.unit(photo)))
    }
}

@Suite struct CropMathTests {
    private let full = R(x: 0, y: 0, width: 595, height: 842)
    @Test func cornersAndSides() {
        let r = CropMath.dragged(full, .topLeft, by: P(50, 60), page: a4, ratio: nil)
        #expect(r == R(x: 50, y: 60, width: 545, height: 782))
        #expect(CropMath.dragged(r, .right, by: P(-45, 999), page: a4, ratio: nil) == R(x: 50, y: 60, width: 500, height: 782))
    }
    @Test func staysOnThePageAndNeverCollapses() {
        for h in CropMath.Handle.allCases { for d in [P(-9999, -9999), P(9999, 9999), P(9999, -9999)] { for ratio in [nil, 1.0, 0.7, 2.0] {
            let r = CropMath.dragged(R(x: 100, y: 200, width: 300, height: 300), h, by: d, page: a4, ratio: ratio)
            #expect(r.x >= -0.001 && r.y >= -0.001 && r.maxX <= 595.001 && r.maxY <= 842.001, "\(h) \(d) \(String(describing: ratio))")
            #expect(r.width > 20 && r.height > 20)
            if let ratio { #expect(near(r.width / r.height, ratio)) }
        } } }
    }
    @Test func presetsFillThePage() {
        #expect(CropMath.shaped(full, ratio: 1, page: a4) == R(x: 0, y: 123.5, width: 595, height: 595))
        let wide = CropMath.presets(page: CGSize(width: 842, height: 595)).first { $0.id == "a4" }
        #expect((wide?.ratio ?? 0) > 1, "A sideways page gets sideways shapes")
    }
    @Test func grabsTheNearestHandle() {
        let r = R(x: 100, y: 100, width: 300, height: 300)
        #expect(CropMath.handle(at: P(95, 104), of: r, reach: 20) == .topLeft); #expect(CropMath.handle(at: P(250, 398), of: r, reach: 20) == .bottom)
        #expect(CropMath.handle(at: P(250, 250), of: r, reach: 20) == nil); #expect(CropMath.handle(at: P(10, 250), of: r, reach: 20) == nil)
    }
    @Test func movingAndInset() {
        #expect(CropMath.moved(R(x: 100, y: 100, width: 300, height: 300), by: P(900, -900), page: a4) == R(x: 295, y: 0, width: 300, height: 300))
        #expect(CropMath.inset(full, by: 10, page: a4) == R(x: 10, y: 10, width: 575, height: 822)); #expect(CropMath.inset(full, by: 400, page: a4) == full)
        #expect(!CropMath.cuts(full, page: a4)); #expect(CropMath.cuts(CropMath.inset(full, by: 2, page: a4), page: a4))
    }
}

@Suite struct TextPickTests {
    @Test func wordsOnOneLineBecomeOneBox() {
        let r = TextPick.lines([R(x: 80, y: 100, width: 40, height: 12), R(x: 30, y: 101, width: 45, height: 12), R(x: 30, y: 116, width: 90, height: 12), R(x: 0, y: 0, width: 0, height: 12)])
        #expect(r == [R(x: 30, y: 100, width: 90, height: 13), R(x: 30, y: 116, width: 90, height: 12)])
    }
    @Test func columnsStayApart() { #expect(TextPick.lines([R(x: 30, y: 100, width: 100, height: 12), R(x: 320, y: 100, width: 100, height: 12)]).count == 2) }
    @Test func findsOnlyNewMatches() {
        let a = R(x: 10, y: 10, width: 30, height: 10), b = R(x: 100, y: 10, width: 30, height: 10)
        #expect(TextPick.fresh([a, b], notIn: [R(x: 0, y: 0, width: 60, height: 40)]) == [b])
    }
    @Test func paperAndInkColors() throws {
        var px: [UInt8] = []
        for i in 0..<1000 { px += i % 8 == 0 ? [20, 40, 160, 255] : i % 8 == 1 ? [140, 145, 200, 255] : [250, 248, 240, 255] }
        let c = try #require(ColorSample.paperAndInk(rgba: px))
        #expect(c.paper == "#FAF8F0" && c.ink == "#1428A0")
        #expect(ColorSample.paperAndInk(rgba: [UInt8](repeating: 255, count: 400))?.ink == "#1B1A1C"); #expect(ColorSample.paperAndInk(rgba: []) == nil)
    }
}

@Suite struct InkMaskTests {
    /// A photo of paper that gets darker to the right, with a pen line, some dust and the table showing at the left edge.
    private func photo(ink: Bool = true) -> [UInt8] {
        let w = 300, h = 160
        var g = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            var v = 235 - Double(x) * 0.35
            if x < 12 { v = 60 }
            if ink, x > 60, x < 240, abs(Double(y) - 80 - sin(Double(x) / 14) * 20) < 2.5 { v *= 0.3 }
            if x == 150, y == 20 { v = 40 }
            g[y * w + x] = UInt8(v)
        } }
        return g
    }
    @Test func onlyTheInkIsLeft() throws {
        let r = try #require(InkMask.extract(gray: photo(), width: 300, height: 160))
        #expect((175...195).contains(r.width) && (40...60).contains(r.height), "\(r.width) x \(r.height)")
        let solid = Double(r.alpha.filter { $0 > 128 }.count) / Double(r.alpha.count)
        #expect(solid > 0.05 && solid < 0.25); #expect(r.alpha[0] == 0)
        // The far end lies in shadow, yet is as dark as the near end.
        #expect((0..<r.height).contains { r.alpha[$0 * r.width + r.width - 8] > 200 })
    }
    @Test func emptyPaperHasNoInk() { #expect(InkMask.extract(gray: photo(ink: false), width: 300, height: 160) == nil); #expect(InkMask.extract(gray: [], width: 0, height: 0) == nil) }
}

@Suite struct ScanMathTests {
    private func quad(_ dx: Double = 0) -> ScanQuad { ScanQuad(topLeft: CGPoint(x: 0.1 + dx, y: 0.1), topRight: CGPoint(x: 0.9 + dx, y: 0.12), bottomRight: CGPoint(x: 0.88 + dx, y: 0.9), bottomLeft: CGPoint(x: 0.12 + dx, y: 0.88)) }
    @Test func cornersFindTheirPlace() {
        for n in 0..<4 { let c = quad().corners; #expect(ScanQuad(corners: (0..<4).map { c[($0 + n) % 4] }) == quad()) }
        #expect(ScanQuad(corners: quad().corners.reversed()) == quad()); #expect(ScanQuad(corners: []) == nil)
    }
    @Test func shapeChecks() {
        #expect(near(ScanQuad.full.area, 1)); #expect(quad().isConvex)
        var bow = quad(); swap(&bow.topLeft, &bow.topRight); #expect(!bow.isConvex)
        #expect(quad().moving(0, to: CGPoint(x: 0.95, y: 0.95)) == quad(), "A corner can't cross over"); #expect(quad().moving(0, to: CGPoint(x: -3, y: 0.05)).topLeft == CGPoint(x: 0, y: 0.05))
        #expect(quad().turned.turned.turned.turned.distance(to: quad()) < 1e-9)
    }
    @Test func takesThePictureAfterHalfASecondOfStillness() {
        var s = SteadyHand()
        let seen: [(ScanQuad?, Double)] = [(quad(), 0), (quad(0.005), 0.25), (quad(), 0.5), (quad(), 0.6), (nil, 1), (nil, 1.5), (quad(), 1.6), (quad(), 2.2)]
        let steps = seen.map { s.see($0.0, at: $0.1) }
        // The same page isn't taken twice. It counts again after it was gone for a moment.
        #expect(steps == [.holding(0), .holding(0.5), .capture, .waiting, .searching, .searching, .holding(0), .capture])
    }
    @Test func movementStartsOver() {
        var s = SteadyHand()
        _ = s.see(quad(), at: 0)
        let moved = s.see(quad(0.06), at: 0.45), later = s.see(quad(0.06), at: 0.6)
        #expect(moved == .holding(0) && later != .capture)
        let tiny = ScanQuad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 0.1, y: 0), bottomRight: CGPoint(x: 0.1, y: 0.1), bottomLeft: CGPoint(x: 0, y: 0.1))
        let small = s.see(tiny, at: 0.7)
        #expect(small == .searching)
    }
    /// While the photos or the pages to check are in front of the camera.
    @Test func nothingIsTakenRightAfterAPause() {
        var s = SteadyHand()
        _ = s.see(quad(), at: 0)
        s.rest()
        let back = s.see(quad(), at: 3), later = s.see(quad(), at: 3.6)
        #expect(back == .holding(0) && later == .capture)
        s.rest()
        let same = s.see(quad(), at: 9)
        #expect(same == .waiting, "The page that was just taken isn't taken again")
    }
}

@Suite struct FormFlowTests {
    private func field(_ id: String, _ x: Double, _ y: Double, page: Int = 0, _ kind: FormField.Kind = .text(multiline: false), value: String = "", readOnly: Bool = false, several: Bool = false) -> FormField {
        FormField(id: id, label: id, page: page, rect: R(x: x, y: y, width: 100, height: 20), kind: kind, value: value, isReadOnly: readOnly, allowsSeveral: several)
    }
    @Test func walksLikeAReader() {
        let f = FormFlow([field("last", 50, 10, page: 1), field("right", 300, 98), field("left", 40, 101), field("top", 200, 20), field("sign", 0, 300, .signature), field("fixed", 0, 400, readOnly: true)])
        #expect(f.fillable.map(\.id) == ["top", "left", "right", "last"])
        #expect(f.next(after: nil)?.id == "top"); #expect(f.next(after: f.fillable[1])?.id == "right"); #expect(f.next(after: f.fillable[3]) == nil); #expect(f.next(after: f.fillable[1], by: -1)?.id == "top")
    }
    @Test func roundButtonsKnowTheirOption() {
        let yes = field("rent", 10, 50, .radio(options: ["Yes", "No"])), no = field("rent", 60, 50, .radio(options: ["Yes", "No"])), name = field("name", 0, 0), end = field("end", 0, 90)
        let f = FormFlow([yes, no, end, name])
        #expect(f.option(yes) == "Yes" && f.option(no) == "No" && f.option(name) == nil)
        #expect(f.next(after: name) == yes); #expect(f.next(after: yes) == end); #expect(f.next(after: no) == end); #expect(f.next(after: end, by: -1) == yes)
        // One box for two options says nothing about which one it is.
        #expect(FormFlow([yes]).option(yes) == nil)
    }
    @Test func onlyChangesAreSaved() {
        let name = field("name", 0, 0, value: "Ann"), box = field("agree", 0, 50, .checkbox, value: "Off"), fixed = field("fixed", 0, 90, value: "x", readOnly: true)
        var f = FormFlow([name, box, fixed])
        #expect(f.changes.isEmpty); f.toggle(box); f.set(fixed, "y"); f.set(name, "Bo")
        #expect(f.changes == ["agree": "On", "name": "Bo"]); f.toggle(box); f.set(name, "Ann"); #expect(f.changes.isEmpty)
        #expect(f.filledCount == 1 && f.fieldCount == 2); #expect(FormFlow([]).next(after: nil) == nil)
    }
    @Test func listsCanTakeSeveralChoices() {
        let options = ["Red", "Green", "Blue"], many = field("colors", 0, 0, .choice(options: options), value: "Blue\nRed", several: true), one = field("size", 0, 50, .choice(options: options), value: "Red")
        var f = FormFlow([many, one])
        #expect(f.chosen(many) == ["Blue", "Red"] && f.chosen(one) == ["Red"])
        f.pick(many, "Green"); f.pick(one, "Green")
        #expect(f.changes == ["colors": "Red\nGreen\nBlue", "size": "Green"], "The other choices stay on")
        f.pick(many, "Red"); #expect(f.chosen(many) == ["Green", "Blue"])
        f.pick(many, "Red"); f.pick(many, "Green"); f.pick(one, "Red")
        #expect(f.changes.isEmpty, "The same choices as before are no change")
        for o in ["Red", "Blue"] { f.pick(many, o) }
        #expect(f.value(many).isEmpty && f.changes == ["colors": ""])
    }
}

@Suite struct EditorStateTests {
    @Test func spreadsOverPagesOnce() {
        var s = EditorState()
        let m = PageMark(page: 0, rect: R(x: 10, y: 10, width: 50, height: 20), kind: .image(Data([1])))
        s.put(m); s.stamps[m.id] = StampDesign(text: "PAID", color: "#000000")
        let added = s.spread(m.id, to: [0, 1, 2]) { _ in a4 }
        #expect(added == 2); #expect(s.pages == [0, 1, 2] && s.stamps.count == 3)
        let again = s.spread(m.id, to: [1, 2]) { _ in a4 }
        #expect(again == 0)
        s.remove([m.id]); #expect(s.marks.count == 2 && s.stamps.count == 2 && s[m.id] == nil)
    }
    @Test func deletedThingsComeBackWhateverHappenedSince() throws {
        func mark(_ x: Double) -> PageMark { PageMark(page: 0, rect: R(x: x, y: 10, width: 50, height: 20), kind: .check) }
        let a = mark(0), b = mark(100), c = mark(200), stamp = StampDesign(text: "PAID", color: "#000000")
        var history = UndoStack(EditorState())
        history.change { $0.put(a); $0.put(b); $0.stamps[b.id] = stamp }
        let gone = try #require(history.value.deleted(b.id))
        history.change { $0.remove([b.id]) }
        history.change { $0.put(c) }
        history.change { $0.restore(gone) }
        #expect(history.value.marks.map(\.id) == [a.id, b.id, c.id] && history.value.stamps[b.id] == stamp)
        let again = history.change { $0.restore(gone) }
        #expect(!again && history.value.deleted(UUID()) == nil)
        history.undo(); #expect(history.value.marks.map(\.id) == [a.id, c.id])
    }
    @Test func theEraserCutsPenLines() {
        var s = EditorState()
        let line = PageMark.Stroke(points: (0...100).map { P(Double($0), 50) }, width: 2)
        s.put(PageMark(page: 0, rect: R(x: 0, y: 50, width: 100, height: 0), kind: .ink([line]))); s.put(PageMark(page: 0, rect: R(x: 40, y: 40, width: 20, height: 20), kind: .check)); s.put(PageMark(page: 1, rect: R(x: 40, y: 40, width: 20, height: 20), kind: .check))
        s.erase(at: P(50, 50), page: 0, reach: 5)
        #expect(s.marks.count == 2, "The check on this page is gone, the one on the next page stays")
        guard case let .ink(parts)? = s.on(0).first?.kind else { Issue.record("The line is gone"); return }
        #expect(parts.count == 2 && parts[0].points.last == P(43, 50) && parts[1].points.first == P(57, 50))
    }
    @Test func wordsCount() {
        #expect(EditorWords.button(.redact, action: "Redact", count: 2) == "Redact 2 areas"); #expect(EditorWords.button(.redact, action: "Redact", count: 1) == "Redact 1 area"); #expect(EditorWords.button(.sign, action: "Save signed copy", count: 3) == "Save signed copy")
        #expect(EditorWords.found(3, new: 1) == "1 match marked."); #expect(EditorWords.found(0, new: 0) == "No matches in this file.")
        let all = EditorWords.layers(2, of: 2)
        #expect(all.hasPrefix("All pages") && EditorWords.layers(1, of: 12) == all && EditorWords.layers(200, of: 200) == all)
        #expect(EditorWords.layers(40, of: 200).hasPrefix("40 of 200 pages")); #expect(!EditorWords.layers(1, of: 200).hasPrefix("All"))
    }
    @Test func datesAndStamps() throws {
        let day = Date(timeIntervalSince1970: 1_780_000_000), utc = try #require(TimeZone(identifier: "UTC"))
        #expect(DateText.text(day, .iso, zone: utc) == "2026-05-28")
        let preset = try #require(StampDesign.presets.last)
        #expect(!StampDesign(preset, on: day).text.isEmpty); #expect(StampDesign(StampDesign.presets[0], on: day).text == "APPROVED")
    }
}

// Everything below needs Apple's frameworks, so it runs in the simulator and not in the quick checks on Linux.
#if canImport(UIKit)
import CryptoKit
import PDFTools

/// Keeps the key in memory, so tests never touch the real Keychain.
private final class MemoryKeyStore: VaultKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: SymmetricKey?
    var isBroken = false
    func load() throws -> SymmetricKey? { try lock.withLock { if isBroken { throw VaultProblem.noKey(-25308) }; return key } }
    func save(_ k: SymmetricKey) throws { lock.withLock { key = k } }
}

@Suite struct SignatureVaultTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "vault-\(UUID().uuidString)", directoryHint: .isDirectory) }
    private let ink = Data("a very recognizable signature".utf8)

    @Test func onlyTheRightKeyOpensIt() throws {
        let key = SymmetricKey(size: .bits256), s = SavedSignature(kind: .signature, picture: ink, width: 90, height: 30)
        let sealed = try SignatureVault.seal(s, with: key)
        #expect(try SignatureVault.open(sealed, with: key).picture == ink)
        #expect(throws: (any Error).self) { try SignatureVault.open(sealed, with: SymmetricKey(size: .bits256)) }
        var changed = sealed
        changed[changed.count / 2] ^= 1
        #expect(throws: (any Error).self) { try SignatureVault.open(changed, with: key) }
        #expect(try SignatureVault.seal(s, with: key) != sealed, "The same signature must never look the same twice")
    }
    @Test func keepsAndDeletes() throws {
        let place = folder(), keys = MemoryKeyStore(), vault = SignatureVault(folder: place, keys: keys)
        defer { try? FileManager.default.removeItem(at: place) }
        #expect(try vault.all().isEmpty)
        let old = SavedSignature(kind: .signature, created: Date(timeIntervalSinceNow: -60), picture: ink, width: 90, height: 30), new = SavedSignature(kind: .initials, picture: ink, width: 40, height: 30)
        try vault.save(old); try vault.save(new)
        // A second vault stands for the next start of the app.
        #expect(try SignatureVault(folder: place, keys: keys).all().map(\.id) == [new.id, old.id])
        for file in try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil) {
            let raw = try Data(contentsOf: file)
            #expect(raw.range(of: ink) == nil && raw.range(of: ink.base64EncodedData()) == nil && raw.range(of: Data("initials".utf8)) == nil)
        }
        try vault.delete(new.id)
        #expect(try vault.all().map(\.id) == [old.id])
    }
    @Test func aLockedKeyNeverCostsASignature() throws {
        let place = folder(), keys = MemoryKeyStore(), vault = SignatureVault(folder: place, keys: keys)
        defer { try? FileManager.default.removeItem(at: place) }
        let s = SavedSignature(kind: .signature, picture: ink, width: 90, height: 30)
        try vault.save(s)
        keys.isBroken = true
        #expect(throws: VaultProblem.noKey(-25308)) { try vault.all() }
        #expect(throws: VaultProblem.noKey(-25308)) { try vault.save(s) }
        keys.isBroken = false
        #expect(try vault.all().map(\.id) == [s.id])
        #expect(try SignatureVault(folder: place, keys: MemoryKeyStore()).all().isEmpty, "Another phone has another key")
    }
}

@MainActor @Suite struct EditorPictureTests {
    private func pixels(_ data: Data) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let image = try #require(UIImage(data: data)?.cgImage)
        // `Pixels.rgba` leaves out how see-through a pixel is, and that is what these tests are about.
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let c = try #require(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (bytes, w, h)
    }
    private func document(_ words: String, size: CGSize? = nil, second: String? = nil) throws -> InputFile {
        let url = FileManager.default.temporaryDirectory.appending(path: "editor-\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size ?? a4)).writePDF(to: url) { c in
            for words in [words, second ?? words] { c.beginPage(); (words as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 20)]) }
        }
        return InputFile(url: url)
    }

    @Test func drawnSignaturesHaveNoBackground() throws {
        let touches = (0...30).map { InkBrush.Touch(x: Double($0) * 6, y: 60 + sin(Double($0) / 3) * 25, time: Double($0) * 0.016) }
        let s = try #require(SignatureArt.drawn([InkBrush.signature(touches)], color: SignatureArt.blue, kind: .signature))
        let p = try pixels(s.picture)
        #expect(p.bytes[3] == 0, "The corner is see-through")
        let solid = stride(from: 3, to: p.bytes.count, by: 4).filter { p.bytes[$0] > 200 }.count
        #expect(solid > 500 && solid < p.width * p.height / 3)
        #expect(SignatureArt.drawn([], color: SignatureArt.black, kind: .signature) == nil)
    }
    /// The pad lies in a sheet and in a scroll view. Both follow a finger that goes up or down, and used to take it away after a few points.
    @Test func nothingTakesTheFingerOffTheSignaturePad() throws {
        let pad = InkPadView(frame: CGRect(x: 0, y: 0, width: 340, height: 170))
        #expect(!pad.gestureRecognizerShouldBegin(UIPanGestureRecognizer()))
        let pen = try #require(pad.gestureRecognizers?.compactMap { $0 as? StrokeGesture }.first)
        #expect(pen.slop == 0 && pad.gestureRecognizerShouldBegin(pen))
        #expect(!pen.canBePrevented(by: UIPanGestureRecognizer()) && !pen.canBePrevented(by: UITapGestureRecognizer()))
        let empty = pad.accessibilityValue
        pad.show([InkBrush.signature([InkBrush.Touch(x: 10, y: 10, time: 0)])], color: SignatureArt.black)
        let signed = pad.accessibilityValue
        #expect(empty == "Empty" && signed == "Signed")
    }
    @Test func aQuickStraightLineIsASignatureToo() throws {
        let down = (0...12).map { InkBrush.Touch(x: 100, y: 10 + Double($0) * 12, time: Double($0) * 0.008) }, across = down.map { InkBrush.Touch(x: $0.y, y: 80, time: $0.time) }
        let tall = try #require(SignatureArt.drawn([InkBrush.signature(down)], color: SignatureArt.black, kind: .signature)), wide = try #require(SignatureArt.drawn([InkBrush.signature(across)], color: SignatureArt.black, kind: .signature))
        #expect(tall.height > 140 && tall.width < 20); #expect(wide.width > 140 && wide.height < 20)
    }
    @Test func typedSignaturesUseEveryFont() throws {
        for f in SignatureArt.fonts {
            #expect(UIFont(name: f.name, size: 20) != nil, "\(f.name) isn't on this system")
            let s = try #require(SignatureArt.typed("Ann Lee", font: f.name, color: SignatureArt.black, kind: .signature))
            #expect(s.width > s.height)
        }
        #expect(SignatureArt.typed("  ", font: SignatureArt.fonts[0].name, color: SignatureArt.black, kind: .signature) == nil)
    }
    @Test func scannedSignaturesLoseThePaper() throws {
        let size = CGSize(width: 600, height: 300), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { c in
            UIColor(white: 0.82, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
            let line = UIBezierPath(); line.move(to: CGPoint(x: 150, y: 180)); line.addCurve(to: CGPoint(x: 450, y: 120), controlPoint1: CGPoint(x: 250, y: 40), controlPoint2: CGPoint(x: 350, y: 260))
            line.lineWidth = 8; UIColor(white: 0.1, alpha: 1).setStroke(); line.stroke()
        }
        let s = try #require(SignatureArt.scanned(photo, color: SignatureArt.black, kind: .signature))
        let p = try pixels(s.picture)
        #expect(p.width < 400 && p.height < 220, "Cut to the ink")
        #expect(p.bytes[3] < 30)
    }
    @Test func findsAndMarksWordsOnEveryPage() async throws {
        let model = EditorModel(tool: try #require(Catalog.tool("redact")), file: try document("Account 4821 is secret"))
        model.load()
        let first = await model.markAll("4821")
        #expect(first.found == 2 && first.new == 2 && !first.hasPictures)
        let mark = try #require(model.state.on(1).first)
        #expect(mark.kind == .redact && mark.rect.x > 100 && mark.rect.y > 90 && mark.rect.maxY < 135, "The box is where the number is: \(mark.rect)")
        let again = await model.markAll("4821")
        #expect(again.found == 2 && again.new == 0)
        model.undo()
        #expect(!model.hasMarks && !model.canRun)
    }
    /// The system's writer can store "山田" as radicals. They look the same, so the search has to find them, once each.
    @Test func findsNamesStoredAsRadicals() async throws {
        let model = EditorModel(tool: try #require(Catalog.tool("redact")), file: try document("Name 山田 日本"))
        model.load()
        for words in ["山田", "日本"] {
            let hits = await model.markAll(words)
            let stored = (model.pdfPage(0)?.string ?? "").unicodeScalars.map { String($0.value, radix: 16) }
            #expect(hits.found == 2 && hits.new == 2, "\(words) in \(stored)")
        }
    }
    @Test func searchingTellsWhenAPageIsAPicture() async throws {
        let model = EditorModel(tool: try #require(Catalog.tool("redact")), file: try document("Account 4821", second: ""))
        model.load()
        let hits = await model.markAll("4821")
        #expect(hits.found == 1 && hits.hasPictures)
    }
    @Test func thingsSuitAHugePage() throws {
        let photo = CGSize(width: 3000, height: 4000), unit = MarkGeometry.unit(photo)
        let model = EditorModel(tool: try #require(Catalog.tool("add-content")), file: try document("Photo", size: photo))
        model.load()
        #expect(near(model.unit, unit))
        model.place(.check, at: PageMark.Point(1500, 2000))
        let check = try #require(model.state.marks.first)
        #expect(near(check.rect.width, 14 * unit))
        model.place(.text("2026-05-28"), at: PageMark.Point(1500, 3000))
        guard case let .text(_, size, _, _)? = model.selection?.kind else { Issue.record("No text"); return }
        #expect(near(size, model.style.size * unit)); #expect(near(model.shownStyle.size, model.style.size), "The panel shows the size as on a normal page")
        var larger = model.shownStyle
        larger.size = 20
        model.setStyle(larger)
        guard case let .text(_, now, _, _)? = model.selection?.kind else { Issue.record("No text"); return }
        #expect(near(now, 20 * unit))
    }
    @Test func aDateNearTheEdgeStaysOnOneLine() throws {
        let model = EditorModel(tool: try #require(Catalog.tool("add-content")), file: try document("Form"))
        model.load()
        model.place(.text("28 May 2026"), at: PageMark.Point(300, 300))
        let middle = try #require(model.selection).rect
        model.place(.text("28 May 2026"), at: PageMark.Point(585, 500))
        let edge = try #require(model.selection).rect
        #expect(near(edge.height, middle.height) && near(edge.width, middle.width), "\(edge) against \(middle)")
        #expect(edge.maxX <= Double(a4.width) && edge.x > 400)
    }
    @Test func changingALineIsOneStep() throws {
        let model = EditorModel(tool: try #require(Catalog.tool("edit-content")), file: try document("Form"))
        model.load()
        // What tapping a line does once its colors are known.
        let line = PageMark(page: 0, rect: R(x: 72, y: 100, width: 60, height: 24), kind: .replaceText(original: "Form", with: "Form"))
        model.add(line)
        model.typing = line.id
        model.finishTyping(line.id, "Letter")
        let changed = try #require(model.state[line.id])
        #expect(changed.kind == .replaceText(original: "Form", with: "Letter"))
        model.undo()
        #expect(!model.hasMarks && !model.canUndo, "One step back, and the page is as it was")
        model.redo()
        model.finishTyping(line.id, "Report")
        model.undo()
        let before = try #require(model.state[line.id])
        #expect(before.kind == .replaceText(original: "Form", with: "Letter"), "A second change is a step of its own")
    }
    @Test func aNoteStaysHoweverItsSheetCloses() throws {
        let model = EditorModel(tool: try #require(Catalog.tool("annotate")), file: try document("Form"))
        model.load()
        func open() -> UUID {
            let m = PageMark(page: 0, rect: R(x: 100, y: 100, width: 24, height: 24), kind: .note(""))
            model.add(m); model.openNote = m.id
            return m.id
        }
        let id = open()
        // What was typed, nothing typed, and everything rubbed out again. Only the Delete button deletes an older note.
        for typed in ["Ask about this", nil, "  "] {
            model.openNote = id
            model.closeNote(typed)
            let note = try #require(model.state[id])
            #expect(model.openNote == nil && note.kind == .note("Ask about this"))
        }
        let empty = open(), typed = open()
        model.closeNote("Second")
        model.openNote = empty
        model.closeNote(nil)
        #expect(model.state.marks.map(\.id) == [id, typed], "A note without words leaves the page")
    }
    @Test func stampsBecomePicturesWhenSaved() throws {
        let model = EditorModel(tool: try #require(Catalog.tool("stamp")), file: try document("Offer"))
        model.load()
        model.place(.stamp(StampDesign(text: "PAID", color: "#1F5FBF")), at: PageMark.Point(300, 400))
        let id = try #require(model.selected)
        #expect(model.spread(id, to: [1]) == 1)
        #expect(model.hasUnsaved)
        let marks = model.finished()
        // Saving has only started now. It can still be stopped or fail, so leaving has to ask until then and after.
        #expect(marks.map(\.page) == [0, 1] && model.hasUnsaved)
        for m in marks { guard case let .image(png) = m.kind else { Issue.record("Not a picture"); continue }; #expect(try pixels(png).width > 200) }
    }
    @Test func emptyTextIsNeverSaved() throws {
        let model = EditorModel(tool: try #require(Catalog.tool("add-content")), file: try document("Form"))
        model.load()
        model.place(.typing, at: PageMark.Point(100, 200))
        let id = try #require(model.typing)
        model.finishTyping(id, "  ")
        #expect(!model.hasMarks && !model.canUndo)
        model.place(.typing, at: PageMark.Point(100, 200))
        model.finishTyping(try #require(model.typing), "Hello")
        guard case let .text(words, _, _, _)? = model.finished().first?.kind else { Issue.record("No text"); return }
        #expect(words == "Hello")
        model.undo()
        #expect(!model.hasMarks, "Placing and typing is one step")
    }
    @Test func scansAreStraightened() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        // White paper on a dark table, a bit crooked.
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200), format: format).jpegData(withCompressionQuality: 0.95) { c in
            UIColor.darkGray.setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 1200))
            let sheet = UIBezierPath(); sheet.move(to: CGPoint(x: 200, y: 200)); for p in [CGPoint(x: 700, y: 240), CGPoint(x: 740, y: 960), CGPoint(x: 160, y: 1000)] { sheet.addLine(to: p) }; sheet.close()
            UIColor.white.setFill(); sheet.fill()
        }
        let corners = [CGPoint(x: 200.0 / 900, y: 200.0 / 1200), CGPoint(x: 700.0 / 900, y: 240.0 / 1200), CGPoint(x: 740.0 / 900, y: 960.0 / 1200), CGPoint(x: 160.0 / 900, y: 1000.0 / 1200)]
        let quad = try #require(ScanQuad(corners: corners))
        let found = try #require(ScanDesk.page(from: photo, hint: quad, in: folder)), page = try #require(ScanDesk.cut(found, quad: quad, in: folder))
        let image = try #require(UIImage(contentsOfFile: page.result.path)?.cgImage)
        #expect(image.height > image.width)
        let bytes = try #require(Pixels.rgba(image)), middle = (image.height / 2 * image.width + image.width / 2) * 4, corner = (12 * image.width + 12) * 4
        #expect(bytes[middle] > 230 && bytes[corner] > 200, "Only the paper is left")
    }
    private func plainPhoto(width: CGFloat, height: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        // Dark at the top, so it shows which side is up.
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.95) { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: height / 4))
        }
    }
    @Test func aPageOnItsSideCanBeTurned() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var page = try #require(ScanDesk.page(from: plainPhoto(width: 800, height: 600), hint: nil, in: folder))
        page.turns = 1
        let turned = try #require(ScanDesk.cut(page, quad: .full, in: folder)), image = try #require(UIImage(contentsOfFile: turned.result.path)?.cgImage)
        #expect(image.height > image.width, "It was wider than tall")
        let bytes = try #require(Pixels.rgba(image)), row = image.height / 2 * image.width
        #expect(bytes[(row + 40) * 4] > 200 && bytes[(row + image.width - 40) * 4] < 60, "Turned clockwise, the top is on the right")
        // Moving the corners afterwards keeps the turn.
        let again = try #require(ScanDesk.cut(turned, quad: .full, in: folder)), second = try #require(UIImage(contentsOfFile: again.result.path)?.cgImage)
        #expect(again.turns == 1 && second.height > second.width)
    }
    @Test func photosPickedTogetherFinishTogether() async throws {
        let model = ScanModel(), photo = plainPhoto(width: 300, height: 400)
        defer { model.throwAway() }
        var busy: [Bool] = []
        model.add([{ busy.append(model.isBusy); return photo }, { busy.append(model.isBusy); return nil }, { busy.append(model.isBusy); return photo }])
        #expect(model.isBusy, "Done is off from the first moment")
        for _ in 0..<400 where model.isBusy { try await Task.sleep(for: .milliseconds(25)) }
        #expect(busy == [true, true, true] && model.pages.count == 2 && model.problem == "One picture couldn't be loaded.")
    }
    @Test func photosStopLoadingAfterLeaving() async throws {
        let model = ScanModel(), photo = plainPhoto(width: 300, height: 400)
        model.add([{ model.throwAway(); return photo }, { photo }])
        try await Task.sleep(for: .milliseconds(600))
        #expect(model.pages.isEmpty && !FileManager.default.fileExists(atPath: model.folder.path))
    }
}
#endif
