import Foundation
import Testing
import ToolModel
#if canImport(UIKit)
import CoreML
import PDFKit
import PDFTools
import SwiftUI
import UIKit
import Vision
#endif
@testable import PDF100

private func tool(_ id: ToolID) throws -> Tool { try #require(Catalog.tool(id)) }

@Suite struct PartsPlanTests {
    @Test func startsWithTwoHalves() {
        #expect(PartsPlan(pageCount: 14).ranges == [0...6, 7...13])
        #expect(PartsPlan(pageCount: 5).ranges == [0...2, 3...4])
        #expect(PartsPlan(pageCount: 1).ranges == [0...0])
        #expect(PartsPlan(pageCount: 0).ranges == [0...0])
    }
    @Test func cutsAndJoins() {
        var p = PartsPlan(pageCount: 14, ranges: [0...13])
        p.toggleCut(after: 2); p.toggleCut(after: 8)
        #expect(p.ranges == [0...2, 3...8, 9...13])
        #expect(p.buttonTitle == "Split into 3 files")
        #expect(p.isCut(after: 2) && !p.isCut(after: 3))
        p.toggleCut(after: 2)
        #expect(p.ranges == [0...8, 9...13])
        p.toggleCut(after: 13); p.toggleCut(after: -1)
        #expect(p.ranges == [0...8, 9...13])
    }
    @Test func neighborsFollowAnEdit() {
        var p = PartsPlan(pageCount: 14, ranges: [0...2, 3...8, 9...13])
        p.setRange(p.parts[1].id, first: 4, last: 6)
        #expect(p.ranges == [0...3, 4...6, 7...13])
        #expect(p.note == nil)
        // The last part would lose all its pages, so it stays and the overlap is pointed out.
        p.setRange(p.parts[1].id, first: 4, last: 13)
        #expect(p.ranges == [0...3, 4...13, 7...13])
        #expect(p.note == "Pages 8-14 will be in more than one file.")
        p.setRange(p.parts[0].id, first: 9, last: 2)
        #expect(p.ranges[0] == 9...9)
        p.setRange(p.parts[0].id, first: -5, last: 99)
        #expect(p.ranges[0] == 0...13)
    }
    @Test func addsIntoGapsThenHalves() {
        var p = PartsPlan(pageCount: 10, ranges: [0...2, 7...9])
        #expect(p.note == "Pages 4-7 won't be in any file.")
        p.add()
        #expect(p.ranges == [0...2, 3...6, 7...9])
        p.add()
        #expect(p.ranges == [0...2, 3...4, 5...6, 7...9])
        p.remove(p.parts[0].id)
        #expect(p.leftOut == [0, 1, 2])
        var one = PartsPlan(pageCount: 1)
        #expect(!one.canAdd && !one.add())
        one.remove(one.parts[0].id)
        #expect(one.parts.count == 1 && one.buttonTitle == "Save 1 file")
    }
    @Test func labels() { #expect(PartsPlan.label(3...8) == "Pages 4 to 9"); #expect(PartsPlan.label(3...3) == "Page 4") }
}

@Suite struct GridPagesTests {
    @Test func selectionIsSortedAndSent() {
        var g = GridPages(pageCount: 6)
        g.setSelected([4, 1, 99])
        #expect(g.selection == [1, 4])
        #expect(g.buttonTitle(.delete, action: "Delete") == "Delete 2 pages")
        guard case let .selection(s) = g.payload(.extract) else { Issue.record("wrong payload"); return }
        #expect(s == [1, 4])
        g.toggleAll()
        #expect(g.allSelected && !g.canRun(.delete) && g.problem(.delete) != nil && g.canRun(.extract))
        g.toggleAll()
        #expect(g.selection.isEmpty && !g.canRun(.extract))
    }
    @Test func rotates() {
        var g = GridPages(pageCount: 3)
        #expect(!g.canRun(.rotate))
        g.rotate(by: -90)
        #expect(g.slots.map(\.rotation) == [270, 270, 270])
        g.setSelected([1]); g.rotate(by: 90)
        #expect(g.slots.map(\.rotation) == [270, 0, 270] && g.canRun(.rotate))
        guard case let .pages(p) = g.payload(.rotate) else { Issue.record("wrong payload"); return }
        #expect(p[0] == PageSlot(source: 0, rotation: 270))
    }
    @Test func duplicatesAndDeletes() {
        var g = GridPages(pageCount: 3)
        g.setSelected([1]); g.duplicate()
        #expect(g.slots.map(\.source) == [0, 1, 1, 2])
        #expect(Set(g.items.map(\.id)).count == 4 && g.selected.count == 1)
        g.delete()
        #expect(g.slots.map(\.source) == [0, 1, 2] && !g.isChanged)
        g.toggleAll(); g.delete()
        #expect(g.items.count == 3)
    }
    @Test func dragCarriesTheSelection() {
        var g = GridPages(pageCount: 6)
        g.setSelected([0, 2])
        g.reorder(to: [0, 1, 3, 4, 2, 5], dragged: 2)
        #expect(g.slots.map(\.source) == [1, 3, 4, 0, 2, 5])
        var h = GridPages(pageCount: 4)
        h.reorder(to: [3, 0, 1, 2], dragged: 3)
        #expect(h.slots.map(\.source) == [3, 0, 1, 2])
        h.reorder(to: [3, 0], dragged: nil); h.reorder(to: [9, 0, 1, 2], dragged: nil)
        #expect(h.slots.map(\.source) == [3, 0, 1, 2])
    }
    @Test func movesWithoutDragging() {
        var g = GridPages(pageCount: 5)
        g.setSelected([2]); g.move(.earlier)
        #expect(g.slots.map(\.source) == [0, 2, 1, 3, 4])
        g.move(.later); g.move(.later)
        #expect(g.slots.map(\.source) == [0, 1, 3, 2, 4])
        g.move(.start); #expect(g.slots.map(\.source) == [2, 0, 1, 3, 4])
        g.move(.earlier); #expect(g.slots.map(\.source) == [2, 0, 1, 3, 4])
        g.move(.end); #expect(g.slots.map(\.source) == [0, 1, 3, 4, 2])
        g.move(.later); #expect(g.slots.map(\.source) == [0, 1, 3, 4, 2])
    }
    @Test func bigFilesStayFast() {
        var g = GridPages(pageCount: 2000)
        let start = Date()
        for _ in 0..<50 { g.toggleAll(); g.rotate(by: 90); g.reorder(to: g.items.map(\.id).reversed(), dragged: 0) }
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(g.items.count == 2000)
    }
    @Test func everyGridToolHasAMode() {
        let ids = Catalog.all.filter { $0.screen == .pageGrid }.map(\.id)
        #expect(Set(ids) == ["extract", "delete-pages", "reorder", "duplicate-pages", "rotate"])
        #expect(ids.filter { GridMode($0).usesSelection }.count == 3)
    }
}

@Suite struct BookmarkTreeTests {
    let sample = [Bookmark(title: "One", page: 0, children: [Bookmark(title: "One a", page: 1), Bookmark(title: "One b", page: 2)]), Bookmark(title: "Two", page: 5)]
    private func shape(_ t: BookmarkTree) -> [String] { t.items.map { "\($0.level) \($0.title)" } }
    @Test func roundTrips() {
        let t = BookmarkTree(sample)
        #expect(shape(t) == ["0 One", "1 One a", "1 One b", "0 Two"])
        #expect(t.bookmarks == sample)
        #expect(BookmarkTree().bookmarks.isEmpty)
    }
    @Test func indentsWithChildren() {
        var t = BookmarkTree(sample)
        #expect(!t.canIndent(t.items[0].id) && t.canIndent(t.items[3].id) && !t.canIndent(t.items[1].id))
        t.indent(t.items[3].id)
        #expect(t.bookmarks.count == 1 && t.bookmarks[0].children.count == 3)
        t.indent(t.items[2].id)
        #expect(shape(t) == ["0 One", "1 One a", "2 One b", "1 Two"])
        t.outdent(t.items[1].id)
        #expect(shape(t) == ["0 One", "0 One a", "1 One b", "1 Two"])
    }
    @Test func movesABlockAndRepairsLevels() {
        var t = BookmarkTree(sample)
        t.move(from: 0, to: 4)
        #expect(shape(t) == ["0 Two", "0 One", "1 One a", "1 One b"])
        t.move(from: 2, to: 0)
        #expect(shape(t) == ["0 One a", "0 Two", "0 One", "1 One b"])
        t.move(from: 2, to: 3)
        #expect(shape(t) == ["0 One a", "0 Two", "0 One", "1 One b"])
    }
    @Test func addsAndRemoves() {
        var t = BookmarkTree(sample)
        t.add(title: "Middle", page: 3)
        #expect(shape(t) == ["0 One", "1 One a", "1 One b", "0 Middle", "0 Two"])
        t.remove(t.items[0].id)
        #expect(shape(t) == ["0 One a", "0 One b", "0 Middle", "0 Two"])
        let id = t.add(title: " ", page: 0, after: t.items[0].id)
        #expect(t.index(id) == 1 && t.problem != nil)
        t.update(id, title: "Named", page: 4)
        #expect(t.problem == nil && t.items[1].page == 4)
    }
}

@Suite struct ProgressTests {
    @Test func neverMovesBack() {
        let t0 = Date(timeIntervalSince1970: 0)
        var p = ProgressTracker(now: t0)
        p.update(0.5, now: t0 + 1); p.update(0.4, now: t0 + 2)
        #expect(p.fraction == 0.5)
        p.update(7, now: t0 + 3); #expect(p.fraction == 1)
        p.update(nil, now: t0 + 4); #expect(p.fraction == nil)
    }
    @Test func estimatesTimeLeft() throws {
        let t0 = Date(timeIntervalSince1970: 0)
        var p = ProgressTracker(now: t0)
        for i in 0...20 { p.update(Double(i) / 100, now: t0 + Double(i)) }
        let left = try #require(p.secondsLeft)
        #expect(abs(left - 80) < 8)
        #expect(p.note(now: t0 + 4) == nil)
        #expect(p.note(now: t0 + 20) == "About a minute left. Keep PDF 100 open until it finishes.")
        #expect(ProgressTracker(now: t0).note(now: t0 + 6)?.contains("Keep PDF 100 open") == true)
    }
    @Test func aSecondPassStartsANewEstimate() {
        let t0 = Date(timeIntervalSince1970: 0)
        var p = ProgressTracker(now: t0)
        p.update(0, now: t0); p.update(1, now: t0 + 10); p.update(0.1, now: t0 + 11)
        #expect(p.fraction == 0.1 && p.secondsLeft == nil)
    }
    @Test func words() {
        #expect(TimeText.about(2) == "About 5 seconds"); #expect(TimeText.about(17) == "About 20 seconds"); #expect(TimeText.about(60) == "About a minute")
        #expect(TimeText.about(200) == "About 3 minutes"); #expect(TimeText.about(3600) == "About an hour"); #expect(TimeText.about(7300) == "About 2 hours")
    }
    @Test func learnsSpeed() throws {
        let name = "ToolScreenTests.\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name)); defer { d.removePersistentDomain(forName: name) }
        let log = SpeedLog(defaults: d)
        #expect(log.estimate("ocr", pages: 100) == nil)
        log.record("ocr", seconds: 10, pages: 5); log.record("ocr", seconds: 0, pages: 0)
        #expect(log.estimate("ocr", pages: 10) == "About 20 seconds on this iPhone.")
        #expect(log.estimate("ocr", pages: 1) == nil)
    }
}

@Suite struct FormLogicTests {
    @Test func hidesOptionsThatDoNotApply() throws {
        let t = try tool("compress")
        var v = OptionValues(defaultsFor: t)
        #expect(FormLogic.visible(t, v).map(\.id) == ["level"])
        v["level"] = .string("target")
        #expect(FormLogic.visible(t, v).map(\.id) == ["level", "kilobytes"])
    }
    /// A rule that points at a missing option or value would hide a control for good.
    @Test func everyRuleCanBeMet() {
        for t in Catalog.all { for s in t.options { if let rule = s.visibleWhen {
            guard let other = t.options.first(where: { $0.id == rule.option }) else { Issue.record("\(t.id).\(s.id)"); continue }
            let ids: [String] = switch other.kind { case let .cards(c), let .segments(c), let .menu(c): c.map(\.id); case .toggle: ["true", "false"]; default: rule.values }
            #expect(!Set(ids).isDisjoint(with: rule.values), "\(t.id).\(s.id)")
        } } }
    }
    @Test func blocksKeepEveryOptionInOrder() {
        for t in Catalog.all {
            let blocks = FormLogic.blocks(t.options)
            #expect(blocks.flatMap(\.specs).map(\.id) == t.options.map(\.id))
            #expect(Set(blocks.map(\.id)).count == blocks.count)
        }
    }
    @Test func passwords() throws {
        let t = try tool("encrypt")
        var s = ToolFormState(t)
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 3)?.isQuiet == true)
        s.values["password"] = .string("abc"); s.confirmations["password"] = "abd"
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 3) == .init(text: "Passwords don't match yet."))
        s.confirmations["password"] = "abc"
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 3) == nil)
        let u = try tool("unlock")
        #expect(FormLogic.problem(u, ToolFormState(u), fileCount: 1, pageCount: nil) != nil)
        #expect(FormLogic.problem(u, ToolFormState(u), fileCount: 1, pageCount: nil, needsPassword: false) == nil)
    }
    @Test func pageLists() throws {
        let t = try tool("to-jpg")
        var s = ToolFormState(t)
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 14) == nil)
        #expect(FormLogic.buttonTitle(t, s.values, fileCount: 1, pageCount: 14) == "Export 14 images")
        s.values["pages"] = .string("2")
        #expect(FormLogic.buttonTitle(t, s.values, fileCount: 1, pageCount: 14) == "Export 1 image")
        s.values["pages"] = .string("12-20")
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 14)?.text == "This file has pages 1 to 14.")
        s.values["pages"] = .string(",")
        #expect(FormLogic.problem(t, s, fileCount: 1, pageCount: 14) != nil)
    }
    @Test func otherChecks() throws {
        let mark = try tool("watermark-image")
        var s = ToolFormState(mark)
        #expect(FormLogic.problem(mark, s, fileCount: 1, pageCount: 1)?.text == "Choose a picture first.")
        s.values["image"] = .file(URL(fileURLWithPath: "/a.png"))
        #expect(FormLogic.problem(mark, s, fileCount: 1, pageCount: 1) == nil)
        let poster = try tool("poster")
        var p = ToolFormState(poster); p.values["page"] = .number(9)
        #expect(FormLogic.problem(poster, p, fileCount: 1, pageCount: 3)?.text == "This file has 3 pages.")
        let web = try tool("from-html")
        #expect(FormLogic.problem(web, ToolFormState(web), fileCount: 0, pageCount: nil) != nil)
        #expect(FormLogic.problem(web, ToolFormState(web), fileCount: 1, pageCount: nil) == nil)
        let find = try tool("auto-redact")
        var f = ToolFormState(find)
        for id in ["emails", "phones", "cards", "ids", "dates"] { f.values[id] = .bool(false) }
        // Only quiet problems are shown under the button, so this one must be, or the button is grey for no visible reason.
        #expect(FormLogic.problem(find, f, fileCount: 1, pageCount: 1) == .init(text: "Choose what to look for.", isQuiet: true))
        f.values["words"] = .strings(["Smith"])
        #expect(FormLogic.problem(find, f, fileCount: 1, pageCount: 1) == nil)
        let head = try tool("header-footer")
        #expect(FormLogic.problem(head, ToolFormState(head), fileCount: 1, pageCount: 1) != nil)
    }
    /// Running these would only end on a screen that says nothing would change.
    @Test func waitsUntilSomethingWouldChange() throws {
        let colors = try tool("adjust-colors")
        var c = ToolFormState(colors)
        #expect(FormLogic.problem(colors, c, fileCount: 1, pageCount: 1) == .init(text: "Move a slider first.", isQuiet: true))
        for id in ["brightness", "contrast", "saturation"] {
            c.values[id] = .number(-5)
            #expect(FormLogic.problem(colors, c, fileCount: 1, pageCount: 1) == nil)
            c.values[id] = .number(0)
        }
        let scale = try tool("scale")
        var s = ToolFormState(scale)
        #expect(FormLogic.problem(scale, s, fileCount: 1, pageCount: 1) == nil)
        s.values["percent"] = .number(100)
        #expect(FormLogic.problem(scale, s, fileCount: 1, pageCount: 1)?.isQuiet == true)
    }
    /// With its defaults, a tool is ready to run or only waits for something quiet such as a password.
    @Test func defaultsNeverScold() {
        for t in Catalog.all where t.screen == .form {
            if let p = FormLogic.problem(t, ToolFormState(t), fileCount: max(1, t.input.min), pageCount: 3) { #expect(p.isQuiet, "\(t.id): \(p.text)") }
        }
    }
    @Test func titlesCount() throws {
        let every = try tool("split-every")
        var v = OptionValues(defaultsFor: every); v["count"] = .number(4)
        #expect(FormLogic.buttonTitle(every, v, fileCount: 1, pageCount: 14) == "Split into 4 files")
        let merge = try tool("merge")
        #expect(FormLogic.buttonTitle(merge, OptionValues(), fileCount: 3, pageCount: nil) == "Merge 3 files")
        let gif = try tool("to-bmp-gif")
        var g = OptionValues(defaultsFor: gif)
        #expect(FormLogic.buttonTitle(gif, g, fileCount: 1, pageCount: 1) == "Export 1 image" && FormLogic.buttonTitle(gif, g, fileCount: 1, pageCount: 3) == "Export 3 images")
        g["format"] = .string("animated")
        #expect(FormLogic.buttonTitle(gif, g, fileCount: 1, pageCount: 3) == "Export 1 image")
    }
    @Test func strength() {
        #expect(FormLogic.strength("1234") == .weak); #expect(FormLogic.strength("aaaaaaaaaaaaaaaaaaaa") == .weak)
        #expect(FormLogic.strength("hello world 12").rawValue >= FormLogic.Strength.good.rawValue); #expect(FormLogic.strength("Correct horse battery 9") == .strong)
    }
    @Test func numbers() {
        #expect(NumberText.parse("2,5", range: 0.2...500, unit: "MB") == 2.5); #expect(NumberText.parse("2.6", range: 1...50, unit: "copies") == 3)
        #expect(NumberText.parse("900", range: 1...50, unit: "") == 50); #expect(NumberText.parse("x", range: 1...50, unit: "") == nil); #expect(NumberText.parse("nan", range: 1...50, unit: "") == nil)
        #expect(NumberText.stepped(250, by: 1, range: 20...5000, unit: "KB") == 300); #expect(NumberText.stepped(250, by: -1, range: 20...5000, unit: "KB") == 200)
        #expect(NumberText.stepped(29.7, by: 1, range: 1...200, unit: "cm") == 30); #expect(NumberText.stepped(1, by: -1, range: 1...50, unit: "") == 1)
        #expect(NumberText.text(29.7) == "29.7"); #expect(NumberText.text(2000) == "2000")
    }
    /// Arabic, Persian, Hindi and Bengali keyboards type digits of their own.
    @Test func numbersInOtherDigits() throws {
        for typed in ["١٢", "۱۲", "१२", "১২"] { #expect(NumberText.parse(typed, range: 1...50, unit: "") == 12, "\(typed)") }
        #expect(NumberText.parse("٢٫٥", range: 0.2...500, unit: "MB") == 2.5)
        #expect(try PageSelection.parse("۱-۳", pageCount: 5) == [0, 1, 2])
        #expect(try PageSelection.parse("١، ٣-٤", pageCount: 5) == [0, 2, 3])
    }
}

@Suite struct PreviewPlanTests {
    private func plan(_ id: ToolID, _ count: Int, _ change: [String: OptionValue] = [:]) throws -> PreviewPlan {
        var v = OptionValues(defaultsFor: try tool(id)); for (k, x) in change { v[k] = x }
        return PreviewPlan(id, v, pageCount: count)
    }
    @Test func picksTheRightPages() throws {
        #expect(try plan("watermark-text", 9, ["pages": .string("4-6")]).pages == [3])
        #expect(try plan("watermark-text", 9, ["pages": .string("99")]).pages == [0])
        #expect(try plan("watermark-text", 9).overrides["pages"] == .string(""))
        #expect(try plan("n-up", 9, ["count": .string("4")]).pages == [0, 1, 2, 3])
        #expect(try plan("n-up", 1, ["count": .string("4")]).pages == [0])
        #expect(try plan("poster", 5, ["page": .number(3)]).pages == [2])
        #expect(try plan("poster", 5, ["page": .number(30)]).pages == [4])
    }
    @Test func bookletKeepsItsFirstSheet() throws {
        #expect(try plan("booklet", 8).pages == [0, 1, 6, 7]); #expect(try plan("booklet", 6).pages == [0, 1, nil, nil]); #expect(try plan("booklet", 3).pages == [0, 1, 2, nil])
    }
    @Test func pageNumbersKnowTheTotal() throws {
        #expect(try plan("page-numbers", 240, ["format": .string("of")]).pages.count == 240)
        #expect(try plan("page-numbers", 240).pages.count == 2)
        #expect(try plan("page-numbers", 3, ["skipFirst": .bool(true)]).show == 1)
        #expect(try plan("header-footer", 30, ["footer": .string("{page} of {pages}")]).pages.count == 30)
    }
    @Test func insertShowsTheNewPage() throws {
        #expect(try plan("insert-pages", 5).pages == [4]); #expect(try plan("insert-pages", 5).show == 1)
        #expect(try plan("insert-pages", 5, ["where": .string("start")]).show == 0)
    }
    /// One size for all pages can't be judged from the first page alone.
    @Test func trimLooksAtPagesAcrossTheFile() throws {
        let long = try plan("trim-margins", 100)
        #expect(long.pages.count == 12 && long.pages.first == 0 && long.pages.last == 99 && long.show == 0)
        #expect(try plan("trim-margins", 3).pages == [0, 1, 2]); #expect(try plan("trim-margins", 1).pages == [0])
        #expect(try plan("trim-margins", 100, ["uniform": .bool(false)]).pages == [0])
    }
}

@Test func suggestionsFitTheResult() {
    #expect(NextTools.after("compress", count: 1, kinds: [.pdf]).map(\.id) == ["encrypt", "sign", "merge"])
    #expect(NextTools.after("split-ranges", count: 3, kinds: [.pdf]).first?.id == "merge")
    #expect(NextTools.after("to-jpg", count: 2, kinds: [.jpg]).map(\.id) == ["from-jpg"])
    #expect(NextTools.after("encrypt", count: 1, kinds: [.pdf]).isEmpty && NextTools.after("to-word", count: 1, kinds: [.word]).isEmpty)
    #expect(NextTools.isMascotMoment(1) && NextTools.isMascotMoment(10) && !NextTools.isMascotMoment(2))
}
@Test func errorsOfferOnlyAFixThatWorks() {
    let pdf = InputFile(url: URL(fileURLWithPath: "/a.pdf")), word = InputFile(url: URL(fileURLWithPath: "/a.docx")), other = InputFile(url: URL(fileURLWithPath: "/a.xyz"))
    func fix(_ error: ToolError, _ tool: ToolID, _ files: [InputFile]) -> ToolID? { NextTools.withUsefulFix(error, after: tool, files: files).fix }
    #expect(fix(.damaged, "rotate", [pdf]) == "repair")
    #expect(fix(.damaged, "repair", [pdf]) == nil)
    #expect(fix(.damaged, "from-word", [word]) == nil && fix(.damaged, "merge", [pdf, other]) == nil && fix(.damaged, "from-html", []) == nil)
    // Editing chapters takes one file at a time.
    let chapters = ToolError("This PDF has no chapters", "Add some first.", fix: "bookmarks")
    #expect(fix(chapters, "split-bookmarks", [pdf]) == "bookmarks" && fix(chapters, "split-bookmarks", [pdf, pdf]) == nil)
    #expect(NextTools.withUsefulFix(.damaged, after: "repair", files: [pdf]).message == ToolError.damaged.message)
}
@Test func cleansFileNames() {
    #expect(FileNameText.clean("  Lease / 2026 ") == "Lease - 2026"); #expect(FileNameText.clean("...") == nil); #expect(FileNameText.clean(".hidden") == "hidden"); #expect(FileNameText.clean("") == nil)
}
@Test func aTypedEndingIsNotDoubled() {
    let pdf = URL(fileURLWithPath: "/Scan 1.pdf")
    #expect(FileNameText.clean("Invoice.pdf", for: pdf) == "Invoice"); #expect(FileNameText.clean(" Invoice.PDF ", for: pdf) == "Invoice"); #expect(FileNameText.clean("Invoice", for: pdf) == "Invoice")
    #expect(FileNameText.clean("Invoice.docx", for: pdf) == "Invoice.docx"); #expect(FileNameText.clean("Version 1.2", for: pdf) == "Version 1.2")
}

@MainActor @Suite struct UnsavedResultsTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("Unsaved \(UUID().uuidString)", isDirectory: true)
    /// A job's folder as it looks after iOS has closed the app.
    private func job(_ names: [String]) throws -> (folder: URL, files: [URL]) {
        let folder = home.appendingPathComponent(UUID().uuidString, isDirectory: true), files = names.map { folder.appendingPathComponent($0) }
        for file in files {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        return (folder, files)
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func offersOnlyWhatIsNotSaved() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(!UnsavedResults(home: home).isDue)
        let split = try job(["Part 1.pdf", "more/Part 2.pdf"]), saved = try job(["Saved.pdf"]), stopped = try job(["Half.pdf"])
        UnsavedResults.note(split.files, in: split.folder); UnsavedResults.note([split.files[1]], in: split.folder)
        UnsavedResults.note(saved.files, in: saved.folder); UnsavedResults.note([], in: saved.folder)

        let found = UnsavedResults(home: home)
        #expect(found.isDue && found.files.map(\.lastPathComponent) == ["Part 2.pdf"])
        #expect(!exists(saved.folder) && !exists(stopped.folder))
        found.clear()
        #expect(!found.isDue && found.files.isEmpty && !exists(split.folder))
        #expect(!UnsavedResults(home: home).isDue)
    }
    /// An update of the app gives its folder another path.
    @Test func findsThemAfterTheAppWasUpdated() throws {
        let made = try job(["Merged.pdf"]), moved = home.deletingLastPathComponent().appendingPathComponent("Moved \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: moved) }
        UnsavedResults.note(made.files, in: made.folder)
        try FileManager.default.moveItem(at: home, to: moved)
        let file = try #require(UnsavedResults(home: moved).files.first)
        #expect(exists(file) && file.lastPathComponent == "Merged.pdf")
    }
    @Test func words() {
        #expect(UnsavedText.title(loose: 1, of: 1) == "This file isn't saved yet"); #expect(UnsavedText.title(loose: 3, of: 3) == "These files aren't saved yet")
        #expect(UnsavedText.title(loose: 9, of: 10) == "9 of 10 files aren't saved yet"); #expect(UnsavedText.title(loose: 1, of: 10) == "1 of 10 files isn't saved yet")
        let files = ["A.pdf", "B.pdf"].map { URL(fileURLWithPath: "/\($0)") }
        #expect(UnsavedText.offer([files[0]]) == "PDF 100 was closed before you could save “A.pdf”."); #expect(UnsavedText.offer(files) == "PDF 100 was closed before you could save 2 files.")
    }
}

@Suite struct AttachmentNameTests {
    @Test func namesFromInsideAFileStayInTheirFolder() {
        #expect(FileNameText.attachment("../../Library/x.plist") == "x.plist")
        #expect(FileNameText.attachment("a\\b\\Budget.xlsx") == "Budget.xlsx")
        #expect(FileNameText.attachment("..") == "Attachment" && FileNameText.attachment("") == "Attachment")
    }
}

#if canImport(UIKit)
/// A name that doesn't exist draws nothing, and only this test would notice.
@Test func everyToolHasAnIcon() { for tool in Catalog.all { let icon = UIImage(systemName: tool.icon); #expect(icon != nil, "\(tool.id): \(tool.icon)") } }

@Test func sharingOneFileKeepsOnlyThatOne() {
    var files = (1...3).map { OutputFile(url: URL(fileURLWithPath: "/Part \($0).pdf")) }
    files[0].isSent = true
    files[1].saved = URL(fileURLWithPath: "/Documents/Part 2.pdf")
    #expect(files.map(\.isKept) == [true, true, false])
}

@MainActor @Suite struct ToolChainTests {
    private let merged = InputFile(url: URL(fileURLWithPath: "/Jobs/Merged.pdf")), other = InputFile(url: URL(fileURLWithPath: "/Other.pdf"))

    @Test func toolsOpenedFromAResultCloseTogether() {
        let app = AppModel()
        app.tab = .tools; app.toolsPath = [.group(.organize), .tool("merge", [other])]
        ToolChain.open("compress", [merged], in: app)
        ToolChain.open("sign", [merged], in: app)
        #expect(app.toolsPath.count == 4 && ToolChain.closing(app.toolsPath) == [.group(.organize)])
    }
    /// The merge below may hold a file that isn't saved.
    @Test func aToolOpenedByALinkClosesAlone() {
        let app = AppModel()
        app.tab = .tools; app.toolsPath = [.group(.organize), .tool("merge", [other])]
        let before = app.toolsPath
        app.open(.tool("rotate", [other]))
        #expect(ToolChain.closing(app.toolsPath) == before)
        ToolChain.open("encrypt", [merged], in: app)
        #expect(ToolChain.closing(app.toolsPath) == before)
        // The same step taken from another result before must not count here.
        app.toolsPath = [.tool("ocr", [other]), .tool("encrypt", [merged])]
        #expect(ToolChain.closing(app.toolsPath) == [.tool("ocr", [other])])
        #expect(ToolChain.closing([.tool("rotate", [other])]).isEmpty && ToolChain.closing([]).isEmpty)
    }
}

/// Real files, drawn here so the tests need nothing from outside.
@MainActor private enum Made {
    static func pdf(_ titles: [String], password: String? = nil, name: String = "Test", in folder: JobFolder) throws -> InputFile {
        let page = CGRect(x: 0, y: 0, width: 300, height: 400)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for t in titles { c.beginPage(); (t as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40)]) }
        }
        let url = folder.url.appendingPathComponent("\(name).pdf")
        if let password {
            let document = try #require(PDFDocument(data: data))
            #expect(document.write(to: url, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password]))
        } else { try data.write(to: url) }
        return InputFile(url: url)
    }
    static func ink(_ image: CGImage) -> Int {
        guard let c = PageImage.bitmap(width: image.width, height: image.height, gray: true) else { return -1 }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = c.data else { return -1 }
        // Rows can end with padding, which isn't part of the picture.
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var dark = 0
        for y in 0..<image.height { for x in 0..<image.width where bytes[y * c.bytesPerRow + x] < 100 { dark += 1 } }
        return dark
    }
}

@MainActor @Suite struct ToolSessionTests {
    let folder = JobFolder()
    @Test func readsFilesAndDropsTheWrongKind() async throws {
        let a = try Made.pdf(["1", "2", "3"], name: "A", in: folder), b = try Made.pdf(["1"], name: "B", in: folder)
        let photo = InputFile(url: folder.url.appendingPathComponent("p.jpg"))
        let session = ToolSession(tool: try tool("merge"), files: [a, photo, a, b])
        #expect(session.files == [a, b] && session.hasEnoughFiles)
        await session.load()
        #expect(session.totalPages == 4 && session.pageCount == 1 && session.isLoaded && session.damaged == nil)
        await session.add([a])
        #expect(session.files.count == 3 && session.buttonTitle == "Merge 3 files")
        let one = ToolSession(tool: try tool("extract"), files: [a, b])
        #expect(one.files == [a] && one.takeLimitNote() != nil && one.takeLimitNote() == nil)
        #expect(session.takeLimitNote() == nil)
        await session.add(Array(repeating: b, count: session.tool.input.max))
        #expect(session.files.count == session.tool.input.max && session.takeLimitNote()?.hasPrefix("3 files were left out") == true)
    }
    @Test func opensALockedFileOnlyWithItsPassword() async throws {
        let file = try Made.pdf(["Secret"], password: "right", in: folder)
        let session = ToolSession(tool: try tool("compress"), files: [file])
        await session.load()
        #expect(session.locked == [file])
        #expect(await session.unlock(file, password: "wrong") == false)
        #expect(await session.unlock(file, password: "right"))
        #expect(session.locked.isEmpty && session.pageCount == 1 && session.files.first?.password == "right")
    }
    @Test func checksThePasswordBeforeRemovingIt() async throws {
        let file = try Made.pdf(["Secret"], password: "right", in: folder)
        let session = ToolSession(tool: try tool("unlock"), files: [file])
        await session.load()
        #expect(session.locked.isEmpty && session.needsPassword && session.problem != nil)
        session.form.values["password"] = .string("wrong")
        #expect(await session.filesForJob() == nil)
        #expect(session.problems["password"] != nil)
        session.form.values["password"] = .string("right")
        #expect(await session.filesForJob()?.first?.password == "right")
    }
    @Test func asksForThePasswordOnlyIfItIsNotKnown() async throws {
        let locked = try Made.pdf(["Secret"], password: "right", name: "Locked", in: folder), free = try Made.pdf(["Open"], name: "Free", in: folder), t = try tool("unlock")
        var known = locked
        known.password = "right"
        // A file that opens without a password can still need the owner's.
        for (files, asks) in [([locked], true), ([known], false), ([known, free], true)] {
            let session = ToolSession(tool: t, files: files)
            await session.load()
            #expect(session.hidden.contains("password") != asks && (session.tip != nil) == asks)
        }
    }
    @Test func asksForPagesOnlyIfThereAreSeveral() async throws {
        let long = try Made.pdf(["1", "2", "3"], name: "Long", in: folder), short = try Made.pdf(["1"], name: "Short", in: folder)
        let text = ToolSession(tool: try tool("to-text"), files: [long, short])
        await text.load()
        text.form.values["pages"] = .string("2")
        #expect(text.hidden.isEmpty && text.problem != nil)
        // What was typed goes with the field, or the button would stay gray for good.
        text.remove(at: 0)
        #expect(text.hidden == ["pages"] && text.form.values.string("pages").isEmpty && text.problem == nil)
        let poster = ToolSession(tool: try tool("poster"), files: [long])
        await poster.load()
        poster.form.values["page"] = .number(3)
        #expect(poster.hidden.isEmpty && poster.problem == nil)
        await poster.replace([short])
        #expect(poster.hidden == ["page"] && poster.form.values.int("page") == 1 && poster.problem == nil)
    }
    @Test func tipsAreAboutTheseFiles() throws {
        let t = try tool("from-office")
        func tip(_ names: String...) -> String? { ToolSession(tool: t, files: names.map { InputFile(url: URL(fileURLWithPath: "/\($0)")) }).tip }
        #expect(t.tip != nil && tip("Trip plan.odt") == nil && tip("Trip plan.odt", "Talk.key") == t.tip)
    }
    @Test func noticesDamage() async throws {
        let url = folder.url.appendingPathComponent("Broken.pdf")
        try Data("not a pdf".utf8).write(to: url)
        let session = ToolSession(tool: try tool("rotate"), files: [InputFile(url: url)])
        await session.load()
        #expect(session.damaged != nil)
    }
}

@MainActor @Suite struct DrawingTests {
    let folder = JobFolder()
    @Test func thumbnailsFollowTheFile() async throws {
        let file = try Made.pdf(["Hello"], in: folder)
        let first = try #require(await Thumbnails.shared.image(for: file, page: 0, width: 100))
        #expect(abs(first.size.width - 100) < 2 && abs(first.size.height - 133) < 3)
        let drawn = try #require(first.cgImage)
        #expect(Made.ink(drawn) > 50)
        #expect(Thumbnails.shared.cached(file, page: 0, width: 100) === first)
        let empty = try Made.pdf([""], in: folder)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: empty.url.path)
        let second = try #require(await Thumbnails.shared.image(for: empty, page: 0, width: 100))
        let blank = try #require(second.cgImage)
        #expect(Made.ink(blank) == 0)
        #expect(await Thumbnails.shared.image(for: file, page: 99, width: 100) == nil)
    }
    @Test func samplesCopyPagesAndAddEmptyOnes() throws {
        let file = try Made.pdf(["One", "Two", "Three"], in: folder)
        let copy = try SampleCopy.make(file, pages: [2, nil, 0], in: folder.url)
        let document = try #require(PDFDocument(url: copy.url))
        #expect(document.pageCount == 3 && copy.name == file.name)
        #expect(document.page(at: 0)?.string?.contains("Three") == true)
        let middle = (document.page(at: 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(middle.isEmpty)
        #expect(document.page(at: 2)?.string?.contains("One") == true)
    }
    @Test func seesARealDifferenceOnly() throws {
        let a = try PDFSource.document(Made.pdf(["Hello"], name: "a", in: folder)), b = try PDFSource.document(Made.pdf(["World"], name: "b", in: folder))
        let p = try #require(a.page(at: 0)), q = try #require(b.page(at: 0))
        let x = try PageImage.render(p, dpi: 72), y = try PageImage.render(q, dpi: 72)
        #expect(PictureDiff.differs(x, y)); #expect(!PictureDiff.differs(x, x))
    }
    /// Compress must not show one file's sizes beside another.
    @Test func sizesBelongToOneFile() async throws {
        let a = try Made.pdf(["One", "Two"], name: "a", in: folder), b = try Made.pdf(["Three"], name: "b", in: folder), t = try tool("compress")
        let facts = await FileFacts.read(a), estimate = SizeEstimate()
        let first = Task { await estimate.start(t, file: a, facts: facts) }
        for _ in 0..<1000 where estimate.texts.isEmpty { await Task.yield() }
        #expect(Set(estimate.texts.keys) == ["light", "balanced", "strong"])
        // Nothing is known about the second file, so there is nothing to show, not even when the first estimate ends late.
        await estimate.start(t, file: b, facts: FileFacts())
        #expect(estimate.texts.isEmpty)
        await first.value
        #expect(estimate.texts.isEmpty)
    }
    @Test func colorsRoundTrip() { for c in ColorSwatches.presets { #expect(ColorSwatches.hex(of: Color(cgColor: CGColor.hex(c.hex))) == c.hex) } }
}

@MainActor @Suite struct ToolRunTests {
    let folder = JobFolder()
    private func settle(_ run: ToolRun) async { for _ in 0..<600 where run.isRunning { try? await Task.sleep(for: .milliseconds(50)) } }

    @Test func runsAJobAndCleansUpAfterIt() async throws {
        let file = try Made.pdf(["One", "Two", "Three"], in: folder), t = try tool("rotate")
        let before = try Data(contentsOf: file.url)
        var run: ToolRun? = ToolRun()
        run?.start(t, files: [file], options: OptionValues(defaultsFor: t), payload: .pages([PageSlot(source: 0, rotation: 90), PageSlot(source: 1), PageSlot(source: 2)]), pages: 3)
        #expect(run?.isRunning == true)
        // The job itself starts a moment later.
        for _ in 0..<100 where !UIApplication.shared.isIdleTimerDisabled { try await Task.sleep(for: .milliseconds(5)) }
        #expect(UIApplication.shared.isIdleTimerDisabled)
        if let run { await settle(run) }
        guard case let .done(outcome)? = run?.phase else { Issue.record("The job didn't finish"); return }
        let url = try #require(outcome.result.files.first)
        let made = try #require(PDFDocument(url: url))
        #expect(made.pageCount == 3 && made.page(at: 0)?.rotation == 90 && made.page(at: 1)?.rotation == 0)
        #expect(outcome.sizeAfter > 0 && !UIApplication.shared.isIdleTimerDisabled)
        // If iOS closed the app now, the next start would offer this file.
        #expect(FileManager.default.fileExists(atPath: outcome.folder.url.appendingPathComponent(UnsavedResults.noteName).path))
        #expect(try Data(contentsOf: file.url) == before)
        run = nil
    }
    @Test func explainsAFailure() async throws {
        let url = folder.url.appendingPathComponent("Broken.pdf")
        try Data("not a pdf".utf8).write(to: url)
        let run = ToolRun(), t = try tool("rotate")
        run.start(t, files: [InputFile(url: url)], options: OptionValues(defaultsFor: t), payload: .pages([PageSlot(source: 0, rotation: 90)]))
        await settle(run)
        guard case let .failed(error) = run.phase else { Issue.record("Expected a failure"); return }
        #expect(!error.title.isEmpty && !error.message.isEmpty && run.details.contains("Broken.pdf"))
        run.reset(); #expect(run.isReady)
    }
    @Test func stopsWhenAsked() async throws {
        let file = try Made.pdf((1...60).map(String.init), in: folder), t = try tool("to-png")
        let run = ToolRun()
        run.start(t, files: [file], options: OptionValues(defaultsFor: t), pages: 60)
        try await Task.sleep(for: .milliseconds(80))
        run.cancel()
        #expect(run.isReady)
        try await Task.sleep(for: .seconds(1))
        #expect(run.isReady && !UIApplication.shared.isIdleTimerDisabled)
    }
    @Test func foldersDisappearWithTheirOwner() {
        var one: JobFolder? = JobFolder()
        let path = one?.url.path ?? ""
        #expect(FileManager.default.fileExists(atPath: path))
        one = nil
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}

/// Reads a picture with large, clear words, the whole way the app does it.
@Suite(.serialized) struct TextRecognitionTests {
    private let folder = JobFolder()
    private static let words = ["GARDEN", "WINDOW", "LETTER"], size = CGSize(width: 1200, height: 900)

    private static func picture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let look: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 130), .foregroundColor: UIColor.black]
            for (n, word) in words.enumerated() { (word as NSString).draw(at: CGPoint(x: 120, y: 90 + 250 * n), withAttributes: look) }
        }
    }

    @Test func aPhotoBecomesText() async throws {
        let picture = Self.picture(), url = folder.url.appendingPathComponent("Photo.png")
        try #require(picture.pngData()).write(to: url)
        try await check("ocr-text", InputFile(url: url), picture) { $0.text ?? "" }
    }

    @Test func aScanBecomesSearchable() async throws {
        let picture = Self.picture(), url = folder.url.appendingPathComponent("Scan.pdf")
        let page = CGRect(x: 0, y: 0, width: 600, height: 450)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in context.beginPage(); picture.draw(in: page) }
        let before = (PDFDocument(url: url)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(before.isEmpty)
        try await check("ocr", InputFile(url: url), picture) { result in
            let out = try #require(result.files.first)
            return try #require(PDFDocument(url: out)).string ?? ""
        }
    }

    /// Runs the real tool. The words must come out wherever Vision works, and the reason must be plain wherever it doesn't.
    private func check(_ id: ToolID, _ file: InputFile, _ picture: UIImage, _ text: (ToolResult) throws -> String) async throws {
        let probe = await Self.probe(try #require(picture.cgImage))
        print(probe.text)
        let job = try ToolJob(tool: id, files: [file], options: OptionValues(defaultsFor: tool(id)), directory: folder.url.appendingPathComponent("out"))
        do {
            let found = try text(try await ToolEngine.run(job)).uppercased()
            for word in Self.words { #expect(found.contains(word), "\(word) is missing in \"\(found)\"\n\(probe.text)") }
        } catch let error as ToolError {
            guard !probe.works else { Issue.record("\(id): \(error.title). \(error.message)\n\(probe.text)"); return }
            // Where Vision answers but never sees a word, the tool can't know more than that either.
            let plain = ["The text couldn't be read", "Reading the text took too long"] + (probe.ran ? ["No text found"] : [])
            #expect(plain.contains(error.title), "\(error.title). \(error.message)\n\(probe.text)")
            withKnownIssue("Vision can't read text on this machine, so \(id) could only be checked for its message") { Issue.record("\(probe.text)") }
        }
    }

    private struct Outcome: Sendable {
        /// `ran` is true if Vision gave any answer without an error, even an empty one.
        var works = false, ran = false, lines: [String] = []
        var text: String { lines.map { "PROBE app, \($0)" }.joined(separator: "\n") }
    }
    /// Asks Vision directly, so a failure names its own error and not only ours.
    private static func probe(_ image: CGImage) async -> Outcome {
        let (answers, send) = AsyncStream.makeStream(of: Outcome.self)
        DispatchQueue(label: "probe").async { send.yield(look(image)) }
        DispatchQueue(label: "probe.clock").asyncAfter(deadline: .now() + 120) { send.yield(Outcome(lines: ["Vision gave no answer in 120 seconds"])) }
        for await answer in answers { return answer }
        return Outcome()
    }
    private static func look(_ image: CGImage) -> Outcome {
        var out = Outcome(lines: ["\(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) cores"])
        let ways: [(name: String, level: VNRequestTextRecognitionLevel, processor: Bool)] = [("accurate", .accurate, false), ("accurate on the processor", .accurate, true), ("fast on the processor", .fast, true)]
        for way in ways {
            do {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = way.level
                request.recognitionLanguages = ["en-US"]
                if way.processor {
                    for (stage, devices) in try request.supportedComputeStageDevices {
                        let processor = devices.first { if case .cpu = $0 { return true } else { return false } }
                        if let processor { request.setComputeDevice(processor, for: stage) } else { out.lines.append("\(way.name): \(stage.rawValue) has no processor") }
                    }
                }
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                out.ran = true
                let found = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                if words.contains(where: { found.uppercased().contains($0) }) { out.works = true }
                out.lines.append("\(way.name): read \"\(found)\"")
            } catch {
                let e = error as NSError
                let line = "\(way.name): failed, domain \(e.domain), code \(e.code), \(e.localizedDescription), \(String(reflecting: error))"
                out.lines.append(line.replacingOccurrences(of: "\n", with: " "))
            }
        }
        return out
    }
}
#endif
