import Foundation
import QPDFKit
import ToolModel

/// CBZ and CBR comic books, one page per picture.
struct ComicToPDF: ToolRunner {
    static let tools: [ToolID] = ["from-comic"]

    func run(_ job: ToolJob) async throws -> ToolResult {
        var making = Making(job)
        for (n, file) in job.files.enumerated() {
            try Task.checkCancellation()
            do {
                let comic = try ComicPages(url: file.url)
                guard !comic.paths.isEmpty else { throw ToolError("There are no pictures in \(file.url.lastPathComponent)", "Pick a different comic.") }
                let builder = try PageBuilder()
                var missing: [String] = []
                for (p, path) in comic.paths.enumerated() {
                    try Task.checkCancellation()
                    let name = (path as NSString).lastPathComponent
                    do {
                        try autoreleasepool {
                            let notes = try PictureReader.add(comic.data(path), name: name, to: builder, page: .comic, margin: 0)
                            notes.forEach { making.note($0) }
                        }
                    } catch is CancellationError { throw CancellationError() } catch { missing.append(name) }
                    let share = Double(p + 1) / Double(comic.paths.count)
                    job.report(ToolProgress((Double(n) + share) / Double(job.files.count), "Page \(p + 1) of \(comic.paths.count)"))
                }
                guard builder.count > 0 else { throw ToolError.unreadable(file.url.lastPathComponent) }
                if !missing.isEmpty {
                    let names = missing.prefix(5).joined(separator: ", ") + (missing.count > 5 ? " and \(missing.count - 5) more" : "")
                    making.note("\(file.url.lastPathComponent): \(missing.count == 1 ? "1 page" : "\(missing.count) pages") couldn't be read: \(names).")
                }
                let document = try builder.finish(title: comic.title.isEmpty ? file.name : comic.title)
                if comic.readsRightToLeft {
                    document.root["/ViewerPreferences"] = document.newDictionary(["/Direction": document.newName("/R2L")])
                    try document.check()
                }
                try making.save(document, name: file.name)
            } catch { try making.fail(file.url.lastPathComponent, error) }
        }
        return try making.result()
    }
}
