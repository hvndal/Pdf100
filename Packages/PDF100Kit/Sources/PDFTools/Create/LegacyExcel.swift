import FormatKit
import Foundation

/// Reads .xls workbooks (Excel 97 to 2003) and hands them on as .xlsx, so both kinds are laid out by the same code.
struct LegacyExcel {
    private struct Font { var points = 10.0, bold = false, italic = false, underline = false, color = 0x7FFF, name = "Arial" }
    private struct Style { var font = 0, format = 0, align = 0, vertical = 2, wraps = false, pattern = 0, fill = 64, border = false }
    private enum Value { case number(Double), text(String), bool(Bool), error(UInt8), blank }
    private struct Cell { var style: Int; var value: Value }
    private struct Sheet {
        var name = ""
        var rows: [Int: [Int: Cell]] = [:]
        var merges: [String] = []
        var columns: [(first: Int, last: Int, width: Double, hidden: Bool)] = []
        var heights: [Int: (points: Double, hidden: Bool)] = [:]
    }
    private var strings: [String] = []
    private var fonts: [Font] = []
    private var styles: [Style] = []
    private var formats: [Int: String] = [:]
    private var palette = Self.standardPalette
    private var uses1904 = false
    private var sheets: [Sheet] = []

    static func xlsx(from data: Data) throws -> Data {
        guard let file = CompoundFile(data) else { throw FormatError(.damaged, "This isn't an Excel workbook.") }
        if file.isProtected { throw FormatError(.protected, "The workbook has a password.") }
        guard let book = file.stream("Workbook") else { throw FormatError(.unsupported, "The workbook is older than Excel 97.") }
        var reader = LegacyExcel()
        try reader.read(book)
        return try reader.write()
    }

    // MARK: Reading

    private struct Record { var type: Int; var data: ArraySlice<UInt8>; var next: Int }
    private static func record(_ b: [UInt8], _ at: Int) -> Record? {
        guard at >= 0, at + 4 <= b.count else { return nil }
        let type = Int(b[at]) | Int(b[at + 1]) << 8, length = Int(b[at + 2]) | Int(b[at + 3]) << 8
        guard at + 4 + length <= b.count else { return nil }
        return Record(type: type, data: b[(at + 4)..<(at + 4 + length)], next: at + 4 + length)
    }
    private static func u16(_ d: ArraySlice<UInt8>, _ i: Int) -> Int { let p = d.startIndex + i; return p + 1 < d.endIndex ? Int(d[p]) | Int(d[p + 1]) << 8 : 0 }
    private static func u32(_ d: ArraySlice<UInt8>, _ i: Int) -> UInt32 { UInt32(u16(d, i)) | UInt32(u16(d, i + 2)) << 16 }
    private static func u8(_ d: ArraySlice<UInt8>, _ i: Int) -> Int { let p = d.startIndex + i; return p < d.endIndex ? Int(d[p]) : 0 }
    private static func double(_ d: ArraySlice<UInt8>, _ i: Int) -> Double { Double(bitPattern: UInt64(u32(d, i)) | UInt64(u32(d, i + 4)) << 32) }
    /// Numbers squeezed into 30 bits.
    private static func compact(_ v: UInt32) -> Double {
        let base = v & 2 != 0 ? Double(Int32(bitPattern: v) >> 2) : Double(bitPattern: UInt64(v & 0xFFFF_FFFC) << 32)
        return v & 1 != 0 ? base / 100 : base
    }
    private static func text(_ d: ArraySlice<UInt8>, _ at: Int, longLength: Bool) -> String {
        let count = longLength ? u16(d, at) : u8(d, at)
        let flags = u8(d, at + (longLength ? 2 : 1))
        var start = at + (longLength ? 3 : 2)
        if flags & 8 != 0 { start += 2 }
        if flags & 4 != 0 { start += 4 }
        let units = (0..<count).compactMap { n -> UInt16? in
            let p = start + (flags & 1 != 0 ? n * 2 : n)
            guard d.startIndex + p < d.endIndex else { return nil }
            return flags & 1 != 0 ? UInt16(u16(d, p)) : UInt16(u8(d, p))
        }
        return String(decoding: units, as: UTF16.self)
    }

    private mutating func read(_ b: [UInt8]) throws {
        guard let first = Self.record(b, 0), first.type == 0x809, Self.u16(first.data, 0) == 0x600 else { throw FormatError(.unsupported, "The workbook is older than Excel 97.") }
        var at = first.next
        var places: [(offset: Int, name: String)] = []
        while let r = Self.record(b, at) {
            at = r.next
            let d = r.data
            switch r.type {
            case 0x0A: at = b.count
            case 0x22: uses1904 = Self.u16(d, 0) == 1
            case 0x31:
                var f = Font()
                f.points = Double(Self.u16(d, 0)) / 20
                f.italic = Self.u16(d, 2) & 2 != 0
                f.color = Self.u16(d, 4)
                f.bold = Self.u16(d, 6) >= 600
                f.underline = Self.u8(d, 10) != 0
                f.name = Self.text(d, 14, longLength: false)
                fonts.append(f)
            case 0x41E: formats[Self.u16(d, 0)] = Self.text(d, 2, longLength: true)
            case 0xE0:
                var s = Style()
                s.font = Self.u16(d, 0); s.format = Self.u16(d, 2)
                let a = Self.u8(d, 6)
                s.align = a & 7; s.wraps = a & 8 != 0; s.vertical = a >> 4 & 7
                s.border = Self.u16(d, 10) != 0
                s.pattern = Int(Self.u32(d, 14) >> 26)
                s.fill = Self.u16(d, 18) & 0x7F
                styles.append(s)
            case 0x92:
                for n in 0..<min(56, Self.u16(d, 0)) { palette[8 + n] = Self.u8(d, 2 + n * 4) << 16 | Self.u8(d, 3 + n * 4) << 8 | Self.u8(d, 4 + n * 4) }
            case 0x85:
                // Hidden sheets and charts have nothing to print.
                if Self.u8(d, 4) & 3 == 0, Self.u8(d, 5) == 0 { places.append((Int(Self.u32(d, 0)), Self.text(d, 6, longLength: false))) }
            case 0xFC:
                var pieces = [d]
                while let more = Self.record(b, at), more.type == 0x3C { pieces.append(more.data); at = more.next }
                strings = Self.sharedStrings(pieces)
            default: break
            }
        }
        for place in places { sheets.append(try readSheet(b, place.offset, place.name)) }
        guard !sheets.isEmpty else { throw FormatError(.damaged, "The workbook has no sheets to show.") }
    }

    /// The shared text table runs across records, and a string can break anywhere. After a break its letters may switch between one and two bytes.
    private static func sharedStrings(_ pieces: [ArraySlice<UInt8>]) -> [String] {
        var piece = 0
        var at = pieces[0].startIndex + 8
        func advance() -> Bool {
            while at >= pieces[piece].endIndex { guard piece + 1 < pieces.count else { return false }; piece += 1; at = pieces[piece].startIndex }
            return true
        }
        func byte() -> Int? { guard advance() else { return nil }; defer { at += 1 }; return Int(pieces[piece][at]) }
        func short() -> Int? { guard let a = byte(), let b = byte() else { return nil }; return a | b << 8 }
        let total = Int(u32(pieces[0], 4))
        var out: [String] = []
        while out.count < total {
            guard let count = short(), var flags = byte() else { break }
            var skip = 0
            if flags & 8 != 0 { skip += 4 * (short() ?? 0) }
            if flags & 4 != 0 { let low = short() ?? 0, high = short() ?? 0; skip += low | high << 16 }
            var units: [UInt16] = []
            units.reserveCapacity(count)
            while units.count < count {
                if at >= pieces[piece].endIndex {
                    guard advance() else { break }
                    flags = Int(pieces[piece][at]); at += 1
                }
                guard let low = byte() else { break }
                if flags & 1 != 0 { units.append(UInt16(low | (byte() ?? 0) << 8)) } else { units.append(UInt16(low)) }
            }
            out.append(String(decoding: units, as: UTF16.self))
            while skip > 0, advance() { let step = min(skip, pieces[piece].endIndex - at); at += step; skip -= step }
        }
        return out
    }

    private func readSheet(_ b: [UInt8], _ offset: Int, _ name: String) throws -> Sheet {
        var sheet = Sheet()
        sheet.name = name
        guard let start = Self.record(b, offset), start.type == 0x809 else { throw FormatError(.damaged, "A sheet is missing.") }
        var at = start.next
        var depth = 0
        var waiting: (row: Int, column: Int)?
        func put(_ row: Int, _ column: Int, _ style: Int, _ value: Value) { sheet.rows[row, default: [:]][column] = Cell(style: style, value: value) }
        while let r = Self.record(b, at) {
            at = r.next
            let d = r.data
            // Charts placed on the sheet are stored inside it, between their own start and end marks.
            if r.type == 0x809 { depth += 1; continue }
            if r.type == 0x0A { if depth == 0 { break }; depth -= 1; continue }
            guard depth == 0 else { continue }
            let row = Self.u16(d, 0), column = Self.u16(d, 2), style = Self.u16(d, 4)
            switch r.type {
            case 0xFD: let n = Int(Self.u32(d, 6)); put(row, column, style, strings.indices.contains(n) ? .text(strings[n]) : .blank)
            case 0x203: put(row, column, style, .number(Self.double(d, 6)))
            case 0x27E: put(row, column, style, .number(Self.compact(Self.u32(d, 6))))
            case 0xBD: for n in 0..<max(0, (d.count - 6) / 6) { put(row, column + n, Self.u16(d, 4 + n * 6), .number(Self.compact(Self.u32(d, 6 + n * 6)))) }
            case 0xBE: for n in 0..<max(0, (d.count - 6) / 2) { put(row, column + n, Self.u16(d, 4 + n * 2), .blank) }
            case 0x201: put(row, column, style, .blank)
            case 0x204, 0xD6: put(row, column, style, .text(Self.text(d, 6, longLength: true)))
            case 0x205: put(row, column, style, Self.u8(d, 7) == 1 ? .error(UInt8(Self.u8(d, 6))) : .bool(Self.u8(d, 6) != 0))
            case 0x06:
                if Self.u16(d, 12) == 0xFFFF {
                    switch Self.u8(d, 6) {
                    case 0: waiting = (row, column); put(row, column, style, .blank)
                    case 1: put(row, column, style, .bool(Self.u8(d, 8) != 0))
                    case 2: put(row, column, style, .error(UInt8(Self.u8(d, 8))))
                    default: put(row, column, style, .blank)
                    }
                } else { put(row, column, style, .number(Self.double(d, 6))) }
            case 0x207:
                if let w = waiting { sheet.rows[w.row]?[w.column]?.value = .text(Self.text(d, 0, longLength: true)); waiting = nil }
            case 0xE5:
                for n in 0..<Self.u16(d, 0) where 2 + n * 8 + 8 <= d.count {
                    sheet.merges.append(Self.reference(Self.u16(d, 2 + n * 8), Self.u16(d, 6 + n * 8)) + ":" + Self.reference(Self.u16(d, 4 + n * 8), Self.u16(d, 8 + n * 8)))
                }
            case 0x7D: sheet.columns.append((row, min(255, column), Double(style) / 256, Self.u16(d, 8) & 1 != 0))
            case 0x208:
                let height = Self.u16(d, 6), options = Self.u16(d, 12)
                if options & 0x60 != 0 { sheet.heights[row] = (Double(height & 0x7FFF) / 20, options & 0x20 != 0) }
            default: break
            }
        }
        return sheet
    }

    // MARK: Writing

    private static func reference(_ row: Int, _ column: Int) -> String {
        var name = "", n = column + 1
        while n > 0 { name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name; n = (n - 1) / 26 }
        return name + String(row + 1)
    }
    private static func xml(_ s: String) -> String {
        let valid = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }))
        return valid.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private func color(_ index: Int) -> String? {
        guard palette.indices.contains(index), index != 64, index != 65 else { return nil }
        return "FF" + String(format: "%06X", palette[index])
    }

    private func write() throws -> Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let space = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let links = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let zip = ZipWriter()
        func add(_ path: String, _ text: String) { zip.add(path, Data((head + text).utf8)) }
        let numbers = Array(sheets.indices).map { $0 + 1 }
        let types = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        add("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(types)sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"\(types)styles+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"\(types)sharedStrings+xml\"/>"
            + numbers.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"\(types)worksheet+xml\"/>" }.joined() + "</Types>")
        add("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(links)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        add("xl/workbook.xml", "<workbook xmlns=\"\(space)\" xmlns:r=\"\(links)\"><workbookPr\(uses1904 ? " date1904=\"1\"" : "")/><sheets>"
            + numbers.map { "<sheet name=\"\(Self.xml(sheets[$0 - 1].name))\" sheetId=\"\($0)\" r:id=\"rId\($0)\"/>" }.joined() + "</sheets></workbook>")
        add("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + numbers.map { "<Relationship Id=\"rId\($0)\" Type=\"\(links)/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined()
            + "<Relationship Id=\"rId\(numbers.count + 1)\" Type=\"\(links)/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId\(numbers.count + 2)\" Type=\"\(links)/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>")
        add("xl/styles.xml", styleSheet(space))
        var table: [String] = []
        var index: [String: Int] = [:]
        for n in numbers {
            try Task.checkCancellation()
            add("xl/worksheets/sheet\(n).xml", sheetXML(sheets[n - 1], space, &table, &index))
        }
        add("xl/sharedStrings.xml", "<sst xmlns=\"\(space)\" count=\"\(table.count)\" uniqueCount=\"\(table.count)\">" + table.map { "<si><t xml:space=\"preserve\">\(Self.xml($0))</t></si>" }.joined() + "</sst>")
        return try zip.finish()
    }

    private func styleSheet(_ space: String) -> String {
        var out = "<styleSheet xmlns=\"\(space)\">"
        if !formats.isEmpty {
            out += "<numFmts count=\"\(formats.count)\">" + formats.sorted { $0.key < $1.key }.map { "<numFmt numFmtId=\"\($0.key)\" formatCode=\"\(Self.xml($0.value))\"/>" }.joined() + "</numFmts>"
        }
        let list = fonts.isEmpty ? [Font()] : fonts
        out += "<fonts count=\"\(list.count)\">" + list.map { f in
            "<font>" + (f.bold ? "<b/>" : "") + (f.italic ? "<i/>" : "") + (f.underline ? "<u/>" : "") + "<sz val=\"\(f.points > 0 ? f.points : 10)\"/>"
                + (color(f.color).map { "<color rgb=\"\($0)\"/>" } ?? "") + "<name val=\"\(Self.xml(f.name))\"/></font>"
        }.joined() + "</fonts>"
        let cells = styles.isEmpty ? [Style()] : styles
        out += "<fills count=\"\(cells.count + 2)\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>" + cells.map { s in
            guard s.pattern > 0, let c = color(s.fill) else { return "<fill><patternFill patternType=\"none\"/></fill>" }
            return "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"\(c)\"/></patternFill></fill>"
        }.joined() + "</fills>"
        let side = ["left", "right", "top", "bottom"].map { "<\($0) style=\"thin\"><color rgb=\"FF808080\"/></\($0)>" }.joined()
        out += "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border><border>\(side)<diagonal/></border></borders>"
        out += "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"\(cells.count)\">"
        for (n, s) in cells.enumerated() {
            // Font 4 is skipped in the numbering, a quirk of the old format.
            let font = min(list.count - 1, s.font > 3 ? s.font - 1 : s.font)
            let align = ["", "left", "center", "right", "fill", "justify", "centerContinuous", ""][s.align]
            let vertical = ["top", "center", "", "justify"][min(3, s.vertical)]
            out += "<xf numFmtId=\"\(s.format)\" fontId=\"\(font)\" fillId=\"\(n + 2)\" borderId=\"\(s.border ? 1 : 0)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment"
                + (align.isEmpty ? "" : " horizontal=\"\(align)\"") + (vertical.isEmpty ? "" : " vertical=\"\(vertical)\"") + (s.wraps ? " wrapText=\"1\"" : "") + "/></xf>"
        }
        return out + "</cellXfs></styleSheet>"
    }

    private func sheetXML(_ sheet: Sheet, _ space: String, _ table: inout [String], _ index: inout [String: Int]) -> String {
        var out = "<worksheet xmlns=\"\(space)\">"
        if !sheet.columns.isEmpty {
            out += "<cols>" + sheet.columns.sorted { $0.first < $1.first }.map { "<col min=\"\($0.first + 1)\" max=\"\($0.last + 1)\" width=\"\($0.width)\" customWidth=\"1\"\($0.hidden ? " hidden=\"1\"" : "")/>" }.joined() + "</cols>"
        }
        out += "<sheetData>"
        for row in sheet.rows.keys.sorted() {
            let height = sheet.heights[row]
            out += "<row r=\"\(row + 1)\"" + (height.map { " ht=\"\($0.points)\" customHeight=\"1\"\($0.hidden ? " hidden=\"1\"" : "")" } ?? "") + ">"
            for (column, cell) in (sheet.rows[row] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let start = "<c r=\"\(Self.reference(row, column))\" s=\"\(styles.isEmpty ? 0 : min(cell.style, styles.count - 1))\""
                switch cell.value {
                case .blank: out += start + "/>"
                case let .number(v): out += v.isFinite ? start + "><v>\(v)</v></c>" : start + "/>"
                case let .bool(v): out += start + " t=\"b\"><v>\(v ? 1 : 0)</v></c>"
                case let .error(code): out += start + " t=\"e\"><v>\(Self.errors[code] ?? "#N/A")</v></c>"
                case let .text(s):
                    let n = index[s] ?? table.count
                    if n == table.count { index[s] = n; table.append(s) }
                    out += start + " t=\"s\"><v>\(n)</v></c>"
                }
            }
            out += "</row>"
        }
        out += "</sheetData>"
        if !sheet.merges.isEmpty { out += "<mergeCells count=\"\(sheet.merges.count)\">" + sheet.merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>" }
        return out + "</worksheet>"
    }

    private static let errors: [UInt8: String] = [0x00: "#NULL!", 0x07: "#DIV/0!", 0x0F: "#VALUE!", 0x17: "#REF!", 0x1D: "#NAME?", 0x24: "#NUM!", 0x2A: "#N/A"]
    private static let standardPalette: [Int] = {
        let basic = [0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF]
        let rest = [0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, 0xC0C0C0, 0x808080, 0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, 0xFF8080, 0x0066CC, 0xCCCCFF,
                    0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, 0x800080, 0x800000, 0x008080, 0x0000FF, 0x00CCFF, 0xCCFFFF, 0xCCFFCC, 0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99,
                    0x3366FF, 0x33CCCC, 0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696, 0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333]
        return basic + basic + rest
    }()
}
