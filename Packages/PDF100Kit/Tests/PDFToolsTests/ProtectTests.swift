import Foundation
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

@Suite struct ProtectTests {
    typealias F = ScanFixture
    private func sample(_ name: String = "Contract", _ change: (QPDFDocument) throws -> Void = { _ in }) throws -> InputFile {
        let d = try F.document([F.letter])
        try change(d)
        return try F.save(d, name: name)
    }

    // MARK: Passwords

    @Test(arguments: ["secret", "Grüße 漢字", "with space"]) func locksAndUnlocks(_ password: String) async throws {
        let file = try sample()
        let made: ToolResult
        do { made = try await F.run("encrypt", [file], ["password": .string(password)]) } catch let e as ToolError {
            // A system that can't open such a password again must refuse it. Plain ones always work.
            #expect(e.title == "This password can't be used" && !password.allSatisfy(\.isASCII)); return
        }
        let locked = try #require(made.files.first)
        #expect(locked.lastPathComponent == "Contract locked.pdf")
        #expect(throws: QPDFError.self) { _ = try QPDFDocument(url: locked) }
        let reader = try #require(PDFDocument(url: locked))
        #expect(reader.isLocked && !reader.unlock(withPassword: "wrong") && reader.unlock(withPassword: password))
        let open = try QPDFDocument(url: locked, password: password.precomposedStringWithCompatibilityMapping)
        #expect(open.trailer["/Encrypt"]?["/V"]?.int == 5 && open.trailer["/Encrypt"]?["/R"]?.int == 6)
        #expect(open.permissions == PDFPermissions())

        #expect(await F.title { _ = try await F.run("unlock", [InputFile(url: locked)], ["password": .string("wrong")]) } == "That password isn't right")
        #expect(await F.title { _ = try await F.run("unlock", [InputFile(url: locked)]) } == "Enter the password")
        let out = try await F.run("unlock", [InputFile(url: locked)], ["password": .string(password)])
        #expect(try !QPDFDocument(url: #require(out.files.first)).isEncrypted)
        #expect(try F.words(#require(out.files.first)).contains("Lease agreement"))
        // The password the app already asked for works too.
        #expect(try await F.run("unlock", [InputFile(url: locked, password: password)]).message == "The password is gone.")
    }

    @Test func emptyAndMissingPasswords() async throws {
        let file = try sample()
        #expect(await F.title { _ = try await F.run("encrypt", [file], ["password": .string("  ")]) } == "Enter a password")
        #expect(await F.title { _ = try await F.run("permissions", [file]) } == "Enter a password")
        let same = try await F.run("unlock", [file], ["password": .string("x")])
        #expect(same.message == "There was no password to remove." && same.notes.count == 1)
        #expect(try Data(contentsOf: same.files[0]) == Data(contentsOf: file.url))
        #expect(Set((0..<20).map { _ in PasswordRunner.random() }).count == 20)
    }

    @Test func addingAPasswordKeepsLimits() async throws {
        let limited = try await F.run("permissions", [sample()], ["password": .string("owner")]).files[0]
        let wanted = try QPDFDocument(url: limited).permissions
        let locked = try await F.run("encrypt", [InputFile(url: limited)], ["password": .string("open")])
        #expect(try QPDFDocument(url: locked.files[0], password: "open").permissions == wanted && !wanted.copy)
        #expect(locked.notes.contains { $0.contains("They stay") }, "\(locked.notes)")
        // Its owner may lift them, and hears about it.
        let own = try await F.run("encrypt", [InputFile(url: limited, password: "owner")], ["password": .string("open")])
        #expect(try QPDFDocument(url: own.files[0], password: "open").permissions == PDFPermissions() && own.notes.contains { $0.contains("as its owner") }, "\(own.notes)")
    }

    @Test func limitsWhatTheFileAllows() async throws {
        let file = try sample()
        let out = try await F.run("permissions", [file], ["password": .string("owner"), "annotate": .bool(true)])
        let limited = try #require(out.files.first)
        #expect(out.notes.isEmpty && out.tips.contains { $0.hasPrefix("Most apps respect these limits") }, "\(out.notes)")
        let d = try QPDFDocument(url: limited)
        #expect(d.isEncrypted && d.permissions == PDFPermissions(print: true, copy: false, modify: false, annotate: true, fillForms: true, assemble: false), "\(d.permissions)")
        // Changing or removing the limits takes the owner password.
        let again = InputFile(url: limited)
        #expect(await F.title { _ = try await F.run("permissions", [again], ["password": .string("other")]) } == "This PDF already has limits")
        #expect(await F.title { _ = try await F.run("unlock", [again], ["password": .string("other")]) } == "That password isn't right")
        #expect(await F.title { _ = try await F.run("unlock", [again]) } == "Enter the owner password")
        let changed = try await F.run("permissions", [again], ["password": .string("owner"), "copy": .bool(true)])
        #expect(try QPDFDocument(url: changed.files[0]).permissions.copy)
        #expect(try !QPDFDocument(url: await F.run("unlock", [again], ["password": .string("owner")]).files[0]).isEncrypted)
        // A file that needs a password to open keeps it.
        let locked = try await F.run("encrypt", [file], ["password": .string("open")]).files[0]
        let both = try await F.run("permissions", [InputFile(url: locked, password: "open")], ["password": .string("owner")]).files[0]
        #expect(throws: QPDFError.self) { _ = try QPDFDocument(url: both) }
        #expect(try !QPDFDocument(url: both, password: "open").permissions.copy)
        #expect(await F.title { _ = try await F.run("permissions", [InputFile(url: locked, password: "open")], ["password": .string("open")]) } == "Choose a different password")
    }

    // MARK: Hidden data

    /// A small JPEG with a color profile, an Adobe marker, a comment and Exif data with a GPS directory.
    private func photo() throws -> Data {
        var jpeg = [UInt8](try ImageCodec.encode(Fixture.image(), as: .jpg))
        func segment(_ marker: UInt8, _ body: [UInt8]) -> [UInt8] { [0xFF, marker, UInt8((body.count + 2) >> 8), UInt8((body.count + 2) & 255)] + body }
        let tiff: [UInt8] = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x88, 0x25, 0, 4, 0, 0, 0, 1, 0, 0, 0, 26, 0, 0, 0, 0, 0, 0]
        let extra = segment(0xE1, Array("Exif\0\0".utf8) + tiff) + segment(0xE2, Array("ICC_PROFILE\0".utf8) + [1, 1, 9, 9]) + segment(0xED, Array("Photoshop 3.0\0secret-iptc".utf8))
            + segment(0xEE, Array("Adobe".utf8) + [0, 100, 0, 0, 0, 0, 1]) + segment(0xFE, Array("secret-comment".utf8))
        jpeg.insert(contentsOf: extra, at: 2)
        return Data(jpeg) + Data("secret-trailer".utf8)
    }

    @Test func photosLoseTheirNotesButNotTheirColors() throws {
        let data = try photo()
        let clean = try #require(JPEGFile.withoutHiddenData(data))
        #expect(clean.hadLocation && clean.hadCameraDetails)
        for s in ["secret", "Exif", "Photoshop"] { #expect(clean.data.range(of: Data(s.utf8)) == nil, "\(s)") }
        for s in ["ICC_PROFILE", "Adobe"] { #expect(clean.data.range(of: Data(s.utf8)) != nil, "\(s)") }
        let header = try #require(JPEGFile.header(clean.data))
        #expect(header.width == 400 && header.height == 300)
        #expect(JPEGFile.withoutHiddenData(clean.data) == nil)
        #expect(JPEGFile.withoutHiddenData(Data("not a photo".utf8)) == nil)
        let cut = data.prefix(300)
        #expect(JPEGFile.withoutHiddenData(cut).map { $0.data.count <= 300 } ?? true)
    }

    @Test func removesEverythingHidden() async throws {
        let first = try sample { d in
            d.setInfo("Author", "secret-author"); d.setInfo("CreationDate", "D:20240102030405Z")
            d.trailer["/ID"] = try d.parse("[<11111111111111111111111111111111> <22222222222222222222222222222222>]")
            func xmp(_ s: String) -> PDFObject { let x = d.newStream(Data("<x>\(s) pdfaid:part=\"2\"</x>".utf8)); x["/Type"] = d.newName("/Metadata"); return x }
            d.root["/Metadata"] = xmp("secret-xmp")
            d.root["/PieceInfo"] = try d.parse("<< /SearchIndex << /Private (secret-index) >> >>")
            d.root["/OpenAction"] = try d.parse("<< /S /JavaScript /JS (secret-script) >>")
            d.root["/Names"] = try d.parse("<< /JavaScript << /Names [(a) << /S /JavaScript /JS (secret-named) >>] >> >>")
            let page = d.page(0)
            page["/LastModified"] = d.newString("D:20240101"); page["/Metadata"] = xmp("secret-page"); page["/Thumb"] = d.newStream(Data("secret-thumb".utf8))
            page["/AA"] = try d.parse("<< /O << /S /JavaScript /JS (secret-open) >> >>")
            page["/Annots"] = try d.parse("[<< /Type /Annot /Subtype /Text /Rect [10 10 30 30] /Contents (Please check) /T (secret-person) /M (D:20240101) /NM (secret-id) >> << /Type /Annot /Subtype /Link /Rect [1 1 2 2] /A << /S /URI /URI (https://example.com) >> >>]")
            let image = d.newStream(try photo(), filter: "/DCTDecode")
            image["/Type"] = d.newName("/XObject"); image["/Subtype"] = d.newName("/Image"); image["/Width"] = d.newInt(400); image["/Height"] = d.newInt(300)
            image["/BitsPerComponent"] = d.newInt(8); image["/ColorSpace"] = d.newName("/DeviceRGB"); image["/Metadata"] = xmp("secret-image")
            let name = d.addResource(image, category: "/XObject", prefix: "Im", toPage: 0)
            d.appendContent(Data("100 0 0 75 60 60 cm \(name) Do".utf8), toPage: page)
        }
        let note = try Fixture.folder().appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: note)
        let file = try await F.run("inspect", [first], payload: .attachments(add: [note], remove: [])).files[0]
        let out = try await F.run("scrub", [InputFile(url: file, name: "Contract")])
        let url = try #require(out.files.first)
        #expect(url.lastPathComponent == "Contract clean.pdf")
        // Look at the raw syntax of every object, with nothing compressed.
        var plain = QPDFWriteOptions(); plain.objectStreams = .disable
        let d = try QPDFDocument(url: url)
        var all = d.trailer.syntax
        for id in 1..<200 { let o = d.object(id: id); if !o.isNull { all += o.dictionary.syntax; if let s = o.streamData() ?? o.streamData(.raw) { all += String(decoding: s, as: UTF8.self) } } }
        for s in ["secret", "D:2024", "/ModDate", "/JavaScript", "/Metadata", "/PieceInfo", "/Thumb", "11111111111111111111111111111111", "/Info"] { #expect(!all.contains(s), "\(s) is still there") }
        #expect(all.contains("Please check") && all.contains("https://example.com") && all.contains("ICC_PROFILE"))
        #expect(try F.words(url).contains("Lease agreement"))
        #expect(try Inspector.attachments(InputFile(url: url)).map(\.name) == ["note.txt"])
        let rows = Dictionary(uniqueKeysWithValues: try #require(out.report.first).rows.map { ($0.label, $0.value) })
        #expect(rows["Author"] == "secret-author" && rows["Created"] == "2024-01-02" && rows["Scripts"] == "3" && rows["Places where photos were taken"] == "1", "\(rows)")
        #expect(out.notes.contains { $0.contains("attached file") } && out.notes.contains { $0.contains("PDF/A") })
        #expect(try await F.run("scrub", [InputFile(url: url)]).message == "No hidden data was found.")
    }

    @Test func signersAndChainedScriptsVanish() async throws {
        let file = try sample { d in
            d.root["/AcroForm"] = try d.parse("<< /SigFlags 3 /Fields [<< /T (a) /FT /Sig /Kids [<< /T (b) /V << /Type /Sig /Name (secret-name) /Reason (secret-reason) /Contents <00> >> >>] >> << /T (c) /FT /Tx /V (kept) >>] >>")
            d.root["/DSS"] = try d.parse("<< /Certs [(secret-certificate)] >>")
            let page = d.page(0)
            page["/Annots"] = try d.parse("[<< /Type /Annot /Subtype /Link /Rect [1 1 2 2] /A << /S /URI /URI (https://example.com) /Next [<< /S /JavaScript /JS (secret-next) >> << /S /Named /N /NextPage >>] >> >> << /Type /Annot /Subtype /Screen /Rect [1 1 2 2] /AA << /E << /S /Rendition /JS (secret-play) >> >> >>]")
        }
        let out = try await F.run("scrub", [file]), d = try QPDFDocument(url: out.files[0])
        var all = d.trailer.syntax
        for id in 1..<100 { let o = d.object(id: id); if !o.isNull { all += o.dictionary.syntax } }
        #expect(!all.contains("secret") && !all.contains("/JavaScript") && !all.contains("/SigFlags"), "\(all)")
        #expect(all.contains("kept") && all.contains("/NextPage") && all.contains("https://example.com"))
        let rows = Dictionary(uniqueKeysWithValues: try #require(out.report.first).rows.map { ($0.label, $0.value) })
        #expect(rows["Signature details"] == "2" && rows["Scripts"] == "2", "\(rows)")
    }

    @Test func earlierVersionsVanish() async throws {
        var classic = QPDFWriteOptions(); classic.objectStreams = .disable
        let file = try F.save(F.document([F.letter]), name: "Contract", classic)
        var data = try Data(contentsOf: file.url)
        let last = try #require(String(decoding: data, as: UTF8.self).components(separatedBy: "startxref").last?.split(whereSeparator: \.isWhitespace).first)
        let root = try QPDFDocument(url: file.url).root.objectID
        let object = "\n999 0 obj\n(secret-old)\nendobj\n"
        data += Data("\(object)xref\n999 1\n\(String(format: "%010d", data.count + 1)) 00000 n \ntrailer\n<< /Size 1000 /Root \(root) 0 R /Prev \(last) >>\nstartxref\n\(data.count + object.utf8.count)\n%%EOF\n".utf8)
        try data.write(to: file.url)
        let out = try await F.run("scrub", [file])
        #expect(out.report.first?.rows.contains(ReportRow("Earlier versions of the file", "1")) == true, "\(out.report)")
        #expect(try Data(contentsOf: out.files[0]).range(of: Data("secret-old".utf8)) == nil)
    }

    // MARK: File info

    @Test func infoAndXMPStayInSync() async throws {
        let old = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:pdf="http://ns.adobe.com/pdf/1.3/" pdf:Keywords="old, words"><dc:title><rdf:Alt><rdf:li xml:lang="x-default">Old &amp; dusty</rdf:li></rdf:Alt></dc:title><dc:rights>Mine</dc:rights></rdf:Description>
        <rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/"><pdfaid:part>2</pdfaid:part></rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end="w"?>
        """
        #expect(XMPPacket.read(old) == ["title": "Old & dusty", "keywords": "old, words"])
        let file = try sample { d in let x = d.newStream(Data(old.utf8)); x["/Type"] = d.newName("/Metadata"); x["/Subtype"] = d.newName("/XML"); d.root["/Metadata"] = x; d.setInfo("Author", "Before") }
        #expect(try PDFTools.FileInfo.read(file) == ["title": "Old & dusty", "keywords": "old, words", "author": "Before"])
        let out = try await F.run("metadata", [file], ["title": .string("Größe <1> & \"2\""), "keywords": .string("rent, house"), "subject": .string("漢字")])
        let result = InputFile(url: try #require(out.files.first))
        let expected = ["title": "Größe <1> & \"2\"", "keywords": "rent, house", "subject": "漢字"]
        #expect(try PDFTools.FileInfo.read(result) == expected)
        let d = try QPDFDocument(url: result.url)
        let xmp = try #require(d.root["/Metadata"]?.streamData().flatMap(XMPPacket.text))
        #expect(XMPPacket.isValid(xmp) && XMPPacket.read(xmp) == expected)
        #expect(xmp.contains("pdfaid:part") && xmp.contains("Mine") && !xmp.contains("dusty") && !xmp.contains("old, words"))
        #expect(d.info("Author") == nil && d.info("ModDate")?.hasPrefix("D:") == true)
        #expect(out.files.first?.lastPathComponent == "Contract.pdf")
        // A broken packet is replaced, and a missing one is made.
        for start in [nil, "<broken pdfaid:part=\"1\" "] as [String?] {
            let fresh = XMPPacket.updated(start, title: "T", author: "A", subject: "", keywords: "")
            #expect(XMPPacket.isValid(fresh) && XMPPacket.read(fresh) == ["title": "T", "author": "A"] && fresh.contains("pdfaid:part") == (start != nil))
        }
    }
}
