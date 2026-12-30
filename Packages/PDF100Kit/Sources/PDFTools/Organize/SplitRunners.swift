import Foundation
import QPDFKit
import ToolModel

/// Every way of cutting one file into several.
struct SplitRunner: ToolRunner {
    static let tools: [ToolID] = ["split-ranges", "split-every", "split-size", "split-bookmarks", "split-single"]

    struct Part { var name: String; var pages: ClosedRange<Int> }

    func run(_ job: ToolJob) async throws -> ToolResult {
        let file = try job.firstFile(), source = try AssemblySource(file), count = source.pageCount
        switch job.tool {
        case "split-every":
            let step = max(1, job.options.int("count", 2))
            return try write(job, source, Self.every(step, count).map { Part(name: "\(file.name) \(PageWords.span($0))", pages: $0) })
        case "split-size":
            return try splitBySize(job, file, source)
        case "split-bookmarks":
            let plan = try Self.chapters(source, level: job.options.string("level") == "2" ? 2 : 1)
            return try write(job, source, plan.parts, plan.notes)
        case "split-single":
            return try write(job, source, Self.singles(file.name, count), zip: job.options.bool("zip"))
        default:
            guard case let .parts(ranges) = job.payload, !ranges.isEmpty else { return try write(job, source, Self.singles(file.name, count)) }
            let good = ranges.compactMap { r -> ClosedRange<Int>? in
                let a = max(0, r.lowerBound), b = min(count - 1, r.upperBound)
                return a <= b ? a...b : nil
            }
            guard !good.isEmpty else { throw ToolError("Check the parts", count == 1 ? "This file has only 1 page." : "This file has pages 1 to \(count).") }
            var notes: [String] = []
            let used = Set(good.flatMap { Array($0) }), left = (0..<count).filter { !used.contains($0) }
            if !left.isEmpty { notes.append("\(left.count == 1 ? "Page" : "Pages") \(PageSelection.format(left)) \(left.count == 1 ? "isn't" : "aren't") in any part.") }
            return try write(job, source, good.map { Part(name: "\(file.name) \(PageWords.span($0))", pages: $0) }, notes)
        }
    }

    static func every(_ step: Int, _ count: Int) -> [ClosedRange<Int>] { stride(from: 0, to: count, by: step).map { $0...min(count, $0 + step) - 1 } }
    static func singles(_ name: String, _ count: Int) -> [Part] {
        let digits = max(2, String(count).count)
        return (0..<count).map { i in let n = String(i + 1); return Part(name: "\(name) \(String(repeating: "0", count: digits - n.count))\(n)", pages: i...i) }
    }

    /// One part per bookmark, cut where each one starts.
    static func chapters(_ source: AssemblySource, level: Int) throws -> (parts: [Part], notes: [String]) {
        var starts: [(page: Int, title: String)] = []
        func walk(_ nodes: [AssemblySource.Node], _ depth: Int) {
            for n in nodes {
                if let t = n.target { starts.append((t.page, n.object["/Title"]?.string ?? "")) }
                if depth < level { walk(n.children, depth + 1) }
            }
        }
        walk(source.outline, 1)
        guard !starts.isEmpty else { throw ToolError("This PDF has no chapters", "Add some with Edit chapters first, or split by pages instead.", fix: "bookmarks") }
        // Bookmarks can be in any order. Pages can't.
        let sorted = starts.enumerated().sorted { ($0.element.page, $0.offset) < ($1.element.page, $1.offset) }.map(\.element)
        var cuts: [(page: Int, title: String)] = [], shared = 0
        for s in sorted { if cuts.last?.page == s.page { shared += 1 } else { cuts.append(s) } }
        if let first = cuts.first, first.page > 0 { cuts.insert((0, "Before the first chapter"), at: 0) }
        let digits = max(2, String(cuts.count).count)
        let parts = cuts.enumerated().map { i, c -> Part in
            let n = String(i + 1), title = c.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let end = i + 1 < cuts.count ? cuts[i + 1].page - 1 : source.pageCount - 1
            return Part(name: "\(String(repeating: "0", count: digits - n.count))\(n) \(title.isEmpty ? PageWords.span(c.page...end) : title)", pages: c.page...end)
        }
        let notes = shared == 0 ? [] : [shared == 1 ? "1 chapter starts on the same page as the one before it, so they share a file." : "\(shared) chapters start on the same page as the one before, so they share a file."]
        return (parts, notes)
    }

    private func build(_ source: AssemblySource, _ pages: ClosedRange<Int>) throws -> (data: Data, facts: AssemblyFacts) {
        let builder = PageAssembler(keepsAttachments: false)
        for i in pages { try Task.checkCancellation(); try builder.add(source, page: i) }
        return (try builder.finish(), builder.facts)
    }

    private func write(_ job: ToolJob, _ source: AssemblySource, _ parts: [Part], _ notes: [String] = [], zip: Bool = false) throws -> ToolResult {
        var urls: [URL] = [], facts = AssemblyFacts(), done = 0, names: Set<String> = []
        let total = parts.reduce(0) { $0 + $1.pages.count }, zipURL = job.output("\(source.name) pages", "zip")
        // Straight to storage: every part holds its own copy of shared fonts and pictures, which adds up fast.
        let archive = zip ? try ExportZip(zipURL) : nil
        for part in parts {
            try Task.checkCancellation()
            try autoreleasepool {
                let made = try build(source, part.pages)
                facts.add(made.facts)
                if let archive {
                    var name = part.name.replacingOccurrences(of: "/", with: "-"), n = 2
                    while !names.insert(name.lowercased()).inserted { name = "\(part.name) \(n)"; n += 1 }
                    do { try archive.add("\(name).pdf", made.data) } catch is ExportZip.Problem { throw ToolError("The ZIP is too large", "Turn off the ZIP, or split fewer pages at a time.") }
                } else { urls.append(try job.save(made.data, part.name)) }
            }
            done += part.pages.count
            job.report(.page(done, of: total))
        }
        if let archive {
            try archive.finish()
            urls = [zipURL]
        }
        let message = zip ? "\(PageWords.files(parts.count)) in one ZIP." : "The PDF is now \(PageWords.files(parts.count))."
        return ToolResult(files: urls, message: message, notes: notes + facts.notes)
    }

    // MARK: By size

    private func splitBySize(_ job: ToolJob, _ file: InputFile, _ source: AssemblySource) throws -> ToolResult {
        let megabytes = max(0.2, job.options.double("megabytes", 10)), limit = Int(megabytes * 1_000_000), count = source.pageCount
        var urls: [URL] = [], facts = AssemblyFacts(), tooBig: [Int] = [], start = 0
        // A first guess from the file's own average, then from each finished part.
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: file.url.path))?[.size] as? NSNumber)?.intValue ?? limit
        var perPage = max(1, Double(bytes) / Double(count))
        while start < count {
            try Task.checkCancellation()
            let left = count - start
            // `fits` pages are known to fit (or one page, which has to go somewhere); `fails` pages don't.
            var fits = 0, fails = left + 1, best: (data: Data, facts: AssemblyFacts)?
            var guess = min(left, max(1, Int(Double(limit) / perPage)))
            var step = 0
            while fits + 1 < fails {
                let made = try autoreleasepool { try build(source, start...(start + guess - 1)) }
                if made.data.count <= limit { fits = guess; best = made } else {
                    fails = guess
                    if guess == 1 { best = made; tooBig.append(start); fits = 1; break }
                }
                job.report(ToolProgress(Double(start + fits) / Double(count), "Measuring from page \(start + 1)"))
                step += 1
                let estimate = Int(Double(guess) * Double(limit) / Double(max(1, made.data.count)))
                guess = step % 2 == 1 ? estimate : (fits + fails) / 2
                guess = min(fails - 1, max(fits + 1, guess))
            }
            guard let best else { throw ToolError.damaged }
            let range = start...(start + fits - 1)
            facts.add(best.facts)
            urls.append(try job.save(best.data, "\(file.name) \(PageWords.span(range))"))
            perPage = max(1, Double(best.data.count) / Double(fits))
            start += fits
            job.report(.page(start, of: count))
        }
        var notes: [String] = []
        if !tooBig.isEmpty {
            notes.append("\(tooBig.count == 1 ? "Page" : "Pages") \(PageSelection.format(tooBig)) \(tooBig.count == 1 ? "is" : "are each") over \(PDFNumber.text(megabytes)) MB alone. Compress the file first to get under the limit.")
        }
        let message = urls.count == 1 && tooBig.isEmpty ? "The whole file fits in \(PDFNumber.text(megabytes)) MB, so there's nothing to split."
            : "The PDF is now \(PageWords.files(urls.count))\(tooBig.isEmpty ? ", each under \(PDFNumber.text(megabytes)) MB" : "")."
        return ToolResult(files: urls, message: message, notes: notes + facts.notes)
    }
}
