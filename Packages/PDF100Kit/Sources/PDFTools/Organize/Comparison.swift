import CoreGraphics
import CoreText
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// A page of the old file and the page of the new file it became.
public struct PagePair: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        /// The words are the same. The page can still look different; `Comparison.image` shows that.
        case same
        case changed
        /// Only in the new file.
        case added
        /// Only in the old file.
        case removed
    }
    /// Position in the list of pairs.
    public var id: Int
    /// Zero-based page of the old file, or nil if the page is new.
    public var left: Int?
    /// Zero-based page of the new file, or nil if the page is gone.
    public var right: Int?
    public var kind: Kind
    /// Words that are gone, on the old page.
    public var removedMarks: [PageMark.Rect] = []
    /// New words, on the new page.
    public var addedMarks: [PageMark.Rect] = []
    /// Where words are gone, on the new page.
    public var gapMarks: [PageMark.Rect] = []
    public var removedWords = 0
    public var addedWords = 0
}

/// Finds what changed between two versions of a file.
public enum Comparison {
    /// Matches the pages of both files by their words, so an inserted page doesn't shift the rest, and marks changed words.
    public static func pages(_ a: InputFile, _ b: InputFile) throws -> [PagePair] { try pages(PDFSource.document(a), PDFSource.document(b)) { _ in } }

    static func pages(_ a: PDFDocument, _ b: PDFDocument, _ report: (Double) -> Void) throws -> [PagePair] {
        let total = Double(a.pageCount + b.pageCount)
        var lexicon = TextDiff.Lexicon()
        func read(_ d: PDFDocument, _ offset: Int) throws -> (words: [[(word: String, range: NSRange)]], bags: [[Int32]]) {
            var words: [[(word: String, range: NSRange)]] = [], bags: [[Int32]] = []
            for i in 0..<d.pageCount {
                try Task.checkCancellation()
                let list = autoreleasepool { TextDiff.words(d.page(at: i)?.string ?? "") }
                words.append(list); bags.append(lexicon.bag(list.map(\.word)))
                report(Double(offset + i + 1) / total * 0.5)
            }
            return (words, bags)
        }
        let old = try read(a, 0), new = try read(b, a.pageCount)
        // Pages without words are matched by how they look.
        let thumbs = try [(a, old.bags), (b, new.bags)].map { d, bags -> [Int: [UInt8]] in
            var out: [Int: [UInt8]] = [:]
            for i in bags.indices where bags[i].count < 3 {
                try Task.checkCancellation()
                if let page = d.page(at: i) { out[i] = try autoreleasepool { try grayPixels(page, width: 60, height: 80) } }
            }
            return out
        }
        let matched = TextDiff.align(a.pageCount, b.pageCount, least: 0.35) { i, j in
            if let x = thumbs[0][i], let y = thumbs[1][j] { let s = PictureRegions.likeness(x, y); return s > 0.8 ? s : 0 }
            return TextDiff.likeness(old.bags[i], new.bags[j])
        }
        var out: [PagePair] = []
        for (n, m) in matched.enumerated() {
            try Task.checkCancellation()
            var pair = PagePair(id: n, left: m.0, right: m.1, kind: m.0 == nil ? .added : m.1 == nil ? .removed : .same)
            if let i = m.0, let j = m.1, let p = a.page(at: i), let q = b.page(at: j) { autoreleasepool { mark(&pair, p, old.words[i], q, new.words[j]) } }
            out.append(pair)
            report(0.5 + 0.5 * Double(n + 1) / Double(matched.count))
        }
        return out
    }

    private static func mark(_ pair: inout PagePair, _ p: PDFPage, _ x: [(word: String, range: NSRange)], _ q: PDFPage, _ y: [(word: String, range: NSRange)]) {
        let steps = TextDiff.steps(x.map(\.word), y.map(\.word))
        var gone: [ClosedRange<Int>] = [], fresh: [ClosedRange<Int>] = [], gaps: [Int] = [], at = 0, lost = false, replaced = false
        /// Neighbours become one range, so a changed sentence is one mark per line.
        func add(_ i: Int, _ list: inout [ClosedRange<Int>]) { if let l = list.last, l.upperBound + 1 == i { list[list.count - 1] = l.lowerBound...i } else { list.append(i...i) } }
        /// Ends a run of changes. Words that went with nothing new in their place leave a gap.
        func endRun() { if lost, !replaced { gaps.append(at) }; lost = false; replaced = false }
        for s in steps {
            switch s {
            case .same(_, let j): endRun(); at = j + 1
            case .added(let j): add(j, &fresh); at = j + 1; replaced = true; pair.addedWords += 1
            case .removed(let i): add(i, &gone); lost = true; pair.removedWords += 1
            }
        }
        endRun()
        guard !gone.isEmpty || !fresh.isEmpty else { return }
        pair.kind = .changed
        func range(_ r: ClosedRange<Int>, _ w: [(word: String, range: NSRange)]) -> NSRange { NSUnionRange(w[r.lowerBound].range, w[r.upperBound].range) }
        pair.removedMarks = gone.flatMap { boxes(p, range($0, x)) }
        pair.addedMarks = fresh.flatMap { boxes(q, range($0, y)) }
        // A thin bar after the word before the gap, or before the first word.
        for g in gaps where !y.isEmpty {
            let before = g > 0
            guard let r = before ? boxes(q, y[min(g, y.count) - 1].range).last : boxes(q, y[0].range).first else { continue }
            pair.gapMarks.append(PageMark.Rect(x: before ? r.x + r.width + 0.5 : r.x - 2.5, y: r.y - 1, width: 2, height: r.height + 2))
        }
    }

    /// Boxes around a range of a page's text, one per line, measured from the top left of the upright page.
    private static func boxes(_ page: PDFPage, _ range: NSRange) -> [PageMark.Rect] {
        let g = geometry(page)
        func convert(_ r: CGRect) -> PageMark.Rect? {
            guard r.width > 0.1, r.height > 0.1, r.width.isFinite, r.height.isFinite else { return nil }
            let t = g.fromTop([Double(r.minX), Double(r.minY), Double(r.maxX), Double(r.maxY)])
            return PageMark.Rect(x: t.left, y: t.top, width: t.width, height: t.height)
        }
        let wanted = ((page.string ?? "") as NSString)
        guard NSMaxRange(range) <= wanted.length else { return [] }
        // The selection can start elsewhere in files with odd fonts, so its text is checked.
        if let s = page.selection(for: range), TextDiff.words(s.string ?? "").map(\.word) == TextDiff.words(wanted.substring(with: range)).map(\.word) {
            let lines = s.selectionsByLine().compactMap { convert($0.bounds(for: page)) }
            if !lines.isEmpty { return lines }
        }
        // Letter by letter, starting a new box where the line changes.
        var out: [CGRect] = []
        for i in range.location..<NSMaxRange(range) {
            let r = page.characterBounds(at: i)
            guard r.width > 0, r.height > 0 else { continue }
            if let last = out.last, r.midY > last.minY, r.midY < last.maxY, r.minX >= last.minX - 1, r.minX < last.maxX + r.height { out[out.count - 1] = last.union(r) } else { out.append(r) }
        }
        return out.compactMap(convert)
    }
    private static func geometry(_ page: PDFPage) -> PageGeometry {
        let b = page.bounds(for: .cropBox)
        return PageGeometry(x: Double(b.minX), y: Double(b.minY), width: Double(b.width), height: Double(b.height), rotation: page.rotation)
    }
    /// A page as gray bytes, rows from the top, stretched to the given size.
    private static func grayPixels(_ page: PDFPage, width: Int, height: Int) throws -> [UInt8] {
        guard let c = PageImage.bitmap(width: width, height: height, gray: true) else { throw noMemory }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        c.setFillColor(gray: 1, alpha: 1); c.fill(full)
        c.interpolationQuality = .high
        page.drawUpright(in: c, rect: full)
        guard let data = c.data else { throw noMemory }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var out: [UInt8] = []
        out.reserveCapacity(width * height)
        for y in 0..<height { out.append(contentsOf: UnsafeBufferPointer(start: bytes + y * c.bytesPerRow, count: width)) }
        return out
    }
    private static let noMemory = ToolError("Not enough memory", "Close other apps and try again.")

    /// Places where two pages look different, measured from the top left of the new page.
    static func visualMarks(_ p: PDFPage, _ q: PDFPage) throws -> [PageMark.Rect] {
        let s = p.displaySize, t = q.displaySize
        guard t.width > 0, t.height > 0, s.height > 0 else { return [] }
        let whole = PageMark.Rect(x: 0, y: 0, width: Double(t.width), height: Double(t.height))
        if abs(s.width / s.height - t.width / t.height) > 0.02 { return [whole] }
        let scale = min(1.4, 1600 / max(t.width, t.height))
        let w = max(1, Int(t.width * scale)), h = max(1, Int(t.height * scale))
        let boxes = PictureRegions.find(try grayPixels(p, width: w, height: h), try grayPixels(q, width: w, height: h), width: w, height: h)
        let k = 1 / Double(scale)
        return boxes.map { PageMark.Rect(x: Double($0.left) * k, y: Double($0.top) * k, width: Double($0.right - $0.left) * k, height: Double($0.bottom - $0.top) * k) }
    }

    // MARK: Pictures

    private static let removedColor = "#C8102E", addedColor = "#1A7F4B"
    /// The same colors at 24% over white. Apple's viewer ignores how see-through a highlight is, so these are pale by themselves.
    private static let removedTint = "#F2C6CD", addedTint = "#C8E0D4"

    /// Pictures of both pages, `width` pixels wide, and one of the new page with every change marked:
    /// new words on green, a red bar where words are gone, and a frame around anything else that looks different.
    /// A missing page is an empty sheet. If the page is gone, the marked picture shows the old one.
    public static func image(_ pair: PagePair, _ a: InputFile, _ b: InputFile, width: CGFloat) throws -> (left: CGImage, right: CGImage, overlay: CGImage) {
        let old = try pair.left.map { i -> PDFPage in guard let p = try PDFSource.document(a).page(at: i) else { throw ToolError.damaged }; return p }
        let new = try pair.right.map { i -> PDFPage in guard let p = try PDFSource.document(b).page(at: i) else { throw ToolError.damaged }; return p }
        guard let shown = new ?? old else { throw ToolError.noPages }
        let size = shown.displaySize
        let left = try picture(old, size, width) { _, _ in }
        let right = try picture(new, size, width) { _, _ in }
        let visual = pair.kind == .same ? try visualMarks(old ?? shown, shown) : []
        let overlay = try picture(shown, size, width) { c, page in drawMarks(pair, visual, isNew: new != nil, in: c, page) }
        return (left, right, overlay)
    }
    private static func picture(_ page: PDFPage?, _ fallback: CGSize, _ width: CGFloat, _ over: (CGContext, CGRect) -> Void) throws -> CGImage {
        let size = page?.displaySize ?? fallback
        guard size.width > 0, size.height > 0 else { throw ToolError.damaged }
        let w = max(1, min(width, 4000)), h = max(1, min(w * size.height / size.width, 8000))
        guard let c = PageImage.bitmap(width: Int(w), height: Int(h)) else { throw noMemory }
        let full = CGRect(x: 0, y: 0, width: Int(w), height: Int(h))
        c.setFillColor(gray: 1, alpha: 1); c.fill(full)
        c.interpolationQuality = .high
        page?.drawUpright(in: c, rect: full)
        c.scaleBy(x: full.width / size.width, y: full.height / size.height)
        over(c, CGRect(origin: .zero, size: size))
        guard let image = c.makeImage() else { throw noMemory }
        return image
    }
    /// Draws the marks of one page in a context measured in the page's points, origin bottom left.
    private static func drawMarks(_ pair: PagePair, _ visual: [PageMark.Rect], isNew: Bool, in c: CGContext, _ page: CGRect) {
        func box(_ r: PageMark.Rect) -> CGRect { CGRect(x: page.minX + CGFloat(r.x), y: page.maxY - CGFloat(r.y + r.height), width: CGFloat(r.width), height: CGFloat(r.height)) }
        let color = isNew ? addedColor : removedColor
        c.saveGState()
        defer { c.restoreGState() }
        if pair.kind == .added || pair.kind == .removed {
            c.setStrokeColor(.hex(color)); c.setLineWidth(6); c.stroke(page.insetBy(dx: 3, dy: 3))
            return
        }
        for r in isNew ? pair.addedMarks : pair.removedMarks {
            let b = box(r).insetBy(dx: -1, dy: -1)
            c.setFillColor(.hex(color, alpha: 0.24)); c.fill(b)
            c.setFillColor(.hex(color))
            // An underline for new words and a line through old ones, so color isn't the only sign.
            c.fill(CGRect(x: b.minX, y: isNew ? b.minY : b.midY - 0.6, width: b.width, height: 1.2))
        }
        if isNew { c.setFillColor(.hex(removedColor)); for r in pair.gapMarks { c.fill(box(r)) } }
        c.setStrokeColor(.hex(color)); c.setLineWidth(1.5)
        for r in visual { c.stroke(box(r).insetBy(dx: -2, dy: -2).intersection(page.insetBy(dx: 1, dy: 1))) }
    }

    // MARK: Report

    static func report(_ pairs: [PagePair], _ visual: [Int: [PageMark.Rect]], _ a: InputFile, _ b: InputFile, _ old: PDFDocument, _ new: PDFDocument, _ progress: (Int, Int) -> Void) throws -> Data {
        let canvas = try PDFCanvas(info: [kCGPDFContextTitle: "Changes from \(a.name) to \(b.name)"])
        let first = new.page(at: 0)?.displaySize ?? .zero
        let short = min(first.width, first.height), isLetter = abs(short - 612) < 3
        let paper = Paper.size(isLetter ? "letter" : "a4"), sheet = CGSize(width: paper.height, height: paper.width), margin: CGFloat = 36
        let ink = CGColor.hex("#1B1A1C"), soft = CGColor.hex("#6B676D")
        let changed = pairs.filter { $0.kind != .same || visual[$0.id] != nil }

        var signs: [Sign] = [], sheets = 0
        // Summary, as many sheets as it needs.
        var rest = changed.map { line($0, visual[$0.id] != nil) }, isFirst = true
        repeat {
            canvas.page(sheet) { c in
                var y = sheet.height - margin - 22
                func write(_ s: String, _ size: CGFloat, _ color: CGColor, bold: Bool = false, x: CGFloat = 36) {
                    fitted(s, TextLine.font(size, bold: bold), color, sheet.width - margin - x).draw(in: c, at: CGPoint(x: x, y: y))
                }
                if isFirst {
                    write("What changed", 24, ink, bold: true); y -= 30
                    write("Before: \(a.name), \(PageWords.pages(old.pageCount))", 12, ink); y -= 18
                    write("After: \(b.name), \(PageWords.pages(new.pageCount))", 12, ink); y -= 28
                    write(summary(pairs, visual), 14, ink, bold: true); y -= 24
                    func sign(_ text: String, _ draw: (CGRect) -> Void) { draw(CGRect(x: margin, y: y - 1, width: 10, height: 10)); write(text, 11, soft, x: margin + 18); y -= 17 }
                    sign("Green with an underline: new") { c.setFillColor(.hex(addedTint)); c.fill($0) }
                    sign("Red with a line through it: gone") { c.setFillColor(.hex(removedTint)); c.fill($0) }
                    sign("Red bar: words are gone here") { c.setFillColor(.hex(removedColor)); c.fill(CGRect(x: $0.midX - 1, y: $0.minY, width: 2, height: $0.height)) }
                    sign("Framed: looks different") { c.setStrokeColor(.hex(addedColor)); c.setLineWidth(1); c.stroke($0.insetBy(dx: 0.5, dy: 0.5)) }
                    y -= 10
                }
                while !rest.isEmpty, y > margin + 6 { write(rest.removeFirst(), 12, ink); y -= 18 }
            }
            isFirst = false; sheets += 1
        } while !rest.isEmpty

        for (n, pair) in changed.enumerated() {
            try Task.checkCancellation()
            autoreleasepool {
                canvas.page(sheet) { c in
                    fitted(line(pair, visual[pair.id] != nil), TextLine.font(12, bold: true), ink, sheet.width - 2 * margin).draw(in: c, at: CGPoint(x: margin, y: sheet.height - margin - 4))
                    let half = (sheet.width - 2 * margin - 18) / 2
                    let area = CGRect(x: margin, y: margin, width: half, height: sheet.height - 2 * margin - 40)
                    signs += side(c, area, pair.left.flatMap { old.page(at: $0) }, "Before", pair, [], isNew: false, soft, sheet: sheets + n)
                    signs += side(c, area.offsetBy(dx: half + 18, dy: 0), pair.right.flatMap { new.page(at: $0) }, "After", pair, visual[pair.id] ?? [], isNew: true, soft, sheet: sheets + n)
                }
            }
            progress(n + 1, changed.count)
        }
        let data = canvas.finish()
        guard !signs.isEmpty else { return data }
        let doc = try QPDFDocument(data: data), writer = AnnotationWriter(doc, setter: EditSupport.setter(doc))
        for (n, s) in signs.enumerated() {
            try Task.checkCancellation()
            try writer.add(s.kind, page: s.sheet, rect: .none, color: EditSupport.rgb(s.color), opacity: 1, id: "change-\(n + 1)")
        }
        return try doc.write()
    }
    /// A mark in the report. A PDF note lies over the page, while a box drawn into it would cut its word out of the line when the text is read or copied.
    private struct Sign { var kind: AnnotationWriter.Kind; var sheet: Int; var color: String }

    /// The same marks as in `drawMarks`, for a page shown in `rect`.
    private static func signs(_ pair: PagePair, _ visual: [PageMark.Rect], isNew: Bool, in rect: CGRect, scale k: CGFloat, sheet: Int) -> [Sign] {
        func boxes(_ list: [PageMark.Rect], grow d: CGFloat) -> [ContentRect] {
            list.compactMap { r in
                let whole = CGRect(x: rect.minX + CGFloat(r.x) * k, y: rect.maxY - CGFloat(r.y + r.height) * k, width: CGFloat(r.width) * k, height: CGFloat(r.height) * k)
                let b = whole.insetBy(dx: -d * k, dy: -d * k).intersection(rect)
                return b.isEmpty ? nil : ContentRect(left: Double(b.minX), bottom: Double(b.minY), right: Double(b.maxX), top: Double(b.maxY))
            }
        }
        func frame(_ b: ContentRect, _ color: String, filled: Bool) -> Sign {
            let from = ContentPoint(b.left, b.bottom), to = ContentPoint(b.right, b.top)
            return Sign(kind: .shape(.rectangle, from: from, to: to, lineWidth: 1, filled: filled), sheet: sheet, color: color)
        }
        let color = isNew ? addedColor : removedColor, words = boxes(isNew ? pair.addedMarks : pair.removedMarks, grow: 1)
        var out: [Sign] = []
        if !words.isEmpty {
            out.append(Sign(kind: .highlight(words), sheet: sheet, color: isNew ? addedTint : removedTint))
            // An underline for new words and a line through old ones, so color isn't the only sign.
            out.append(Sign(kind: isNew ? .underline(words) : .strikeout(words), sheet: sheet, color: color))
        }
        if isNew { out += boxes(pair.gapMarks, grow: 0).map { frame($0, removedColor, filled: true) } }
        return out + boxes(visual, grow: 2).map { frame($0, color, filled: false) }
    }
    /// Draws one page with its label. Returns the marks that belong on it.
    private static func side(_ c: CGContext, _ area: CGRect, _ page: PDFPage?, _ label: String, _ pair: PagePair, _ visual: [PageMark.Rect], isNew: Bool, _ soft: CGColor, sheet: Int) -> [Sign] {
        let number = isNew ? pair.right : pair.left
        TextLine(number.map { "\(label), page \($0 + 1)" } ?? "\(label): no such page", font: TextLine.font(10), color: soft).draw(in: c, at: CGPoint(x: area.minX, y: area.maxY + 8))
        guard let page else { return [] }
        let size = page.displaySize
        guard size.width > 0, size.height > 0 else { return [] }
        let k = min(area.width / size.width, area.height / size.height)
        let rect = CGRect(x: area.minX, y: area.maxY - size.height * k, width: size.width * k, height: size.height * k)
        c.saveGState()
        c.clip(to: rect)
        page.drawUpright(in: c, rect: rect)
        c.translateBy(x: rect.minX, y: rect.minY); c.scaleBy(x: k, y: k)
        let isWhole = pair.kind == .added || pair.kind == .removed
        // A frame around the whole page parts no text.
        if isWhole { drawMarks(pair, [], isNew: isNew, in: c, CGRect(origin: .zero, size: size)) }
        c.restoreGState()
        c.setStrokeColor(.hex("#C9C5CC")); c.setLineWidth(0.5); c.stroke(rect)
        return isWhole ? [] : signs(pair, visual, isNew: isNew, in: rect, scale: k, sheet: sheet)
    }
    /// A line of text cut to fit, ending in three dots.
    static func fitted(_ text: String, _ font: CTFont, _ color: CGColor, _ width: CGFloat) -> TextLine {
        let whole = TextLine(text, font: font, color: color)
        guard whole.width > width else { return whole }
        let letters = Array(text)
        var low = 0, high = letters.count
        while low < high {
            let mid = (low + high + 1) / 2
            if TextLine(String(letters[0..<mid]) + "\u{2026}", font: font, color: color).width <= width { low = mid } else { high = mid - 1 }
        }
        return TextLine(String(letters[0..<low]) + "\u{2026}", font: font, color: color)
    }

    static func line(_ p: PagePair, _ looksDifferent: Bool) -> String {
        func words(_ n: Int) -> String { n == 1 ? "1 word" : "\(n) words" }
        switch p.kind {
        case .added: return "Page \((p.right ?? 0) + 1) is new"
        case .removed: return "Page \((p.left ?? 0) + 1) of the old file is gone"
        case .same: return "Page \((p.right ?? 0) + 1): \(looksDifferent ? "same words, looks different" : "no change")"
        case .changed:
            var parts: [String] = []
            if p.addedWords > 0 { parts.append("\(words(p.addedWords)) added") }
            if p.removedWords > 0 { parts.append("\(words(p.removedWords)) removed") }
            return "Page \((p.right ?? 0) + 1): \(parts.joined(separator: ", "))"
        }
    }
    static func summary(_ pairs: [PagePair], _ visual: [Int: [PageMark.Rect]]) -> String {
        let changed = pairs.filter { $0.kind == .changed || visual[$0.id] != nil }.count
        let added = pairs.filter { $0.kind == .added }.count, removed = pairs.filter { $0.kind == .removed }.count
        var parts: [String] = []
        if changed > 0 { parts.append("\(PageWords.pages(changed)) changed") }
        if added > 0 { parts.append("\(PageWords.pages(added)) added") }
        if removed > 0 { parts.append("\(PageWords.pages(removed)) removed") }
        return parts.isEmpty ? "No changes found." : parts.joined(separator: ", ") + "."
    }
}

/// Saves the comparison as a PDF.
struct CompareRunner: ToolRunner {
    static let tools: [ToolID] = ["compare"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        guard job.files.count == 2 else { throw ToolError("Pick two PDFs", "Choose the old version and the new one.") }
        let a = job.files[0], b = job.files[1]
        let old = try PDFSource.document(a), new = try PDFSource.document(b)
        let pairs = try Comparison.pages(old, new) { job.report(ToolProgress($0 * 0.4, "Matching pages")) }
        var visual: [Int: [PageMark.Rect]] = [:]
        for (n, pair) in pairs.enumerated() {
            try Task.checkCancellation()
            if pair.kind == .same, let i = pair.left, let j = pair.right, let p = old.page(at: i), let q = new.page(at: j) {
                let marks = try autoreleasepool { try Comparison.visualMarks(p, q) }
                if !marks.isEmpty { visual[pair.id] = marks }
            }
            job.report(ToolProgress(0.4 + 0.3 * Double(n + 1) / Double(pairs.count), "Page \(n + 1) of \(pairs.count)"))
        }
        let data = try Comparison.report(pairs, visual, a, b, old, new) { n, total in job.report(ToolProgress(0.7 + 0.3 * Double(n) / Double(total), "Drawing page \(n) of \(total)")) }
        let url = try job.save(data, "\(b.name) changes")
        let changed = pairs.filter { $0.kind != .same || visual[$0.id] != nil }
        let rows = changed.prefix(100).map { p -> ReportRow in
            let text = Comparison.line(p, visual[p.id] != nil)
            let cut = text.components(separatedBy: ": ")
            return cut.count == 2 ? ReportRow(cut[0], cut[1]) : ReportRow("Page \((p.right ?? p.left ?? 0) + 1)", p.kind == .added ? "New" : "Gone")
        }
        var notes: [String] = []
        if changed.contains(where: { $0.kind == .changed }) { notes.append("Where words changed, only the words are marked. Look at pictures and layout on those pages yourself.") }
        if changed.count > 100 { notes.append("The list shows the first 100 changes. The saved PDF has all \(changed.count).") }
        return ToolResult(files: [url], message: Comparison.summary(pairs, visual), notes: notes, report: rows.isEmpty ? [] : [ReportSection("Changed pages", Array(rows))])
    }
}
