import FormatKit
import Foundation
import ToolModel

/// Tables in a PDF to CSV files.
struct TableExportRunner: ToolRunner {
    static let tools: [ToolID] = ["to-csv"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var batch = ExportBatch(job)
        var rows: [ReportRow] = []
        var count = 0
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            batch.start(n)
            do {
                let source = try ExportSource(file)
                let indices = try PDFSource.selection(job, count: source.document.pageCount)
                let progress = batch
                let content = try source.read(indices) { progress.report($0, of: indices.count) }
                guard content.hasText else { throw ExportSource.noText }
                let tables = content.result.tableCells()
                guard !tables.isEmpty else { throw ToolError("No tables found", "This finds tables made of text in rows and columns. Try other pages, or convert the PDF to text.") }
                for note in content.notes + [source.fieldNote].compactMap({ $0 }) { batch.note(note, file) }
                if content.result.removedFurniture { batch.note("Headers, footers and page numbers that repeat were left out.", file) }
                for (i, t) in tables.enumerated() {
                    let columns = t.rows.map(\.count).max() ?? 0
                    let label = job.files.count > 1 ? "\(file.name), table \(i + 1)" : "Table \(i + 1)"
                    rows.append(ReportRow(label, "Page \(t.page + 1), \(t.rows.count) \(t.rows.count == 1 ? "row" : "rows") by \(columns) \(columns == 1 ? "column" : "columns")"))
                }
                if job.options.bool("separate") || tables.count == 1 {
                    for (i, t) in tables.enumerated() {
                        let url = job.output(tables.count == 1 ? file.name : "\(file.name) table \(i + 1)", "csv")
                        try CSVWriter.write(t.rows).write(to: url)
                        batch.add(url)
                    }
                } else {
                    var all: [[String]] = []
                    for (i, t) in tables.enumerated() {
                        if i > 0 { all.append([]) }
                        all.append(["Table \(i + 1), page \(t.page + 1)"])
                        all += t.rows
                    }
                    let url = job.output(file.name, "csv")
                    try CSVWriter.write(all).write(to: url)
                    batch.add(url)
                }
                count += tables.count
            } catch { try batch.fail(file, error) }
        }
        return try batch.result("Found \(count == 1 ? "1 table" : "\(count) tables").", report: rows.isEmpty ? [] : [ReportSection("Tables", rows)])
    }
}
