import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import ToolModel

/// Tools 72 to 74: turn pages upright, straighten them and clean them up.
struct ScanPagesRunner: ToolRunner {
    static let tools: [ToolID] = ["auto-rotate", "deskew", "clean-scan"]
    init() {}
    private struct Made { var url: URL; var changed: Int; var pages: Int; var notes: [String] }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let batch = try await Batch<Made>.run(job) { file, report in
            switch job.tool {
            case "auto-rotate": return try await upright(job, file, report)
            case "deskew": return try await straighten(job, file, report)
            default: return try await clean(job, file, report)
            }
        }
        let changed = batch.done.map(\.value.changed).reduce(0, +)
        let message: String
        switch job.tool {
        case "auto-rotate": message = changed == 0 ? "No page needed turning." : "Turned \(Saved.pages(changed)) upright."
        case "deskew": message = changed == 0 ? "Every page is already straight." : "Straightened \(Saved.pages(changed))."
        default: message = "Cleaned up \(Saved.pages(changed))."
        }
        return ToolResult(files: batch.done.map(\.value.url), message: message, notes: batch.done.flatMap(\.value.notes) + batch.notes)
    }

    // MARK: Upright

    private func upright(_ job: ToolJob, _ file: InputFile, _ report: Reporter) async throws -> Made {
        let document = try PDFSource.structure(file), source = try PDFSource.document(file)
        var notes = Saved.warnings(document, file)
        let count = min(document.pageCount, source.pageCount)
        var turned: [Int] = [], unsure: [Int] = []
        for i in 0..<count {
            try Task.checkCancellation()
            if let page = source.page(at: i) {
                switch try await turn(page) {
                case .fine: break
                case .unsure: unsure.append(i)
                case let .by(quarters):
                    document.page(i)["/Rotate"] = document.newInt((document.geometry(ofPage: i).rotation + quarters * 90) % 360)
                    turned.append(i)
                }
            }
            report(i + 1, count)
            await Task.yield()
        }
        if !unsure.isEmpty { notes.append("\(Saved.list(unsure)) in \(file.name) had too little text to tell which way is up, so \(unsure.count == 1 ? "it stays" : "they stay") as \(unsure.count == 1 ? "it was" : "they were").") }
        let url = job.output("\(file.name) upright", "pdf")
        try document.write(to: url)
        return Made(url: url, changed: turned.count, pages: count, notes: notes)
    }

    private enum Turn { case fine, unsure, by(Int) }

    private func turn(_ page: PDFPage) async throws -> Turn {
        let size = page.displaySize
        // Sharp enough to read normal print, small enough to try four ways.
        let dpi = min(130, 1500 / Double(max(size.width, size.height, 1)) * 72)
        let image = try autoreleasepool { try PageImage.render(page, dpi: CGFloat(dpi), gray: true) }
        var readings = [try await reading(image)]
        if UprightVote.isClear(readings[0]) { return .fine }
        for quarters in 1...3 {
            try Task.checkCancellation()
            guard let turned = autoreleasepool(invoking: { Self.rotate(image, quarters) }) else { return .unsure }
            readings.append(try await reading(turned))
        }
        if readings.allSatisfy({ $0.characters < 3 }) {
            // An empty page has no wrong way up and needs no comment.
            let map = try autoreleasepool { try PageImage.map(page, side: 800) }
            return BlankTest.isBlank(map) ? .fine : .unsure
        }
        guard let best = UprightVote.decide(readings) else { return .unsure }
        return best == 0 ? .fine : .by(best)
    }

    private func reading(_ image: CGImage) async throws -> UprightVote.Reading {
        let lines = try await OCR.recognize(image, language: "auto")
        return try autoreleasepool { try weigh(lines, image) }
    }
    private func weigh(_ lines: [OCRLine], _ image: CGImage) throws -> UprightVote.Reading {
        var r = UprightVote.Reading(weight: 0, characters: 0)
        guard !lines.isEmpty, let c = PageImage.bitmap(width: image.width, height: image.height, gray: true) else { return r }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let map = try GrayMap(c), ink = map.ink(window: 31, offset: 25)
        for line in lines {
            // Turned text can come back with a turned box, or with its words in reverse. Neither is upright.
            let dx = Double(line.quad.topRight.x - line.quad.topLeft.x) * Double(image.width), dy = Double(line.quad.topRight.y - line.quad.topLeft.y) * Double(image.height)
            guard dx > abs(dy) else { continue }
            if let a = line.words.first, let b = line.words.last, line.words.count > 1, !TextLayer.isRightToLeft(line.text), b.quad.box.midX < a.quad.box.midX { continue }
            let n = line.text.filter { $0.isLetter || $0.isNumber }.count
            guard n >= 2 else { continue }
            // Lines that run up or down can also come back as a tall, narrow box.
            let across = Double(line.quad.topLeft.x - line.quad.bottomLeft.x) * Double(image.width), down = Double(line.quad.topLeft.y - line.quad.bottomLeft.y) * Double(image.height)
            guard dx > (across * across + down * down).squareRoot() * min(1.5, 0.2 * Double(n)) else { continue }
            r.characters += n
            r.weight += Double(n) * line.confidence
            let b = line.quad.box, w = Double(map.width), h = Double(map.height)
            let s = UprightVote.strokes(ink, width: map.width, height: map.height, left: Int(Double(b.minX) * w), top: Int((1 - Double(b.maxY)) * h), right: Int(Double(b.maxX) * w), bottom: Int((1 - Double(b.minY)) * h))
            r.above += s.above; r.below += s.below
        }
        return r
    }

    /// Turns a picture clockwise by quarter turns.
    static func rotate(_ image: CGImage, _ quarters: Int) -> CGImage? {
        let sideways = quarters % 2 == 1
        let w = sideways ? image.height : image.width, h = sideways ? image.width : image.height
        guard let c = PageImage.bitmap(width: w, height: h, gray: true) else { return nil }
        c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        c.rotate(by: -CGFloat(quarters) * .pi / 2)
        c.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return c.makeImage()
    }

    // MARK: Straighten

    private func straighten(_ job: ToolJob, _ file: InputFile, _ report: Reporter) async throws -> Made {
        let document = try PDFSource.structure(file), source = try PDFSource.document(file)
        let quality = job.options.string("quality"), notes = Saved.warnings(document, file)
        let count = min(document.pageCount, source.pageCount)
        var changed = 0
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = source.page(at: i), let angle = Skew.angle(try PageImage.map(page, side: 1400)), abs(angle) >= 0.2 else { return }
                let facts = ScanPage.facts(document, i)
                let g = document.geometry(ofPage: i)
                let turn = Self.rotation(-angle * .pi / 180, x: g.x + g.width / 2, y: g.y + g.height / 2)
                if facts.isScan {
                    let dpi = Self.dpi(quality, facts)
                    let paper = facts.isMono ? (1, 1, 1) : try Self.paper(page)
                    let c = try PageImage.context(page, dpi: dpi, gray: facts.isMono, turn: -angle * .pi / 180, paper: paper)
                    let picture: PDFObject
                    if facts.isMono {
                        picture = try PageRebuild.stream(Self.bits(GrayMap(c), cut: 128), in: document)
                    } else {
                        guard let image = c.makeImage() else { throw ImageCodec.failed }
                        picture = try PageRebuild.stream(image, quality: ImageCodec.factor(quality), in: document)
                    }
                    try PageRebuild.replace(document, i, with: picture, turn: turn)
                } else {
                    let p = document.page(i)
                    let old = p["/Contents"].map { $0.array ?? [$0] } ?? []
                    let open = document.newStream(Data("q \(turn.operatorText)\n".utf8)), close = document.newStream(Data("\nQ\n".utf8))
                    p["/Contents"] = document.newArray([open] + old + [close])
                }
                Self.move(document, i, turn)
                changed += 1
            }
            report(i + 1, count)
            await Task.yield()
        }
        let url = job.output("\(file.name) straightened", "pdf")
        try document.write(to: url)
        return Made(url: url, changed: changed, pages: count, notes: notes)
    }

    static func dpi(_ quality: String, _ facts: ScanPage) -> Double {
        let top: Double = quality == "good" ? 150 : quality == "best" ? 300 : 200
        // Black and white letters need more dots to look smooth, and hardly take more space.
        let limit = facts.isMono ? top * 2 : top
        return max(100, min(limit, facts.dpi > 0 ? facts.dpi : limit))
    }
    static func rotation(_ angle: Double, x: Double, y: Double) -> PDFMatrix {
        let c = cos(angle), s = sin(angle)
        return PDFMatrix(1, 0, 0, 1, -x, -y).then(PDFMatrix(c, s, -s, c, 0, 0)).then(PDFMatrix(1, 0, 0, 1, x, y))
    }
    /// The color of the paper at the edges, so the corners that open up blend in.
    private static func paper(_ page: PDFPage) throws -> (Double, Double, Double) {
        let c = try PageImage.context(page, dpi: 30)
        guard let data = c.data else { return (1, 1, 1) }
        let p = data.assumingMemoryBound(to: UInt8.self), w = c.width, h = c.height, m = max(1, min(w, h) / 50)
        var edge: [[UInt8]] = [[], [], []]
        func take(_ x: Int, _ y: Int) { let q = p + y * c.bytesPerRow + x * 4; for k in 0..<3 { edge[k].append(q[k]) } }
        guard w > 2 * m, h > 2 * m else { return (1, 1, 1) }
        for x in 0..<w { take(x, m); take(x, h - 1 - m) }
        for y in 0..<h { take(m, y); take(w - 1 - m, y) }
        let middle = edge.map { v -> Double in let s = v.sorted(); return Double(s[s.count / 2]) / 255 }
        return (middle[0], middle[1], middle[2])
    }
    static func bits(_ map: GrayMap, cut: UInt8) -> BitImage {
        var out = BitImage(width: map.width, height: map.height)
        for y in 0..<map.height { for x in 0..<map.width where map.pixels[y * map.width + x] < cut { out.setBlack(x, y) } }
        return out
    }
    /// Moves links, comments and form fields along with the page.
    private static func move(_ document: QPDFDocument, _ index: Int, _ m: PDFMatrix) {
        guard let items = document.page(index)["/Annots"]?.array else { return }
        func turned(_ v: [Double]) -> [Double] {
            stride(from: 0, to: v.count - 1, by: 2).flatMap { i -> [Double] in let p = m.apply(v[i], v[i + 1]); return [p.x, p.y] }
        }
        for item in items {
            if let r = item["/Rect"]?.numbers, r.count == 4 {
                // The box keeps its size, because it can't be tilted. Only its middle moves.
                let x = (r[0] + r[2]) / 2, y = (r[1] + r[3]) / 2, p = m.apply(x, y)
                item["/Rect"] = document.newArray(numbers: [r[0] + p.x - x, r[1] + p.y - y, r[2] + p.x - x, r[3] + p.y - y])
            }
            for key in ["/QuadPoints", "/L", "/Vertices", "/CL"] { if let v = item[key]?.numbers, v.count >= 2 { item[key] = document.newArray(numbers: turned(v)) } }
            if let ink = item["/InkList"]?.array { item["/InkList"] = document.newArray(ink.map { document.newArray(numbers: turned($0.numbers ?? [])) }) }
        }
    }

    // MARK: Clean

    private func clean(_ job: ToolJob, _ file: InputFile, _ report: Reporter) async throws -> Made {
        let document = try PDFSource.structure(file), source = try PDFSource.document(file)
        let quality = job.options.string("quality"), look = ScanCleaner.Look(rawValue: job.options.string("look")) ?? .color
        let strength = job.options.double("strength", 60) / 100
        var notes = Saved.warnings(document, file)
        let count = min(document.pageCount, source.pageCount)
        var left: [Int] = []
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = source.page(at: i) else { return }
                let facts = ScanPage.facts(document, i)
                guard facts.isScan else { left.append(i); return }
                let top: Double = quality == "good" ? 150 : quality == "best" ? 300 : 200
                let limit = look == .mono ? top * 1.5 : top
                let dpi = max(100, min(limit, facts.dpi))
                let c = try PageImage.context(page, dpi: dpi)
                guard let data = c.data else { throw ImageCodec.failed }
                let pixels = data.assumingMemoryBound(to: UInt8.self)
                let cleaner = ScanCleaner(look: look, strength: strength, dpi: dpi)
                cleaner.clean(pixels, width: c.width, height: c.height, rowBytes: c.bytesPerRow)
                let picture: PDFObject
                if look == .mono {
                    picture = try PageRebuild.stream(cleaner.threshold(pixels, width: c.width, height: c.height, rowBytes: c.bytesPerRow), in: document)
                } else {
                    guard var image = c.makeImage() else { throw ImageCodec.failed }
                    if look == .gray {
                        guard let g = PageImage.bitmap(width: c.width, height: c.height, gray: true) else { throw ImageCodec.failed }
                        g.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
                        guard let gray = g.makeImage() else { throw ImageCodec.failed }
                        image = gray
                    }
                    picture = try PageRebuild.stream(image, quality: ImageCodec.factor(quality), in: document)
                }
                try PageRebuild.replace(document, i, with: picture)
            }
            report(i + 1, count)
            await Task.yield()
        }
        if left.count == count { throw ToolError("There's no scan to clean up", "This tool works on scans and photos of paper. These pages are made of real text, so they're already clean.") }
        if !left.isEmpty { notes.append("\(Saved.list(left)) in \(file.name) \(left.count == 1 ? "isn't a scan" : "aren't scans"), so nothing changed there.") }
        let url = job.output("\(file.name) clean", "pdf")
        try document.write(to: url)
        return Made(url: url, changed: count - left.count, pages: count, notes: notes)
    }
}
