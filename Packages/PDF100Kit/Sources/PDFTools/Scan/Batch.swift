import Foundation
import QPDFKit
import ToolModel

/// Passes progress on to the app. Call it with a page and the number of pages, or name another kind of step.
struct Reporter {
    let job: ToolJob
    /// Which file of `job` this is.
    let index: Int
    func callAsFunction(_ page: Int, _ pages: Int) {
        if job.files.count == 1 { job.report(.page(page, of: pages)); return }
        step(Double(page) / Double(max(1, pages)), "page \(page) of \(pages)")
    }
    func step(_ part: Double, _ text: String) {
        let total = job.files.count
        if total == 1 { job.report(ToolProgress(min(1, part), text)); return }
        job.report(ToolProgress((Double(index) + min(1, part)) / Double(total), "File \(index + 1) of \(total), \(text.prefix(1).lowercased() + text.dropFirst())"))
    }
}

/// Runs a tool on several files in turn. One bad file doesn't stop the others.
struct Batch<Value> {
    var done: [(file: InputFile, value: Value)] = []
    var notes: [String] = []

    /// `body` gets the file and something to report progress with. If every file fails, the first error is thrown.
    static func run(_ job: ToolJob, _ body: (InputFile, Reporter) async throws -> Value) async throws -> Batch {
        var out = Batch()
        var first: (any Error)?
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            do { out.done.append((file, try await body(file, Reporter(job: job, index: n)))) } catch let e as CancellationError { throw e } catch {
                if first == nil { first = error }
                let reason = (error as? ToolError).map { "\($0.title). \($0.message)" } ?? "It may be damaged. Try repairing it first."
                out.notes.append("\(file.name) was left out. \(reason)")
            }
        }
        if out.done.isEmpty { throw first ?? ToolError.noPages }
        return out
    }
}

enum Saved {
    /// What people should know about a changed copy. Call it before changing the document.
    static func warnings(_ document: QPDFDocument, _ file: InputFile) -> [String] {
        var out: [String] = []
        if document.isEncrypted { out.append("\(file.name) was locked. The new copy isn't, so add a password again if you need one.") }
        if isSigned(document) { out.append("\(file.name) has a digital signature. It no longer counts in the new copy, because the file changed.") }
        return out
    }
    static func isSigned(_ document: QPDFDocument) -> Bool {
        guard let fields = document.root["/AcroForm"]?["/Fields"]?.array else { return false }
        func signed(_ f: PDFObject, _ depth: Int) -> Bool {
            if f["/FT"]?.name == "/Sig" || f.inherited("/FT")?.name == "/Sig", f["/V"]?.isDictionary == true { return true }
            guard depth < 20, let kids = f["/Kids"]?.array else { return false }
            return kids.contains { signed($0, depth + 1) }
        }
        return fields.contains { signed($0, 0) }
    }
    static func pages(_ n: Int) -> String { n == 1 ? "1 page" : "\(n) pages" }
    /// "Page 3" or "Pages 3, 5 and 7", from page indexes.
    static func list(_ indexes: [Int]) -> String {
        let text = PageSelection.format(indexes)
        return indexes.count == 1 ? "Page \(text)" : "Pages \(text)"
    }
}
