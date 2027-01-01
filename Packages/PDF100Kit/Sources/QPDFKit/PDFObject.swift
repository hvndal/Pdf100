import CQPDF
import Foundation

extension Double {
    /// Without its fraction, or nil if it is too large or not a number. Damaged files hold both, and a plain conversion would crash.
    /// PDF integers have 32 bits. With larger ones, sums and products would overflow.
    var whole: Int? { Int32(exactly: rounded(.towardZero)).map(Int.init) }
}

/// A value inside a PDF: number, name, string, array, dictionary, stream or reference.
///
/// Dictionaries, arrays and streams behave like references: changing one changes the document.
public struct PDFObject {
    public let document: QPDFDocument
    private let box: Box
    var handle: qpdf_oh { box.handle }

    private final class Box {
        let document: QPDFDocument
        let handle: qpdf_oh
        init(_ document: QPDFDocument, _ handle: qpdf_oh) { self.document = document; self.handle = handle }
        deinit { document.retire(handle) }
    }

    init(document: QPDFDocument, handle: qpdf_oh) {
        self.document = document
        box = Box(document, handle)
    }
    private var q: qpdf_data { document.q }

    // MARK: Kinds

    public var isNull: Bool { qpdf_oh_is_initialized(q, handle) == 0 || qpdf_oh_is_null(q, handle) != 0 }
    public var isDictionary: Bool { qpdf_oh_is_dictionary(q, handle) != 0 }
    public var isArray: Bool { qpdf_oh_is_array(q, handle) != 0 }
    public var isStream: Bool { qpdf_oh_is_stream(q, handle) != 0 }
    public var isName: Bool { qpdf_oh_is_name(q, handle) != 0 }
    public var isString: Bool { qpdf_oh_is_string(q, handle) != 0 }
    public var isNumber: Bool { qpdf_oh_is_number(q, handle) != 0 }
    public var isBool: Bool { qpdf_oh_is_bool(q, handle) != 0 }
    public var isIndirect: Bool { qpdf_oh_is_indirect(q, handle) != 0 }
    /// The object number, or 0 for a value stored inline.
    public var objectID: Int { Int(qpdf_oh_get_object_id(q, handle)) }
    public var generation: Int { Int(qpdf_oh_get_generation(q, handle)) }

    // MARK: Values

    public var bool: Bool? { isBool ? qpdf_oh_get_bool_value(q, handle) != 0 : nil }
    /// Nil for everything that doesn't fit in 32 bits, as in `whole`.
    public var int: Int? { qpdf_oh_is_integer(q, handle) != 0 ? Int32(exactly: qpdf_oh_get_int_value(q, handle)).map(Int.init) : double.flatMap(\.whole) }
    public var double: Double? { isNumber ? qpdf_oh_get_numeric_value(q, handle) : nil }
    /// A name with its leading slash, for example "/Page".
    public var name: String? { isName ? PDFName.text(qpdf_oh_get_name(q, handle)) : nil }
    /// A text string decoded from PDFDocEncoding or UTF-16.
    public var string: String? { isString ? String(cString: qpdf_oh_get_utf8_value(q, handle)) : nil }
    /// The raw bytes of a string.
    public var bytes: Data? {
        guard isString else { return nil }
        var length = 0
        guard let p = qpdf_oh_get_binary_string_value(q, handle, &length) else { return Data() }
        return Data(bytes: p, count: length)
    }

    // MARK: Arrays

    public var count: Int { isArray ? Int(qpdf_oh_get_array_n_items(q, handle)) : 0 }
    public subscript(index: Int) -> PDFObject { document.wrap(qpdf_oh_get_array_item(q, handle, Int32(index))) }
    public var array: [PDFObject]? { isArray ? (0..<count).map { self[$0] } : nil }
    public var numbers: [Double]? {
        guard let array else { return nil }
        let values = array.compactMap(\.double)
        return values.count == array.count ? values : nil
    }
    public func append(_ item: PDFObject) { qpdf_oh_append_item(q, handle, item.handle) }
    public func insert(_ item: PDFObject, at index: Int) { qpdf_oh_insert_item(q, handle, Int32(index), item.handle) }
    public func set(_ item: PDFObject, at index: Int) { qpdf_oh_set_array_item(q, handle, Int32(index), item.handle) }
    public func remove(at index: Int) { qpdf_oh_erase_item(q, handle, Int32(index)) }

    // MARK: Dictionaries

    /// The dictionary part of a stream, or the object itself.
    public var dictionary: PDFObject { isStream ? document.wrap(qpdf_oh_get_dict(q, handle)) : self }

    /// Keys include their leading slash.
    public var keys: [String] {
        let d = dictionary
        guard d.isDictionary else { return [] }
        qpdf_oh_begin_dict_key_iter(q, d.handle)
        var out: [String] = []
        while qpdf_oh_dict_more_keys(q) != 0 { out.append(PDFName.text(qpdf_oh_dict_next_key(q))) }
        return out
    }
    public func has(_ key: String) -> Bool {
        let d = dictionary
        return d.isDictionary && PDFName.withBytes(key) { qpdf_oh_has_key(q, d.handle, $0) } != 0
    }
    /// Reads or replaces an entry. Setting nil removes it. Missing and null entries read as nil.
    public subscript(key: String) -> PDFObject? {
        get {
            let d = dictionary
            guard d.isDictionary else { return nil }
            return PDFName.withBytes(key) { k in qpdf_oh_has_key(q, d.handle, k) != 0 ? document.wrap(qpdf_oh_get_key(q, d.handle, k)) : nil }
        }
        nonmutating set {
            let d = dictionary
            guard d.isDictionary else { return }
            PDFName.withBytes(key) { k in if let newValue { qpdf_oh_replace_key(q, d.handle, k, newValue.handle) } else { qpdf_oh_remove_key(q, d.handle, k) } }
        }
    }
    /// Looks the key up on this page and then on its ancestors, as page attributes require.
    public func inherited(_ key: String) -> PDFObject? {
        var node: PDFObject? = self
        var depth = 0
        while let current = node, depth < 64 {
            if let value = current[key] { return value }
            node = current["/Parent"]
            depth += 1
        }
        return nil
    }

    // MARK: Streams

    public enum Decode: Sendable {
        /// The bytes exactly as stored.
        case raw
        /// Undoes general filters such as Flate, LZW and ASCII85, but leaves JPEG and other image data alone.
        case full
    }

    /// The stream's bytes, or nil if they can't be decoded this way.
    public func streamData(_ decode: Decode = .full) -> Data? {
        guard isStream else { return nil }
        var buffer: UnsafeMutablePointer<UInt8>?
        var length = 0
        var filtered: Int32 = 0
        let level = decode == .raw ? qpdf_dl_none : qpdf_dl_specialized
        guard qpdf_oh_get_stream_data(q, handle, level, &filtered, &buffer, &length) & 2 == 0 else {
            _ = document.takeError()
            return nil
        }
        guard let buffer else { return Data() }
        defer { var p: UnsafeMutablePointer<UInt8>? = buffer; qpdf_oh_free_buffer(&p) }
        if decode == .full, filtered == 0, self["/Filter"] != nil { return nil }
        return Data(bytes: buffer, count: length)
    }
    /// Names of the filters on this stream, outermost first.
    public var filters: [String] {
        guard let f = self["/Filter"] else { return [] }
        return f.name.map { [$0] } ?? f.array?.compactMap(\.name) ?? []
    }
    public func setStream(_ data: Data, filter: String? = nil, parameters: PDFObject? = nil) {
        let f = filter.map { document.newName($0) } ?? document.newNull()
        let p = parameters ?? document.newNull()
        data.withUnsafeBytes { raw in
            let base = raw.bindMemory(to: UInt8.self).baseAddress
            var zero: UInt8 = 0
            if let base { qpdf_oh_replace_stream_data(q, handle, base, data.count, f.handle, p.handle) } else {
                qpdf_oh_replace_stream_data(q, handle, &zero, 0, f.handle, p.handle)
            }
        }
    }
    /// All of a page's content, decoded and joined.
    public var pageContent: Data? {
        var buffer: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard qpdf_oh_get_page_content_data(q, handle, &buffer, &length) & 2 == 0 else { _ = document.takeError(); return nil }
        guard let buffer else { return Data() }
        defer { var p: UnsafeMutablePointer<UInt8>? = buffer; qpdf_oh_free_buffer(&p) }
        return Data(bytes: buffer, count: length)
    }

    /// PDF syntax for this value, for inspection and tests.
    public var syntax: String { String(cString: qpdf_oh_unparse_resolved(q, handle)) }
}
