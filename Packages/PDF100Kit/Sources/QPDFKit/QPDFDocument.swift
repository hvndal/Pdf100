import CQPDF
import Foundation

/// An error from the PDF structure engine, with a message fit for logs.
public struct QPDFError: Error, CustomStringConvertible, Equatable {
    public enum Code: Sendable { case wrongPassword, damaged, unsupported, io, other }
    public let code: Code
    public let message: String
    public init(_ code: Code, _ message: String) { self.code = code; self.message = message }
    public var description: String { message }
}

/// What a protected PDF lets people do without the owner password.
public struct PDFPermissions: Equatable, Sendable, Codable {
    public var print = true
    public var copy = true
    public var modify = true
    public var annotate = true
    public var fillForms = true
    public var assemble = true
    public init() {}
    public init(print: Bool, copy: Bool, modify: Bool, annotate: Bool, fillForms: Bool, assemble: Bool) {
        self.print = print; self.copy = copy; self.modify = modify
        self.annotate = annotate; self.fillForms = fillForms; self.assemble = assemble
    }
}

/// How to write a document.
public struct QPDFWriteOptions: Sendable {
    public enum Encryption: Sendable {
        /// Writes without encryption, even if the source was protected.
        case none
        /// Keeps the source document's encryption.
        case preserve
        /// AES-256 (security handler revision 6).
        case aes256(user: String, owner: String, permissions: PDFPermissions)
    }
    public enum ObjectStreams: Sendable { case preserve, generate, disable }
    public var encryption: Encryption = .none
    public var objectStreams: ObjectStreams = .generate
    /// Reorders the file so the first page can show before the rest has loaded.
    public var linearize = false
    /// Recompresses existing streams at the highest level. Slower, smaller.
    public var maximumCompression = false
    public var minimumVersion: String?
    public var forceVersion: String?
    public init() {}
}

/// A PDF opened for structural work: pages, objects, encryption, repair.
///
/// Not thread safe. Create, use and drop an instance inside one task.
public final class QPDFDocument {
    let q: qpdf_data
    private var source: UnsafeMutableRawPointer?
    private var retained: [QPDFDocument] = []

    /// Opens a PDF from memory. Damaged files are repaired where possible; see `warnings`.
    public init(data: Data, password: String? = nil) throws {
        // qpdf keeps pointers into this buffer, so it has to live, unmoved, as long as the document.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(1, data.count), alignment: 16)
        data.copyBytes(to: UnsafeMutableRawBufferPointer(start: buffer, count: data.count))
        source = buffer
        let bytes = UnsafePointer(buffer.assumingMemoryBound(to: CChar.self)), size = UInt64(data.count)
        var engine = Self.engine()
        func read(_ password: [UInt8]?) -> Bool {
            let status = password.map { p in (p + [0]).withUnsafeBufferPointer { $0.withMemoryRebound(to: CChar.self) { qpdf_read_memory(engine, "document.pdf", bytes, size, $0.baseAddress) } } }
                ?? qpdf_read_memory(engine, "document.pdf", bytes, size, nil)
            return status & 2 == 0
        }
        var opened = false, error: QPDFError?
        for (i, p) in Self.spellings(password).enumerated() {
            if i > 0 {
                var old: qpdf_data? = engine
                qpdf_cleanup(&old)
                engine = Self.engine()
            }
            opened = read(p)
            if opened { break }
            let found = Self.takeError(engine) ?? QPDFError(.damaged, "The file could not be read.")
            if error == nil || found.code != .wrongPassword { error = found }
            if found.code != .wrongPassword { break }
        }
        q = engine
        if !opened { throw error ?? QPDFError(.damaged, "The file could not be read.") }
    }
    private static func engine() -> qpdf_data {
        let q: qpdf_data = qpdf_init()
        qpdf_set_suppress_warnings(q, 1)
        qpdf_silence_errors(q)
        return q
    }
    /// The bytes a typed password may stand for. Only locks made since 2008 say how letters such as "ü" are stored. Older ones took whatever the system used.
    static func spellings(_ password: String?) -> [[UInt8]?] {
        guard let password else { return [nil] }
        var out = [Array(password.utf8)]
        guard out[0].contains(where: { $0 > 127 }) else { return out }
        let whole = password.precomposedStringWithCanonicalMapping
        for p in [whole, password.precomposedStringWithCompatibilityMapping, password.decomposedStringWithCanonicalMapping] { out.append(Array(p.utf8)) }
        // The PDF standard's own list of letters, which differs from Latin-1 in a few places.
        let special = Array("•†‡…—–ƒ⁄‹›−‰„“”‘’‚™ﬁﬂŁŒŠŸŽıłœšž".unicodeScalars)
        let standard = whole.unicodeScalars.map { u -> UInt8? in
            if u == "€" { return 0xA0 }
            if let i = special.firstIndex(of: u) { return UInt8(0x80 + i) }
            return (0x80...0xA0).contains(u.value) ? nil : UInt8(exactly: u.value)
        }
        if !standard.contains(nil) { out.append(standard.compactMap { $0 }) }
        for e in [String.Encoding.windowsCP1252, .macOSRoman, .windowsCP1250, .windowsCP1251] { if let d = whole.data(using: e) { out.append([UInt8](d)) } }
        var seen: Set<[UInt8]> = []
        return out.filter { seen.insert($0).inserted }
    }

    public convenience init(url: URL, password: String? = nil) throws {
        try self.init(data: Data(contentsOf: url), password: password)
    }

    /// A new document with no pages.
    public init() {
        q = qpdf_init()
        qpdf_set_suppress_warnings(q, 1)
        qpdf_silence_errors(q)
        _ = qpdf_empty_pdf(q)
    }

    deinit {
        var handle: qpdf_data? = q
        qpdf_cleanup(&handle)
        source?.deallocate()
    }

    // Swift may drop a PDFObject right after reading its handle, while the C call using that handle is
    // still being set up. Retired handles are therefore freed in batches, oldest first, never at once.
    private var retired: [qpdf_oh] = []
    func retire(_ handle: qpdf_oh) {
        retired.append(handle)
        guard retired.count >= 8192 else { return }
        for old in retired.prefix(4096) { qpdf_oh_release(q, old) }
        retired.removeFirst(4096)
    }

    // MARK: Errors

    func takeError() -> QPDFError? { Self.takeError(q) }
    private static func takeError(_ q: qpdf_data) -> QPDFError? {
        guard qpdf_has_error(q) != 0, let e = qpdf_get_error(q) else { return nil }
        let text = String(cString: qpdf_get_error_full_text(q, e))
        switch qpdf_get_error_code(q, e) {
        case qpdf_e_password: return QPDFError(.wrongPassword, text)
        case qpdf_e_damaged_pdf: return QPDFError(.damaged, text)
        case qpdf_e_unsupported: return QPDFError(.unsupported, text)
        case qpdf_e_system: return QPDFError(.io, text)
        default: return QPDFError(.other, text)
        }
    }

    /// Throws if the engine recorded an error since the last check.
    public func check() throws { if let error = takeError() { throw error } }

    func shim(_ status: Int32) throws {
        if status != 0 { throw QPDFError(.other, String(cString: pdf100_last_error())) }
    }

    /// Problems found, and usually repaired, while reading.
    public func takeWarnings() -> [String] {
        var out: [String] = []
        while qpdf_more_warnings(q) != 0, let w = qpdf_next_warning(q) {
            out.append(String(cString: qpdf_get_error_message_detail(q, w)))
        }
        return out
    }

    // MARK: Facts

    public var pageCount: Int { max(0, Int(qpdf_get_num_pages(q))) }
    public var isEncrypted: Bool { qpdf_is_encrypted(q) != 0 }
    public var isLinearized: Bool { qpdf_is_linearized(q) != 0 }
    public var version: String { qpdf_get_pdf_version(q).map { String(cString: $0) } ?? "" }
    /// What the document allows for the password it was opened with.
    public var permissions: PDFPermissions {
        PDFPermissions(
            print: qpdf_allow_print_low_res(q) != 0, copy: qpdf_allow_extract_all(q) != 0,
            modify: qpdf_allow_modify_other(q) != 0, annotate: qpdf_allow_modify_annotation(q) != 0,
            fillForms: qpdf_allow_modify_form(q) != 0, assemble: qpdf_allow_modify_assembly(q) != 0)
    }

    public var trailer: PDFObject { wrap(qpdf_get_trailer(q)) }
    public var root: PDFObject { wrap(qpdf_get_root(q)) }

    // MARK: Pages

    public func page(_ index: Int) -> PDFObject { wrap(qpdf_get_page_n(q, index)) }

    /// Copies a page, with its form fields and annotations, from any open document (including this one).
    /// The source must stay open until this document has been written, which this class takes care of.
    public func insertPage(from other: QPDFDocument, index: Int, at position: Int? = nil) throws {
        if other !== self, !retained.contains(where: { $0 === other }) { retained.append(other) }
        try shim(pdf100_copy_page(q, other.q, Int32(index), Int32(position ?? -1)))
    }

    public func removePage(_ index: Int) throws {
        _ = qpdf_remove_page(q, qpdf_get_page_n(q, index))
        try check()
    }

    /// Keeps only the given pages, in the given order. Repeating an index duplicates the page.
    public func selectPages(_ order: [Int]) throws {
        let count = pageCount
        guard order.allSatisfy({ (0..<count).contains($0) }) else { throw QPDFError(.other, "Page out of range.") }
        try shim(pdf100_select_pages(q, order.map(Int32.init), order.count))
    }

    /// Merges a page's content streams into one, which makes editing its content simpler.
    public func coalesceContents(ofPage index: Int) throws { try shim(pdf100_coalesce_contents(q, Int32(index))) }

    /// Wraps a page of another document as a reusable drawing (form XObject) in this one.
    public func pageAsXObject(from other: QPDFDocument, index: Int) throws -> PDFObject {
        if other !== self, !retained.contains(where: { $0 === other }) { retained.append(other) }
        let handle = pdf100_page_as_xobject(q, other.q, Int32(index))
        guard handle != 0 else { throw QPDFError(.other, String(cString: pdf100_last_error())) }
        return wrap(handle)
    }

    public func removeUnusedResources(ofPage index: Int) throws { try shim(pdf100_remove_unreferenced_resources(q, Int32(index))) }

    // MARK: Forms and annotations

    /// Draws annotations and form fields into the page and removes them. Fields only show if they have a picture, so call `PDFForm.completePictures` first.
    public func flattenAnnotations() throws { try shim(pdf100_flatten_annotations(q, 0, 0)) }

    // MARK: Making objects

    func wrap(_ handle: qpdf_oh) -> PDFObject { PDFObject(document: self, handle: handle) }
    public func newNull() -> PDFObject { wrap(qpdf_oh_new_null(q)) }
    public func newBool(_ v: Bool) -> PDFObject { wrap(qpdf_oh_new_bool(q, v ? 1 : 0)) }
    public func newInt(_ v: Int) -> PDFObject { wrap(qpdf_oh_new_integer(q, Int64(v))) }
    public func newReal(_ v: Double, places: Int = 4) -> PDFObject { wrap(qpdf_oh_new_real_from_double(q, v, Int32(places))) }
    /// A name such as "/Type". The leading slash is added if missing.
    public func newName(_ v: String) -> PDFObject { wrap(PDFName.withBytes(v.hasPrefix("/") ? v : "/" + v) { qpdf_oh_new_name(q, $0) }) }
    /// A text string, stored so any Unicode text survives.
    public func newString(_ v: String) -> PDFObject { wrap(qpdf_oh_new_unicode_string(q, v)) }
    public func newBytes(_ v: Data) -> PDFObject {
        wrap(v.withUnsafeBytes { p in qpdf_oh_new_binary_string(q, p.bindMemory(to: CChar.self).baseAddress ?? UnsafePointer(emptyCString), v.count) })
    }
    public func newArray(_ items: [PDFObject] = []) -> PDFObject {
        let array = wrap(qpdf_oh_new_array(q))
        for item in items { qpdf_oh_append_item(q, array.handle, item.handle) }
        return array
    }
    public func newArray(numbers: [Double]) -> PDFObject { newArray(numbers.map { newReal($0) }) }
    public func newDictionary(_ entries: KeyValuePairs<String, PDFObject> = [:]) -> PDFObject {
        let d = wrap(qpdf_oh_new_dictionary(q))
        for (key, value) in entries { d[key] = value }
        return d
    }
    /// A stream object. Pass a filter name only if `data` is already encoded with it, for example "/DCTDecode" for JPEG.
    public func newStream(_ data: Data, filter: String? = nil, parameters: PDFObject? = nil) -> PDFObject {
        let stream = wrap(qpdf_oh_new_stream(q))
        stream.setStream(data, filter: filter, parameters: parameters)
        return stream
    }
    /// Reads an object from PDF syntax, for example "<< /Type /Action >>".
    public func parse(_ syntax: String) throws -> PDFObject {
        let object = wrap(qpdf_oh_parse(q, syntax))
        try check()
        return object
    }
    public func makeIndirect(_ object: PDFObject) -> PDFObject { wrap(qpdf_make_indirect_object(q, object.handle)) }
    public func object(id: Int, generation: Int = 0) -> PDFObject { wrap(qpdf_get_object_by_id(q, Int32(id), Int32(generation))) }
    /// Copies an object and everything it refers to from another document.
    public func copyForeign(_ object: PDFObject) -> PDFObject {
        if object.document !== self, !retained.contains(where: { $0 === object.document }) { retained.append(object.document) }
        return wrap(qpdf_oh_copy_foreign_object(q, object.document.q, object.handle))
    }

    // MARK: Info dictionary

    /// Reads a document information entry such as "Title". Returns nil if it is missing.
    public func info(_ key: String) -> String? {
        guard let info = trailer["/Info"], info.isDictionary else { return nil }
        return info["/" + key]?.string
    }
    public func setInfo(_ key: String, _ value: String?) {
        var info = trailer["/Info"]
        if info == nil || info?.isDictionary != true {
            guard value != nil else { return }
            let fresh = makeIndirect(newDictionary())
            trailer["/Info"] = fresh
            info = fresh
        }
        info?["/" + key] = value.map { newString($0) }
    }

    // MARK: Writing

    /// Serializes the document. Objects nothing refers to any more are left out of the result.
    public func write(_ options: QPDFWriteOptions = QPDFWriteOptions(), progress: ((Int) -> Void)? = nil) throws -> Data {
        // The engine only updates this entry. A trailer rebuilt from a damaged file has none, and strict readers need it.
        if trailer["/Size"] == nil { trailer["/Size"] = newInt(1) }
        _ = qpdf_init_write_memory(q)
        try check()
        qpdf_set_object_stream_mode(q, options.objectStreams == .generate ? qpdf_o_generate : options.objectStreams == .disable ? qpdf_o_disable : qpdf_o_preserve)
        qpdf_set_linearization(q, options.linearize ? 1 : 0)
        qpdf_set_compress_streams(q, 1)
        if options.maximumCompression { try shim(pdf100_writer_max_compression(q)) }
        switch options.encryption {
        case .none: qpdf_set_preserve_encryption(q, 0)
        case .preserve: qpdf_set_preserve_encryption(q, 1)
        case let .aes256(user, owner, p):
            qpdf_set_preserve_encryption(q, 0)
            qpdf_set_r6_encryption_parameters2(
                q, user, owner, 1, p.copy ? 1 : 0, p.assemble ? 1 : 0, p.annotate ? 1 : 0, p.fillForms ? 1 : 0,
                p.modify ? 1 : 0, p.print ? qpdf_r3p_full : qpdf_r3p_none, 1)
        }
        if let v = options.minimumVersion { qpdf_set_minimum_pdf_version(q, v) }
        if let v = options.forceVersion { qpdf_force_pdf_version(q, v) }
        let box = progress.map { ProgressBox($0) }
        if let box {
            qpdf_register_progress_reporter(q, { percent, data in
                Unmanaged<ProgressBox>.fromOpaque(data!).takeUnretainedValue().report(Int(percent))
            }, Unmanaged.passUnretained(box).toOpaque())
        }
        let status = withExtendedLifetime(box) { qpdf_write(q) }
        if status & 2 != 0 { throw takeError() ?? QPDFError(.other, "The file could not be written.") }
        let length = qpdf_get_buffer_length(q)
        guard let bytes = qpdf_get_buffer(q), length > 0 else { throw QPDFError(.other, "Nothing was written.") }
        return Data(bytes: bytes, count: length)
    }

    public func write(to url: URL, _ options: QPDFWriteOptions = QPDFWriteOptions(), progress: ((Int) -> Void)? = nil) throws {
        try write(options, progress: progress).write(to: url, options: .atomic)
    }
}

private final class ProgressBox {
    let report: (Int) -> Void
    init(_ report: @escaping (Int) -> Void) { self.report = report }
}
nonisolated(unsafe) private let emptyCString: UnsafeMutablePointer<CChar> = {
    let p = UnsafeMutablePointer<CChar>.allocate(capacity: 1); p.pointee = 0; return p
}()
