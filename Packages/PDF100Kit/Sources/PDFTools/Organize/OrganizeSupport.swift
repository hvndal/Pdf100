import Foundation
import QPDFKit
import ToolModel

/// Small things every page tool needs.
enum PageWords {
    static func pages(_ n: Int) -> String { n == 1 ? "1 page" : "\(n) pages" }
    static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }
    /// "page 4" or "pages 1-3".
    static func span(_ r: ClosedRange<Int>) -> String { r.count == 1 ? "page \(r.lowerBound + 1)" : "pages \(r.lowerBound + 1)-\(r.upperBound + 1)" }
}

extension AssemblySource {
    convenience init(_ file: InputFile) throws {
        let doc = try PDFSource.structure(file)
        guard doc.pageCount > 0 else { throw ToolError.damaged }
        self.init(doc, name: file.name)
    }
    /// What any changed copy of this file loses.
    var notes: [String] { (isSigned ? [Self.signedNote] : []) + (doc.isEncrypted ? [EditSupport.unlockedNote] : []) }
}

extension ToolJob {
    func save(_ data: Data, _ name: String, _ ext: String = "pdf") throws -> URL {
        let url = output(name, ext)
        try data.write(to: url, options: .atomic)
        return url
    }
    func firstFile() throws -> InputFile {
        guard let f = files.first else { throw ToolError("No file is open", "Choose a PDF first.") }
        return f
    }
    /// The pages picked in the grid, in page order.
    func selectedPages(count: Int) throws -> [Int] {
        guard case let .selection(list) = payload else { throw ToolError.noPages }
        let pages = Set(list.filter { (0..<count).contains($0) }).sorted()
        guard !pages.isEmpty else { throw ToolError.noPages }
        return pages
    }
    /// Runs the same work on every file. `body` gets the file and a way to report its own progress as 0 to 1.
    func eachFile(_ body: (InputFile, @escaping (Double, String) -> Void) throws -> Void) throws {
        let total = Double(max(1, files.count))
        for (i, file) in files.enumerated() {
            try Task.checkCancellation()
            let many = files.count > 1, count = files.count, send = report
            try autoreleasepool {
                try body(file) { part, step in send(ToolProgress((Double(i) + min(1, max(0, part))) / total, many ? "File \(i + 1) of \(count), \(step.prefix(1).lowercased() + step.dropFirst())" : step)) }
            }
        }
    }
}

/// Removes repeats and keeps the order.
func uniqueNotes(_ notes: [String]) -> [String] { var seen: Set<String> = []; return notes.filter { seen.insert($0).inserted } }
