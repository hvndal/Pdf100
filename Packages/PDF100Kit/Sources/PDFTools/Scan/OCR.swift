import CoreGraphics
import CoreML
import Foundation
import os
import PDFKit
import QPDFKit
import ToolModel
import Vision

/// Four corners as fractions of the picture, with the origin at the bottom left. "Top" is the top of the letters.
struct OCRQuad: Sendable, Equatable {
    var topLeft, topRight, bottomRight, bottomLeft: CGPoint
    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft; self.topRight = topRight; self.bottomRight = bottomRight; self.bottomLeft = bottomLeft
    }
    init(_ r: CGRect) {
        self.init(topLeft: CGPoint(x: r.minX, y: r.maxY), topRight: CGPoint(x: r.maxX, y: r.maxY),
                  bottomRight: CGPoint(x: r.maxX, y: r.minY), bottomLeft: CGPoint(x: r.minX, y: r.minY))
    }
    /// The upright box around the corners.
    var box: CGRect {
        let xs = [topLeft.x, topRight.x, bottomRight.x, bottomLeft.x], ys = [topLeft.y, topRight.y, bottomRight.y, bottomLeft.y]
        let x0 = xs.min() ?? 0, x1 = xs.max() ?? 0, y0 = ys.min() ?? 0, y1 = ys.max() ?? 0
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
struct OCRWord: Sendable, Equatable { var text: String; var quad: OCRQuad }
struct OCRLine: Sendable, Equatable {
    var text: String
    /// 0 to 1.
    var confidence: Double
    var quad: OCRQuad
    /// In reading order.
    var words: [OCRWord]
}

/// Reads text in pictures, on the phone, with Apple's Vision.
enum OCR {
    /// `language` is a code such as "de-DE", or "auto". The task is suspended while it waits, see `SlowWork`.
    static func recognize(_ image: CGImage, language: String) async throws -> [OCRLine] {
        try await vision.run { try read(image, language: language, $0) }
    }
    /// The same for code that can't suspend. Use the other one wherever you can, because this one holds its thread.
    static func recognizeInPlace(_ image: CGImage, language: String) throws -> [OCRLine] {
        let busy = ToolError("Other files are still being read", "Wait until they're done, then try again.")
        return try vision.runInPlace(busy: busy) { try read(image, language: language, $0) }
    }

    /// The first reading after an update can take over half a minute, because the phone prepares its models then.
    private static let vision = SlowWork("pdf100.reading", limit: 120, late: ToolError("Reading the text took too long", "Text recognition stopped answering. Close the app completely, open it again and try once more."))
    private static let log = Logger(subsystem: "pdf100", category: "reading")
    /// How many more readings go straight to the processor, because the usual way just failed and the processor alone did it.
    /// Then the usual way gets another chance: the chip may only have been closed while the app was in the background.
    /// Only used on the queue of `vision`.
    private static var detour = 0

    /// Ways to read, best first. Later ones only get a turn when the earlier ones fail.
    private enum Way: CaseIterable {
        /// Vision picks the chip.
        case usual
        /// Without the graphics chip and the Neural Engine, which can be missing, busy or closed to apps in the background.
        case processor
        /// Also without finding the language and correcting words, which need models of their own.
        case plain
        /// Also with the model before the current one.
        case older
        /// Another, much smaller model. It misses more, but its words are still read from the picture.
        case fast
        var corrects: Bool { self == .usual || self == .processor }
    }

    private static func read(_ image: CGImage, language: String, _ turn: SlowWork.Turn<[OCRLine]>) throws -> [OCRLine] {
        // The current model can also fail by finding nothing on a full page, without an error. So the older one gets to look at those too.
        var sawNothing = false, usualFailed = false
        for way in Way.allCases {
            if way == .usual, detour > 0 { detour -= 1; continue }
            if sawNothing, way != .older { continue }
            do {
                let found = try autoreleasepool { try attempt(way, image, language: language, turn) }
                guard let lines = found else { continue }
                if way == .processor, usualFailed { detour = 20 }
                if way == .older || way == .fast { return sawNothing ? lines.filter { $0.confidence >= 0.5 } : lines }
                if !lines.isEmpty { return lines }
                sawNothing = true
            } catch let e as ToolError { throw e } catch {
                // An error can also mean that nobody waits anymore.
                try turn.check()
                if way == .usual { usualFailed = true }
                if way == .processor { detour = 0 }
                let e = error as NSError
                log.error("\(String(describing: way), privacy: .public) failed: \(e.domain, privacy: .public) \(e.code) \(e.localizedDescription, privacy: .public)")
            }
        }
        if sawNothing { return [] }
        throw ToolError("The text couldn't be read", "Text recognition isn't working on this iPhone right now. Restart it and try again.")
    }

    /// Nil if this way can't read the language.
    private static func attempt(_ way: Way, _ image: CGImage, language: String, _ turn: SlowWork.Turn<[OCRLine]>) throws -> [OCRLine]? {
        let request = VNRecognizeTextRequest()
        // First, because asking Vision what it supports can load its models too.
        try turn.step { request.cancel() }
        if way == .older {
            guard VNRecognizeTextRequest.supportedRevisions.contains(VNRecognizeTextRequestRevision2) else { return nil }
            request.revision = VNRecognizeTextRequestRevision2
        }
        request.recognitionLevel = way == .fast ? .fast : .accurate
        request.usesLanguageCorrection = way.corrects
        let finds = language.isEmpty || language == "auto"
        request.automaticallyDetectsLanguage = finds && way.corrects
        if !finds || !way.corrects {
            let known = try request.supportedRecognitionLanguages()
            let wanted = finds ? own(Locale.preferredLanguages, known: known) : known.filter { $0 == language }
            guard !wanted.isEmpty else {
                if !way.corrects { return nil }
                let name = Locale.current.localizedString(forIdentifier: language) ?? language
                throw ToolError("This iPhone can't read \(name) yet", "Update iOS, or pick another language.")
            }
            request.recognitionLanguages = wanted.contains("en-US") ? wanted : wanted + ["en-US"]
        }
        if way != .usual { useProcessor(request) }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try turn.check()
        try handler.perform([request])
        return lines(request.results ?? [])
    }

    private static func useProcessor(_ request: VNRequest) {
        // A step that doesn't offer the processor keeps the chip Vision picks.
        guard let stages = try? request.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            let processor = devices.first { if case .cpu = $0 { return true } else { return false } }
            if let processor { request.setComputeDevice(processor, for: stage) }
        }
    }

    /// The person's languages as Vision names them. Empty if the first one can't be read, because guessing with another alphabet gives nonsense.
    static func own(_ preferred: [String], known: [String]) -> [String] {
        var out: [String] = []
        for language in preferred {
            let base = language.prefix { $0 != "-" }
            let match = known.first { language == $0 || language.hasPrefix($0 + "-") } ?? known.first { $0.prefix { $0 != "-" } == base }
            if let match { if !out.contains(match) { out.append(match) } } else if out.isEmpty { return [] }
        }
        return out
    }

    private static func lines(_ observations: [VNRecognizedTextObservation]) -> [OCRLine] {
        var lines: [OCRLine] = []
        for observation in observations {
            guard let best = observation.topCandidates(1).first else { continue }
            let quad = OCRQuad(topLeft: observation.topLeft, topRight: observation.topRight, bottomRight: observation.bottomRight, bottomLeft: observation.bottomLeft)
            let words = split(best, quad: quad)
            guard !words.isEmpty else { continue }
            lines.append(OCRLine(text: best.string, confidence: Double(best.confidence), quad: quad, words: words))
        }
        return lines
    }

    private static func split(_ text: VNRecognizedText, quad: OCRQuad) -> [OCRWord] {
        let s = text.string
        var out: [OCRWord] = []
        var at = s.startIndex
        while at < s.endIndex {
            if s[at].isWhitespace { at = s.index(after: at); continue }
            var end = at
            while end < s.endIndex, !s[end].isWhitespace { end = s.index(after: end) }
            let range = at..<end
            var place: OCRQuad
            if let r = try? text.boundingBox(for: range) {
                place = OCRQuad(topLeft: r.topLeft, topRight: r.topRight, bottomRight: r.bottomRight, bottomLeft: r.bottomLeft)
            } else {
                // Vision didn't say where the word is, so share the line out by length.
                let total = CGFloat(max(1, s.count))
                let from = CGFloat(s.distance(from: s.startIndex, to: at)) / total, to = CGFloat(s.distance(from: s.startIndex, to: end)) / total
                place = part(of: quad, from: from, to: to)
            }
            if place.box.width <= 0 { place = quad }
            out.append(OCRWord(text: String(s[range]), quad: place))
            at = end
        }
        return out
    }
    private static func part(of q: OCRQuad, from: CGFloat, to: CGFloat) -> OCRQuad {
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        return OCRQuad(topLeft: mix(q.topLeft, q.topRight, from), topRight: mix(q.topLeft, q.topRight, to),
                       bottomRight: mix(q.bottomLeft, q.bottomRight, to), bottomLeft: mix(q.bottomLeft, q.bottomRight, from))
    }

    /// Adds an invisible text layer to the given pages of `document`, which must hold the same pages as `file`.
    /// Words that already exist as text on a page are left alone, so nothing is found twice.
    /// `report` gets the number of pages finished. Returns how many pages gained text.
    @discardableResult
    static func makeSearchable(_ document: QPDFDocument, pages: [Int], file: InputFile, language: String, report: ((Int) -> Void)?) async throws -> Int {
        guard !pages.isEmpty else { return 0 }
        let source = try PDFSource.document(file)
        let layer = try TextLayer(document)
        var changed = 0
        for (n, index) in pages.enumerated() {
            try Task.checkCancellation()
            if let page = source.pageIfAny(at: index), index < document.pageCount {
                let image = try autoreleasepool { try PageImage.render(page, dpi: 300) }
                var lines = try await recognize(image, language: language)
                try autoreleasepool {
                    if PageText.count(page) > 0 { lines = PageText.missing(lines, on: page) }
                    guard !lines.isEmpty else { return }
                    try layer.add(lines, toPage: index)
                    changed += 1
                }
            }
            report?(n + 1)
            await Task.yield()
        }
        if changed > 0 { layer.finish() }
        return changed
    }
}

/// Questions about the text a page already has.
enum PageText {
    /// Number of letters and digits.
    static func count(_ page: PDFPage) -> Int {
        (page.string ?? "").unicodeScalars.reduce(0) { $0 + (CharacterSet.alphanumerics.contains($1) ? 1 : 0) }
    }
    /// True if the words on the page are real text. A scan with only a stamped page number still counts as a scan.
    static func isReadable(_ page: PDFPage, in document: QPDFDocument, index: Int) -> Bool {
        let n = count(page)
        if n == 0 { return false }
        return n >= 40 || !ScanPage.facts(document, index).isScan
    }
    /// Lines without the words that already exist as text in the same place.
    static func missing(_ lines: [OCRLine], on page: PDFPage) -> [OCRLine] {
        let g = page.uprightGeometry
        var out: [OCRLine] = []
        for line in lines {
            let words = line.words.filter { word in
                let b = word.quad.box
                let w = Double(b.width) * g.displayWidth, h = Double(b.height) * g.displayHeight
                // The middle of the word, so touching a neighbor doesn't count.
                let r = g.pageRect(left: Double(b.minX) * g.displayWidth + w * 0.2, top: (1 - Double(b.maxY)) * g.displayHeight + h * 0.3, width: w * 0.6, height: h * 0.4)
                let found = page.selection(for: CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1]))?.string ?? ""
                return found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !words.isEmpty else { continue }
            var kept = line
            kept.words = words
            kept.text = words.map(\.text).joined(separator: " ")
            out.append(kept)
        }
        return out
    }
}

extension PDFPage {
    /// The crop box and turn of this page, for converting between page and upright coordinates.
    var uprightGeometry: PageGeometry {
        let b = bounds(for: .cropBox)
        return PageGeometry(x: Double(b.minX), y: Double(b.minY), width: Double(b.width), height: Double(b.height), rotation: rotation)
    }
}
