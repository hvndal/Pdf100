import CQPDF
import Foundation
import Testing
@testable import QPDFKit

/// Files that try to keep a secret after it was redacted. Every test writes the file and then searches all that can be reached in it.
@Suite struct LeakTests {
    let area = ContentRect(left: 60, bottom: 90, right: 400, top: 230)

    /// Where a secret still stands in the written file.
    func places(_ doc: QPDFDocument, _ needle: String) throws -> [String] {
        let d = try QPDFDocument(data: doc.write())
        var out: [String] = [], seen = Set<Int>()
        func walk(_ o: PDFObject, _ path: String, _ depth: Int) {
            guard depth < 40, !o.isIndirect || seen.insert(o.objectID).inserted else { return }
            if let s = o.string { if s.contains(needle) { out.append(path) }; return }
            if o.isStream, let b = o.streamData(), b.range(of: Data(needle.utf8)) != nil { out.append(path) }
            if let list = o.array { for (i, x) in list.enumerated() { walk(x, "\(path)[\(i)]", depth + 1) } } else {
                for k in o.keys { if k.contains(needle) { out.append(path + k) }; if let v = o[k] { walk(v, path + k, depth + 1) } }
            }
        }
        walk(d.trailer, "", 0)
        return out
    }
    /// What the redaction tool does, apart from drawing a page as a picture. That is stood in for by an empty page.
    @discardableResult
    func redact(_ doc: QPDFDocument, page: Int = 0, _ box: ContentRect? = nil) throws -> (outcome: PageRedactor.Outcome, counts: DocumentRedaction.Counts) {
        let box = box ?? area, r = PageRedactor(try PageContent(document: doc, page: page), boxes: [box])
        let outcome = try r.run(decoder: { _, _ in nil })
        if outcome == .edited { try r.content.commit() } else { doc.page(page)["/Contents"] = doc.newStream(Data()); doc.page(page)["/Resources"] = doc.newDictionary() }
        let (_, words) = DocumentRedaction.annotations(doc, page: page, boxes: [box])
        let counts = DocumentRedaction.document(doc, pages: [page], removed: RemovedText(r.removedText + words))
        try DocumentRedaction.separatePages(doc)
        return (outcome, counts)
    }
    func form(_ d: QPDFDocument, _ content: String, _ extra: [String: String] = [:]) throws -> PDFObject {
        let f = d.newStream(Data(content.utf8))
        for (k, v) in ["/Type": "/XObject", "/Subtype": "/Form", "/BBox": "[0 0 612 792]"].merging(extra, uniquingKeysWith: { $1 }) { f[k] = try d.parse(v) }
        return d.makeIndirect(f)
    }
    func picture(_ d: QPDFDocument) throws -> PDFObject {
        let i = d.newStream(Data(String(repeating: "SECRETPIXELS", count: 100).utf8))
        for (k, v) in ["/Type": "/XObject", "/Subtype": "/Image", "/Width": "40", "/Height": "30", "/BitsPerComponent": "8", "/ColorSpace": "/DeviceGray"] { i[k] = try d.parse(v) }
        return d.makeIndirect(i)
    }
    let font = "/Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >>"
    /// Pages that all use one list of resources.
    func sharing(_ contents: [String], _ resources: (QPDFDocument) throws -> PDFObject) throws -> QPDFDocument {
        let b = QPDFDocument(), list = b.makeIndirect(try resources(b))
        for c in contents {
            let p = try b.parse("<< /Type /Page /MediaBox [0 0 612 792] >>")
            p["/Contents"] = b.newStream(Data(c.utf8)); p["/Resources"] = list
            _ = qpdf_add_page(b.q, b.q, b.makeIndirect(p).handle, 0)
        }
        try b.check()
        return try QPDFDocument(data: b.write())
    }

    @Test func otherPagesDontKeepThePicture() throws {
        let doc = try sharing(["q 100 0 0 100 100 100 cm /I1 Do Q /X1 Do", "/X2 Do /Damaged (never closed"]) { d in
            let list = d.newDictionary(["/I1": try picture(d), "/X1": try form(d, "BT /F1 12 Tf 100 200 Td (SECRETNAME) Tj ET", ["/Resources": "<< \(font) >>"])])
            let all = d.makeIndirect(d.newDictionary(["/XObject": list]))
            // A drawing of the second page has the same list again.
            let x = try form(d, "0 0 5 5 re f"); x["/Resources"] = all
            list["/X2"] = x
            return all
        }
        #expect(try places(doc, "SECRET").count == 2)
        #expect(try redact(doc).outcome == .edited)
        #expect(try places(doc, "SECRET").isEmpty)
        // What the other page shows stays.
        #expect(try PageContent(document: reopened(doc), page: 1).paths.count == 1)
    }
    @Test func theListAboveThePagesGoes() throws {
        let doc = try sharing(["q 100 0 0 100 100 100 cm /I1 Do Q", "q 9 0 0 9 0 0 cm /I2 Do Q"]) { d in d.newDictionary(["/XObject": d.newDictionary(["/I1": try picture(d), "/I2": d.copyForeign(try picture(QPDFDocument()))])]) }
        doc.root["/Pages"]?["/Resources"] = doc.page(0)["/Resources"]
        for p in 0..<2 { doc.page(p)["/Resources"] = nil }
        try redact(doc)
        let left = try places(doc, "SECRETPIXELS")
        #expect(left.count == 1 && left[0].contains("/Kids[1]") && left[0].hasSuffix("/I2"))
        #expect(try PageContent(document: reopened(doc), page: 1).images.count == 1)
    }
    @Test func namesBorrowedFromThePageStillWork() throws {
        let doc = try sharing(["/X1 Do", "/X1 Do BT /T3 12 Tf 50 50 Td (a) Tj ET"]) { d in
            let letter = try d.parse("<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1 1] /FontMatrix [1 0 0 1 0 0] /FirstChar 97 /LastChar 97 /Widths [1] /Encoding << /Differences [97 /a] >> /CharProcs << >> >>")
            letter["/CharProcs"]?["/a"] = d.makeIndirect(d.newStream(Data("1 0 d0 q 1 0 0 1 0 0 cm /I2 Do Q".utf8)))
            return d.newDictionary(["/Font": d.newDictionary(["/T3": d.makeIndirect(letter)]), "/XObject": d.newDictionary(["/X1": try form(d, "/X2 Do"), "/X2": try form(d, "q 9 0 0 9 0 0 cm /I1 Do Q"), "/I1": try picture(d), "/I2": try picture(d), "/I3": try picture(d)])])
        }
        try DocumentRedaction.separatePages(doc)
        let out = try reopened(doc)
        #expect(out.page(0)["/Resources"]?["/XObject"]?.keys.sorted() == ["/I1", "/X1", "/X2"])
        #expect(out.page(1)["/Resources"]?["/XObject"]?.keys.sorted() == ["/I1", "/I2", "/X1", "/X2"])
        #expect(try PageContent(document: out, page: 0).images.count == 1)
    }
    @Test func masksThatShowSomethingInTheBox() throws {
        func page(_ mask: String, _ resources: @escaping (QPDFDocument) throws -> PDFObject) throws -> QPDFDocument {
            try onePage("q /G1 gs 0 g 100 100 100 100 re f Q BT /F1 12 Tf 100 100 Td (hello) Tj ET") { d, page in
                let g = try form(d, mask, ["/Group": "<< /S /Transparency /CS /DeviceGray >>"]); g["/Resources"] = try resources(d)
                let gs = try d.parse("<< /SMask << /S /Luminosity >> >>"); gs["/SMask"]?["/G"] = g
                page["/Resources"]?["/ExtGState"] = d.newDictionary(["/G1": gs])
            }
        }
        for (mask, what) in [("q 100 0 0 100 100 100 cm BI /W 12 /H 1 /BPC 8 /CS /G ID SECRETPIXELS EI Q", ""), ("q 100 0 0 100 100 100 cm /I Do Q", "I"), ("/X Do", "X"), ("1 g 100 100 m 150 200 l 200 100 l f", "")] {
            let doc = try page(mask) { d in
                d.newDictionary(["/XObject": what == "I" ? d.newDictionary(["/I": try picture(d)]) : what == "X" ? d.newDictionary(["/X": try form(d, "BT /F1 12 Tf 100 100 Td (SECRETPIXELS) Tj ET", ["/Resources": "<< \(font) >>"])]) : d.newDictionary()])
            }
            #expect(try redact(doc).outcome == .needsPicture, "\(mask)")
            #expect(try places(doc, "SECRET").isEmpty)
        }
        // A soft shadow somewhere else, or a plain area behind everything, is no reason to give up the text.
        for mask in ["1 g 0 0 612 792 re f", "1 g 0 600 m 50 700 l 90 600 l f"] { #expect(try redact(try page(mask) { $0.newDictionary() }).outcome == .edited, "\(mask)") }
    }
    @Test func patternsAreNeverKeptUnderABox() throws {
        for (content, cell) in [("/Pattern cs /P1 scn 100 100 100 100 re f", "BI /W 12 /H 1 /BPC 8 /CS /G ID SECRETPIXELS EI"), ("/Pattern CS /P1 SCN 0 g 20 w 100 150 m 200 150 l S", "0 0 m 9 9 l S % SECRET"),
                                ("/Pattern cs /P1 scn q 100 0 0 100 100 100 cm BI /W 8 /H 1 /IM true ID a EI Q", "BI /W 12 /H 1 /BPC 8 /CS /G ID SECRETPIXELS EI"), ("/Pattern cs /P1 scn BT /F1 40 Tf 100 120 Td (Wide) Tj ET", "BI /W 12 /H 1 /BPC 8 /CS /G ID SECRETPIXELS EI")] {
            let doc = try onePage(content) { d, page in
                let p = d.newStream(Data(cell.utf8))
                for (k, v) in ["/PatternType": "1", "/PaintType": "1", "/TilingType": "1", "/BBox": "[0 0 100 100]", "/XStep": "100", "/YStep": "100", "/Resources": "<< >>"] { p[k] = try d.parse(v) }
                page["/Resources"]?["/Pattern"] = d.newDictionary(["/P1": d.makeIndirect(p)])
            }
            #expect(try redact(doc).outcome == .needsPicture, "\(content)")
            #expect(try places(doc, "SECRET").isEmpty)
        }
        // Once a plain color follows, the pattern no longer counts.
        let plain = try onePage("/Pattern cs /P1 scn 0 g 100 100 50 50 re f")
        #expect(try redact(plain).outcome == .edited)
    }
    @Test func drawingsThatCantBeReadAreNotTrusted() throws {
        let doc = try onePage("/X1 Do BT /F1 12 Tf 100 100 Td (hello) Tj ET") { d, page in
            let f = try form(d, "BT /F1 12 Tf 100 130 Td (SECRETNAME) Tj ET", ["/Filter": "/NoSuchFilter"])
            page["/Resources"]?["/XObject"] = d.newDictionary(["/X1": f])
        }
        #expect(try redact(doc).outcome == .needsPicture)
    }
    @Test func wordsKeptBesideShapesAndTinyText() throws {
        // Letters turned into shapes often carry what they say.
        let shapes = try onePage("/Span << /ActualText (SECRETNAME) >> BDC 100 100 m 150 200 l 200 100 l f EMC /Span << /ActualText (Elsewhere) >> BDC 100 500 m 150 600 l 200 500 l f EMC")
        #expect(try redact(shapes).outcome == .edited)
        #expect(try places(shapes, "SECRET").isEmpty && places(shapes, "Elsewhere").count == 1)
        for size in ["0", "0.0001"] {
            let tiny = try onePage("BT /F1 \(size) Tf 100 120 Td (SECRETNAME) Tj ET BT /F1 \(size) Tf 100 600 Td (Elsewhere) Tj ET")
            try redact(tiny)
            #expect(try places(tiny, "SECRET").isEmpty && places(tiny, "Elsewhere").count == 1, "\(size)")
        }
    }
    @Test func aSignatureUnderTheBoxGoesWhole() throws {
        let doc = try onePage("") { d, page in page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Sig /T (s) /Rect [100 100 200 120] >>"))]) }
        let value = doc.makeIndirect(try doc.parse("<< /Type /Sig /Name (SECRETNAME) >>"))
        doc.page(0)["/Annots"]?[0]["/V"] = value
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray(doc.page(0)["/Annots"]?.array ?? [])])
        doc.root["/Perms"] = doc.newDictionary(["/DocMDP": value])
        try redact(doc)
        #expect(try places(doc, "SECRET").isEmpty)
    }
    @Test func theTopOfLettersCounts() throws {
        let doc = try onePage("BT /F1 40 Tf 100 100 Td (SECRET) Tj ET")
        try redact(doc, ContentRect(left: 90, bottom: 122, right: 400, top: 140))
        #expect(try places(doc, "SECRET").isEmpty)
        // A box over the line above leaves this one alone.
        let next = try onePage("BT /F1 12 Tf 100 112 Td (Above) Tj 0 -13 Td (Below) Tj ET")
        try redact(next, ContentRect(left: 90, bottom: 109, right: 400, top: 122))
        #expect(try lineTexts(reopened(next)) == ["Below"])
    }
    @Test func theReadingOrderDoesntKeepNotes() throws {
        let doc = try onePage("BT /F1 12 Tf 100 100 Td (Contact) Tj ET") { d, page in
            page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Type /Annot /Subtype /Link /Rect [95 95 200 115] /A << /S /URI /URI (mailto:SECRET@x.test) >> >>")), d.makeIndirect(try d.parse("<< /Subtype /Text /Rect [95 95 200 115] /Contents (SECRET note) >>")),
                                          d.makeIndirect(try d.parse("<< /Subtype /Text /Rect [500 500 520 520] /Contents (Contact them) >>"))])
            page["/Hold"] = d.newArray(page["/Annots"]?.array ?? [])
        }
        let tree = doc.makeIndirect(try doc.parse("<< /Type /StructTreeRoot /K << /S /Link /K [] >> >>"))
        for a in doc.page(0)["/Hold"]?.array ?? [] { let r = try doc.parse("<< /Type /OBJR >>"); r["/Obj"] = a; tree["/K"]?["/K"]?.append(r) }
        doc.page(0)["/Hold"] = nil; doc.root["/StructTreeRoot"] = tree
        try redact(doc)
        #expect(try places(doc, "SECRET").isEmpty && places(doc, "Contact them").isEmpty)
        #expect(try reopened(doc).page(0)["/Annots"] == nil)
    }
    @Test func describedPicturesAndTheirOldDrawings() throws {
        let doc = try onePage("/Figure << /MCID 0 >> BDC q 100 0 0 100 100 100 cm /I1 Do Q EMC") { d, page in page["/Resources"]?["/XObject"] = d.newDictionary(["/I1": try picture(d)]) }
        let e = doc.makeIndirect(try doc.parse("<< /S /Figure /Alt (Photo of SECRET person) /A << /O /Table /Summary (SECRET rows) >> /K [<< /Type /MCR /MCID 0 >> << /Type /OBJR >>] >>"))
        e["/K"]?[0]["/Pg"] = doc.page(0); e["/K"]?[1]["/Obj"] = doc.page(0)["/Resources"]?["/XObject"]?["/I1"]
        let lost = doc.makeIndirect(try doc.parse("<< /S /P /ActualText (SECRET words) >>"))
        doc.root["/StructTreeRoot"] = doc.makeIndirect(doc.newDictionary(["/K": e, "/ParentTree": doc.newDictionary(["/Nums": doc.newArray([doc.newInt(0), doc.newArray([e, lost])])])]))
        #expect(try redact(doc).counts.descriptions == 3)
        #expect(try places(doc, "SECRET").isEmpty)
    }
    @Test func descriptionsOfOtherPagesStay() throws {
        let doc = try sharing(["BT /F1 12 Tf 100 100 Td (Hello) Tj ET", ""]) { try $0.parse("<< \(font) >>") }
        let e = doc.makeIndirect(try doc.parse("<< /S /Figure /Alt (A tree) /K 0 >>")); e["/Pg"] = doc.page(1)
        doc.root["/StructTreeRoot"] = doc.makeIndirect(doc.newDictionary(["/K": e]))
        try redact(doc)
        #expect(try places(doc, "A tree").count == 1)
    }
    @Test func valuesUnderTheBoxAreRemembered() throws {
        let doc = try onePage("BT /F1 12 Tf 300 600 Td (SSN) Tj ET") { d, page in
            page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Tx /T (ssn) /V (SECRET 6789) /Rect [100 100 200 120] >>")), d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Tx /T (copy) /F 2 /V (SECRET 6789) /Rect [0 0 0 0] >>"))])
        }
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray(doc.page(0)["/Annots"]?.array ?? [])])
        doc.setInfo("Title", "Form of SECRET 6789")
        let n = try redact(doc).counts
        #expect(n.fields == 1 && n.properties == 1)
        #expect(try places(doc, "SECRET").isEmpty)
    }
    @Test func valuesOfAGroupGoToo() throws {
        let doc = try onePage("") { d, page in page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Widget /T (kid) /Rect [100 100 200 120] >>"))]) }
        let group = doc.makeIndirect(try doc.parse("<< /T (group) /FT /Tx /V (SECRETNAME) /Kids [] >>")), kid = try #require(doc.page(0)["/Annots"]?[0])
        group["/Kids"]?.append(kid); kid["/Parent"] = group
        group["/Kids"]?.append(doc.makeIndirect(try doc.parse("<< /T (other) >>")))
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray([group])])
        try redact(doc)
        #expect(try places(doc, "SECRET").isEmpty)
    }
    @Test func everyPlaceThatCanQuote() throws {
        let doc = try onePage("BT /F1 12 Tf 100 100 Td (SECRETNAME) Tj ET") { d, page in
            page["/Annots"] = d.newArray()
            for s in ["/Subtype /Widget /FT /Ch /T (pick) /V [(SECRETNAME) (b)]", "/Subtype /Widget /FT /Ch /T (menu) /V (b) /Opt [[(1) (SECRETNAME)] (b)]", "/Subtype /Widget /FT /Tx /T (SECRETNAME) /TU (SECRETNAME) /V (kept)", "/Subtype /Text /T (SECRETNAME) /Contents (hi)",
                      "/Subtype /Link /A << /S /Launch /F << /F (SECRETNAME.doc) >> >>", "/Subtype /Link /A << /S /GoTo /D (SECRETNAME) >>", "/Subtype /Link /A << /S /URI /URI (https://x.test/other) >>"] {
                page["/Annots"]?.append(d.makeIndirect(try d.parse("<< \(s) /Rect [10 10 20 20] >>")))
            }
            let rich = d.makeIndirect(try d.parse("<< /Subtype /FreeText /Rect [10 70 20 80] >>")); rich["/RC"] = d.newStream(Data("<body>SECRET<b>NAME</b> SECRETNAME</body>".utf8)); page["/Annots"]?.append(rich)
            let stamp = d.makeIndirect(try d.parse("<< /Subtype /Stamp /Rect [10 70 20 80] /AP << >> >>")); stamp["/AP"]?["/N"] = try form(d, "BT /F1 12 Tf (SECRETNAME) Tj ET"); page["/Annots"]?.append(stamp)
        }
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray((doc.page(0)["/Annots"]?.array ?? []).filter { $0["/FT"] != nil })])
        doc.root["/AcroForm"]?["/XFA"] = doc.newArray([doc.newString("datasets"), doc.newStream(Data("<x>SECRETNAME</x>".utf8))])
        doc.root["/Names"] = try doc.parse("<< /JavaScript << /Names [(a) << /S /JavaScript /JS (var a='SECRETNAME') >> (b) << /S /JavaScript /JS (var b) >>] >> /Dests << /Kids [<< /Limits [(SECRETNAME) (a)] /Names [(SECRETNAME) [null /Fit] (a) [null /Fit]] >>] >> >>")
        doc.root["/Dests"] = try doc.parse("<< /SECRETNAME [null /Fit] >>")
        doc.root["/OpenAction"] = try doc.parse("<< /S /JavaScript /JS (app.alert\\('SECRETNAME'\\)) >>")
        doc.root["/OCProperties"] = try doc.parse("<< /OCGs [<< /Type /OCG /Name (SECRETNAME draft) >>] /D << >> >>")
        doc.root["/PageLabels"] = try doc.parse("<< /Nums [0 << /P (SECRETNAME-) /S /D >>] >>")
        try redact(doc)
        #expect(try places(doc, "SECRET") == [])
        let out = try reopened(doc)
        #expect(out.root["/Names"]?["/JavaScript"]?["/Names"]?.count == 2 && out.root["/Names"]?["/Dests"]?["/Names"]?.count == 2)
        // A field whose name or choices repeat it only loses those.
        let filled = PDFForm(out)
        #expect(filled.fields.map(\.value) == ["b", "kept"] && filled.fields.first?.kind == .choice(["b"]))
        #expect(out.page(0)["/Annots"]?.array?.compactMap { $0["/A"]?["/URI"]?.string } == ["https://x.test/other"])
    }
    @Test func deletedPagesAndOldVersions() throws {
        let doc = try sharing(["BT /F1 12 Tf 100 100 Td (SECRETNAME) Tj ET", "BT /F1 12 Tf 100 100 Td (Other) Tj ET"]) { try $0.parse("<< \(font) >>") }
        // A page that was taken out of the page list, but that a link still leads to.
        let lost = doc.makeIndirect(try doc.parse("<< /Type /Page /MediaBox [0 0 612 792] >>")); lost["/Contents"] = doc.newStream(Data("(SECRETNAME) Tj".utf8))
        let link = doc.makeIndirect(try doc.parse("<< /Subtype /Link /Rect [0 0 9 9] >>")); link["/Dest"] = doc.newArray([lost, doc.newName("Fit")])
        doc.page(1)["/Annots"] = doc.newArray([link])
        doc.page(1)["/PieceInfo"] = try doc.parse("<< /App << /Private (SECRETNAME) >> >>")
        let file = try doc.write(), again = try QPDFDocument(data: file)
        #expect(try places(again, "SECRETNAME").count == 3)
        try redact(again)
        #expect(try places(again, "SECRETNAME").isEmpty && !String(decoding: again.write(), as: UTF8.self).contains("SECRETNAME"))
    }
    @Test func deletedPagesOfDamagedFiles() throws {
        // No table and no size, a page with a higher generation number, and one that doesn't say it is a page.
        let file = """
            %PDF-1.4
            1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
            2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
            3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R 5 0 R] >> endobj
            4 0 obj << /Subtype /Link /Rect [0 0 9 9] /Dest [6 2 R /Fit] >> endobj
            5 0 obj << /Subtype /Link /Rect [0 9 9 18] /Dest [7 0 R /Fit] >> endobj
            6 2 obj << /Type /Page /Note (SECRETNAME) /MediaBox [0 0 9 9] >> endobj
            7 0 obj << /Note (SECRETNAME) /MediaBox [0 0 9 9] /Contents [8 0 R] >> endobj
            8 0 obj << /Length 12 >> stream
            (SECRETNAME)
            endstream endobj
            trailer << /Root 1 0 R >>
            %%EOF
            """
        let doc = try QPDFDocument(data: Data(file.utf8))
        #expect(try places(QPDFDocument(data: Data(file.utf8)), "SECRETNAME").count == 3)
        try redact(doc)
        #expect(try places(doc, "SECRETNAME").isEmpty)
        #expect(try reopened(doc).page(0)["/Annots"]?.count == 2)
    }
    @Test func tellsAboutAttachments() throws {
        #expect(DocumentRedaction.hasAttachments(try onePage("")) == false)
        for s in ["<< /Subtype /FileAttachment /Rect [0 0 9 9] /FS << /F (a.txt) >> >>", "<< /Subtype /Text /Rect [0 0 9 9] /AF [<< /F (a.txt) >>] >>"] {
            #expect(DocumentRedaction.hasAttachments(try onePage("") { d, page in page["/Annots"] = d.newArray([try d.parse(s)]) }))
        }
        let doc = try onePage("")
        doc.root["/AF"] = try doc.parse("[<< /F (a.txt) >>]")
        #expect(DocumentRedaction.hasAttachments(doc))
    }
    @Test func findsWhatNoPageShows() throws {
        let doc = try onePage("")
        let list = doc.makeIndirect(try doc.parse("<< /T (hidden) /TU (Mail of tip@x.test) /FT /Ch /V [(jane@x.test) (b)] >>"))
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray([list])])
        doc.root["/StructTreeRoot"] = try doc.parse("<< /K << /S /Figure /Alt (Photo of alt@x.test) >> >>")
        doc.root["/Metadata"] = doc.newStream(Data("""
            <?xpacket begin=""?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF><rdf:Description rdf:about="uuid:1" xmp:CreateDate="2024-01-02" pdf:Producer="Maker &amp; Co">
            <dc:creator><rdf:Seq><rdf:li>meta@x.test</rdf:li></rdf:Seq></dc:creator><xmp:ModifyDate>2024-05-06</xmp:ModifyDate><dc:date><rdf:Seq><rdf:li>2023-01-01</rdf:li></rdf:Seq></dc:date><xmpMM:DocumentID>uuid:77</xmpMM:DocumentID></rdf:Description></rdf:RDF></x:xmpmeta>
            """.utf8))
        let texts = DocumentRedaction.hiddenTexts(doc)
        for s in ["jane@x.test", "Mail of tip@x.test", "Photo of alt@x.test", "meta@x.test", "Maker & Co"] { #expect(texts.contains(s), "\(s)") }
        // Dates and numbers that programs write don't count as private details.
        #expect(!texts.contains { $0.contains("202") || $0.contains("uuid") })
        _ = DocumentRedaction.document(doc, pages: [], removed: RemovedText([], exact: ["jane@x.test", "tip@x.test", "alt@x.test"]))
        #expect(try places(doc, "@x.test").isEmpty)
    }
    @Test func onlyWholeWordsCountAsQuotes() {
        let form = RemovedText(["Full name: John Smith"])
        for s in ["Name", "Full", "Full name", "John", "me: jo", "Johnson", "Names of all"] { #expect(!form.isQuoted(in: s), "\(s)") }
        for s in ["John Smith", "JOHN SMITH", "Letter to John Smith, 2024", "john-smith.pdf", "Smith", "johnsmith@x.test"] { #expect(form.isQuoted(in: s), "\(s)") }
        let line = RemovedText(["Account of Maria López, INV4471902, maria@x.test, at the old mill"])
        for s in ["Maria Lopez", "Invoice 4471902", "inv4471902", "maria@x.test"] { #expect(line.isQuoted(in: s), "\(s)") }
        for s in ["The account", "the old man", "x.test", "at the"] { #expect(!line.isQuoted(in: s), "\(s)") }
        let mail = RemovedText(["Mail: jane.doe@example.com"])
        #expect(mail.isQuoted(in: "https://x.test/jane-doe") && mail.isQuoted(in: "To jane.doe@example.com") && !mail.isQuoted(in: "info@example.com") && !mail.isQuoted(in: "example.com"))
        #expect(RemovedText(["氏名：山田太郎"]).isQuoted(in: "山田太郎様の書類") && !RemovedText(["氏名：山田太郎"]).isQuoted(in: "氏名"))
        #expect(RemovedText([], exact: ["Al\nBo"]).isQuoted(in: "Bo and Cy"))
        #expect(RemovedText([], exact: ["Al"]).isQuoted(in: "Ask Al") && !RemovedText([], exact: ["Al"]).isQuoted(in: "Also") && !RemovedText(["Al"]).isQuoted(in: "Ask Al"))
    }
    @Test func aRepeatedLabelDoesntCostAField() throws {
        let doc = try onePage("BT /F1 12 Tf 100 100 Td (Full name: John Smith) Tj ET") { d, page in
            page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Tx /T (x) /TU (Name) /V (Someone else) /Rect [10 10 20 20] >>")), d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Tx /T (y) /TU (Not John Smith) /V (Kept) /Rect [30 10 40 20] >>"))])
        }
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray(doc.page(0)["/Annots"]?.array ?? [])])
        #expect(try redact(doc).counts.fields == 0)
        let fields = PDFForm(try reopened(doc)).fields
        #expect(fields.map(\.value) == ["Someone else", "Kept"] && fields.map(\.title) == ["Name", nil])
    }
}

@Suite struct DamagedNumberTests {
    /// The app opens files on several threads at once.
    @Test func manyDocumentsAtOnce() async throws {
        let file = try onePage("BT /F1 12 Tf 10 10 Td (a) Tj ET").write()
        let pages = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<200 { group.addTask { try QPDFDocument(data: QPDFDocument(data: file).write()).pageCount } }
            return try await group.reduce(0, +)
        }
        #expect(pages == 200)
    }
    @Test func hugeNumbersDontCrash() throws {
        let doc = try onePage("1e30 Tr 99999999999999999999999.0 Tr BT /F1 12 Tf 10 10 Td (a) Tj ET BI /W 99999999999999999999.0 /H 0.00000000000001 /BPC 8 /CS /G ID x EI")
        #expect(try PageContent(document: doc, page: 0).glyphs.count == 1)
        #expect(try doc.parse("99999999999999999999999.0").int == nil && doc.parse("-7.9").int == -7 && doc.parse("3").int == 3)
        #expect(Double.nan.whole == nil && Double.infinity.whole == nil)
    }
    @Test func shortAndOversizedSignatures() throws {
        for (range, contents, count) in [("0 10 20 10", "3084010203", 1), ("0 10 20 10", "308400000000", 1), ("0 10 99999999999999999999999.0 10", "3000", 0)] {
            let doc = try onePage("") { d, page in
                page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Sig /T (s) /Rect [0 0 0 0] /V << /Type /Sig /ByteRange [\(range)] /Contents <\(contents)> >> >>"))])
            }
            doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray(doc.page(0)["/Annots"]?.array ?? [])])
            let data = try doc.write()
            #expect(StoredSignature.all(in: try QPDFDocument(data: data), file: data).count == count)
        }
    }
}

/// What may and may not change after a file was signed.
@Suite struct VisibleChangeTests {
    func signed() throws -> Data {
        let doc = try onePage("BT /F1 12 Tf 100 100 Td (Pay 100) Tj ET /OC /L BDC BT /F1 12 Tf 100 200 Td (Pay 900000) Tj ET EMC") { d, page in
            page["/Resources"]?["/Properties"] = d.newDictionary(["/L": d.makeIndirect(try d.parse("<< /Type /OCG /Name (l) >>"))])
            page["/Annots"] = d.newArray([d.makeIndirect(try d.parse("<< /Subtype /Link /Rect [0 0 10 10] /A << /S /URI /URI (https://good.test) >> >>")), d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Tx /T (name) /Rect [10 300 90 320] >>")),
                                          d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Sig /T (box) /Rect [10 400 90 420] >>"))])
        }
        let toSelf = doc.makeIndirect(try doc.parse("<< /Subtype /Link /Rect [0 20 10 30] >>")); toSelf["/Dest"] = doc.newArray([doc.page(0), doc.newName("Fit")])
        doc.page(0)["/Annots"]?.append(toSelf)
        let layer = try #require(doc.page(0)["/Resources"]?["/Properties"]?["/L"])
        doc.root["/OCProperties"] = doc.newDictionary(["/OCGs": doc.newArray([layer]), "/D": doc.newDictionary(["/OFF": doc.newArray([layer])])])
        doc.root["/AcroForm"] = doc.newDictionary(["/Fields": doc.newArray((doc.page(0)["/Annots"]?.array ?? []).filter { $0["/FT"] != nil })])
        return try doc.write()
    }
    func change(_ edit: (QPDFDocument) throws -> Void) throws -> VisibleChange? {
        let file = try signed(), doc = try QPDFDocument(data: file)
        try edit(doc)
        return .between(try QPDFDocument(data: file), try QPDFDocument(data: doc.write()))
    }
    func look(_ d: QPDFDocument) throws -> PDFObject {
        let f = d.newStream(Data("1 g 0 0 612 792 re f".utf8)); f["/BBox"] = try d.parse("[0 0 612 792]")
        return d.newDictionary(["/N": d.makeIndirect(f)])
    }
    @Test func seesWhatPeopleWouldSee() throws {
        #expect(try change { _ in } == nil)
        #expect(try change { $0.root["/OCProperties"]?["/D"]?["/OFF"] = $0.newArray() } == .layers)
        #expect(try change { $0.page(0)["/Annots"]?[0]["/A"]?["/URI"] = $0.newString("https://evil.test") } == .pages([0]))
        #expect(try change { d in
            let w = d.makeIndirect(try d.parse("<< /Subtype /Widget /FT /Sig /T (s2) /F 4 /Rect [90 90 300 120] >>")); w["/AP"] = try look(d)
            d.page(0)["/Annots"]?.append(w); d.root["/AcroForm"]?["/Fields"]?.append(w)
        } == .signature(page: 0))
        #expect(try change { $0.page(0)["/Annots"]?[2]["/AP"] = try look($0) } == .signature(page: 0))
        #expect(try change { $0.page(0)["/Annots"]?[1]["/AP"] = try look($0) } == .fieldLooks(page: 0))
        #expect(try change { $0.page(0)["/Annots"]?[1]["/V"] = $0.newString("Ann") } == .values)
        #expect(try change { $0.page(0)["/Annots"]?[1]["/V"] = $0.newString("Ann"); $0.page(0)["/Annots"]?[1]["/Rect"] = $0.newArray(numbers: [0, 0, 612, 792]) } == .pages([0]))
        #expect(try change { $0.page(0)["/Annots"]?.append(try $0.parse("<< /Subtype /Widget /FT /Tx /T (new) /Rect [90 90 300 120] >>")) } == .pages([0]))
        #expect(try change { $0.page(0)["/Annots"]?.remove(at: 1) } == .pages([0]))
        #expect(try change { $0.root["/OpenAction"] = try $0.parse("<< /S /JavaScript /JS (x) >>") } == .scripts)
        // Our own later signatures have no box.
        let file = try signed()
        var slot = try SignatureSlot(original: file, document: QPDFDocument(data: file), name: "", reason: "", room: 100)
        try slot.insert(Data([0x30, 0x03, 1, 2, 3]))
        #expect(VisibleChange.between(try QPDFDocument(data: file), try QPDFDocument(data: slot.file)) == nil)
    }
}
