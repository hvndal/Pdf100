import CoreGraphics
import FormatKit
import Foundation
import QPDFKit
import ToolModel

/// Keeps track of a job that turns several files into PDFs, so that one bad file doesn't stop the others.
struct Making {
    let job: ToolJob
    private(set) var files: [URL] = []
    private(set) var pages = 0
    private(set) var notes: [String] = []
    private var failures: [(name: String, error: Error)] = []

    init(_ job: ToolJob) { self.job = job }

    mutating func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    /// Remembers that a file couldn't be used. Cancelling still ends the job.
    mutating func fail(_ name: String, _ error: Error) throws {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
        failures.append((name, error))
    }

    mutating func save(_ document: QPDFDocument, name: String) throws {
        let url = job.output(name, "pdf")
        try document.write(to: url)
        files.append(url)
        pages += document.pageCount
    }
    /// Saves a PDF made elsewhere and gives it a title.
    mutating func save(_ data: Data, name: String, title: String) throws {
        let document = try QPDFDocument(data: data)
        document.setInfo("Title", title)
        document.setInfo("Creator", "PDF 100")
        try save(document, name: name)
    }

    func result(extra: String = "") throws -> ToolResult {
        guard !files.isEmpty else {
            guard let first = failures.first else { throw ToolError("Nothing to convert", "Pick a file first.") }
            if failures.count == 1 { throw Self.problem(first.name, first.error) }
            throw ToolError("None of the files could be converted", failures.prefix(5).map { "\($0.name): \(Self.reason($0.error))" }.joined(separator: "\n"))
        }
        let left = failures.map { "\($0.name) was left out. \(Self.reason($0.error))" }
        let what = files.count == 1 ? "Made a PDF with \(pages == 1 ? "1 page" : "\(pages) pages")." : "Made \(files.count) PDFs with \(pages) pages in total."
        return ToolResult(files: files, message: extra.isEmpty ? what : what + " " + extra, notes: left + notes)
    }

    /// One plain sentence about what went wrong with a file.
    static func reason(_ error: Error) -> String {
        if let e = error as? ToolError { return e.title.hasSuffix(".") ? e.title : e.title + "." }
        if let e = error as? FormatError {
            switch e.reason {
            case .protected: return "It has a password or copy protection."
            case .tooLarge: return "It's too large."
            case .unsupported: return e.message.hasSuffix(".") ? e.message : "It's in a format this tool doesn't know."
            case .damaged: return "It looks damaged or empty."
            }
        }
        if (error as? URLError)?.code == .timedOut { return "It took too long to lay out." }
        return "It couldn't be read."
    }
    static func problem(_ name: String, _ error: Error) -> ToolError {
        if let e = error as? ToolError { return e }
        if let e = error as? FormatError, e.reason == .protected { return ToolError("\(name) is locked", "Save a copy without a password or copy protection, then try again.") }
        return ToolError("\(name) couldn't be converted", reason(error))
    }
}
