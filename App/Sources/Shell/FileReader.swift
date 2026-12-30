import CoreGraphics
import PDFKit
import PDFTools
import ToolModel

/// Looks at a file on the device and notes what matters for suggestions. Reads a handful of pages, so long files stay quick.
enum FileReader {
    static func traits(for files: [InputFile]) async -> [FileTraits] {
        await Task.detached(priority: .userInitiated) { files.map { traits(for: $0) } }.value
    }
    static func traits(for file: InputFile) -> FileTraits {
        var f = FileTraits(kind: file.kind)
        f.bytes = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard file.kind == .pdf else { return f }
        let doc: PDFDocument
        do { doc = try PDFSource.document(file) } catch let e as ToolError where e == .locked { f.isLocked = true; return f } catch { f.isDamaged = true; return f }
        guard doc.pageCount > 0 else { f.isDamaged = true; return f }
        f.pages = doc.pageCount
        f.isUnlocked = doc.isEncrypted && !(file.password ?? "").isEmpty
        f.chapters = doc.outlineRoot?.numberOfChildren ?? 0

        var words = 0, pictures = 0
        let sample = spread(8, over: doc.pageCount)
        for i in sample {
            guard let page = doc.page(at: i) else { continue }
            let hasWords = (page.string ?? "").contains { $0.isLetter || $0.isNumber }
            if hasWords { words += 1 } else if let p = page.pageRef, hasPicture(p) { pictures += 1 }
        }
        // Pages with neither words nor pictures are blank, and a blank page isn't a scan.
        f.hasText = words > 0 || pictures == 0
        f.isScan = words == 0 && pictures * 2 >= sample.count

        for i in 0..<min(doc.pageCount, 60) {
            for a in doc.page(at: i)?.annotations ?? [] {
                switch a.type {
                case "Widget":
                    if a.isReadOnly { continue }
                    if a.widgetFieldType == .signature { f.signatureFields += 1; f.formFields += 1 } else if a.widgetFieldType != .button || a.widgetControlType != .pushButtonControl { f.formFields += 1 }
                case "Link", "Popup", nil: continue
                default: f.notes += 1
                }
            }
        }
        return f
    }
    /// Page numbers spread evenly through a document, always with the first one.
    static func spread(_ n: Int, over count: Int) -> [Int] {
        count <= n ? Array(0..<max(0, count)) : (0..<n).map { $0 * count / n }
    }

    /// True if the page shows an image, directly or one level inside a form.
    private static func hasPicture(_ page: CGPDFPage) -> Bool {
        var node = page.dictionary
        // Resources can be inherited from a parent in the page tree.
        for _ in 0..<16 {
            guard let d = node else { return false }
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(d, "Resources", &resources), let resources { return holdsPicture(resources, depth: 0) }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(d, "Parent", &parent) else { return false }
            node = parent
        }
        return false
    }
    private static func holdsPicture(_ resources: CGPDFDictionaryRef, depth: Int) -> Bool {
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return false }
        var found = false
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let d = CGPDFStreamGetDictionary(stream) else { return true }
            var name: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(d, "Subtype", &name), let name else { return true }
            switch String(cString: name) {
            case "Image": found = true
            case "Form":
                var inner: CGPDFDictionaryRef?
                if depth < 2, CGPDFDictionaryGetDictionary(d, "Resources", &inner), let inner { found = holdsPicture(inner, depth: depth + 1) }
            default: break
            }
            return !found
        }, nil)
        return found
    }
}
