import CoreGraphics
import Foundation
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
    /// `language` is a code such as "de-DE", or "auto".
    static func recognize(_ image: CGImage, language: String) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if language.isEmpty || language == "auto" {
            request.automaticallyDetectsLanguage = true
        } else {
            let known = try request.supportedRecognitionLanguages()
            guard known.contains(language) else {
                let name = Locale.current.localizedString(forIdentifier: language) ?? language
                throw ToolError("This iPhone can't read \(name) yet", "Update iOS, or pick another language.")
            }
            request.automaticallyDetectsLanguage = false
            request.recognitionLanguages = language == "en-US" ? [language] : [language, "en-US"]
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let observations: [VNRecognizedTextObservation] = request.results ?? []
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
            try autoreleasepool {
                guard let page = source.page(at: index), index < document.pageCount else { return }
                let image = try PageImage.render(page, dpi: 300)
                var lines = try recognize(image, language: language)
                if PageText.count(page) > 0 { lines = PageText.missing(lines, on: page) }
                guard !lines.isEmpty else { return }
                try layer.add(lines, toPage: index)
                changed += 1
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
