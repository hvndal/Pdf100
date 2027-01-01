import CoreGraphics
import Foundation
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

@Suite struct OptimizeTests {
    typealias F = ScanFixture

    /// A picture with soft, detailed content, like a photo.
    private func pixels(_ width: Int, _ height: Int, _ channels: Int = 3, seed: UInt32 = 1) -> Data {
        var out = Data(capacity: width * height * channels), s = seed
        for y in 0..<height { for x in 0..<width { for c in 0..<channels {
            s = s &* 1_664_525 &+ 1_013_904_223
            let wave = sin(Double(x) / 23 + Double(c)) * 60 + cos(Double(y) / 17) * 50
            out.append(UInt8(max(0, min(255, 128 + wave + Double(s >> 28)))))
        } } }
        return out
    }
    private func image(_ d: QPDFDocument, _ width: Int, _ height: Int, _ data: Data, space: String = "/DeviceRGB", filter: String? = nil) -> PDFObject {
        let o = d.newStream(data, filter: filter)
        o["/Type"] = d.newName("/XObject"); o["/Subtype"] = d.newName("/Image"); o["/Width"] = d.newInt(width); o["/Height"] = d.newInt(height)
        o["/BitsPerComponent"] = d.newInt(8); o["/ColorSpace"] = d.newName(space)
        return o
    }
    /// Pages of text, each with a large photo that has a see-through mask.
    private func album(pages: Int = 1, side: Int = 900, points: Double = 144) throws -> InputFile {
        let d = try F.document(Array(repeating: F.letter, count: pages))
        for i in 0..<pages {
            let photo = image(d, side, side, pixels(side, side, seed: UInt32(i + 1)))
            photo["/SMask"] = image(d, side, side, pixels(side, side, 1), space: "/DeviceGray")
            let name = d.addResource(photo, category: "/XObject", prefix: "Im", toPage: i)
            d.appendContent(Data("\(points) 0 0 \(points) 60 60 cm \(name) Do".utf8), toPage: d.page(i))
        }
        return try F.save(d, name: "Album")
    }
    private func size(_ u: URL) throws -> Int { try Data(contentsOf: u).count }

    // MARK: Compress

    @Test func photosGetSmallerAndKeepTheirMask() async throws {
        let file = try album()
        var last = try size(file.url)
        for (level, dots) in [("light", 400), ("balanced", 300), ("strong", 192)] {
            let out = try await F.run("compress", [file], ["level": .string(level)])
            let url = try #require(out.files.first)
            let now = try size(url)
            #expect(now < last, "\(level): \(now)")
            last = now
            let d = try QPDFDocument(url: url)
            let photo = try #require(PageSurvey(d.page(0)).pictures.first?.image)
            #expect(photo.filters == ["/DCTDecode"] && photo["/Width"]?.int == dots && photo["/SMask"]?["/Width"]?.int == dots, "\(level) \(photo.dictionary.syntax)")
            #expect(photo["/SMask"]?.streamData()?.count == dots * dots)
            #expect(try F.words(url).contains("Lease agreement"))
            #expect(out.message.hasSuffix("% smaller.") && url.lastPathComponent == "Album small.pdf")
        }
        #expect(CompressRunner.message(38_000_000, 9_000_000) == "\(Bytes.text(38_000_000)) is now \(Bytes.text(9_000_000)). That's 76% smaller.")
    }

    @Test func leavesDrawingsMasksAndPrintColorsAlone() async throws {
        let d = try F.document([F.letter])
        var flat = Data(); for y in 0..<600 { for x in 0..<600 { flat.append(contentsOf: (x / 50 + y / 50) % 2 == 0 ? [250, 250, 250] : [10, 90, 200]) } }
        let print = image(d, 300, 300, pixels(300, 300, 4), space: "/DeviceCMYK")
        let keyed = image(d, 300, 300, pixels(300, 300)); keyed["/Mask"] = try d.parse("[0 1 0 1 0 1]")
        for o in [image(d, 600, 600, flat), print, keyed] {
            let name = d.addResource(o, category: "/XObject", prefix: "Im", toPage: 0)
            d.appendContent(Data("40 0 0 40 60 60 cm \(name) Do".utf8), toPage: d.page(0))
        }
        let out = try await F.run("compress", [F.save(d)], ["level": .string("strong")])
        let result = PageSurvey(try QPDFDocument(url: #require(out.files.first)).page(0)).pictures
        #expect(result.map(\.pixelWidth) == [600, 300, 300] && !result.contains { $0.image.filters.contains("/DCTDecode") })
    }

    @Test func equalPicturesAreStoredOnce() async throws {
        let d = try F.document([F.letter, F.letter, F.letter])
        for i in 0..<3 {
            let name = d.addResource(image(d, 300, 300, pixels(300, 300)), category: "/XObject", prefix: "Im", toPage: i)
            d.appendContent(Data("200 0 0 200 60 60 cm \(name) Do".utf8), toPage: d.page(i))
        }
        try DocumentShrinker(d).tidy()
        let back = try QPDFDocument(data: d.write())
        #expect(Set((0..<3).compactMap { PageSurvey(back.page($0)).pictures.first?.image.objectID }).count == 1)
    }

    @Test func smallFilesComeBackUnchanged() async throws {
        let once = try await F.run("compress", [F.save(F.document([F.letter]))]).files[0]
        let again = try await F.run("compress", [InputFile(url: once)])
        #expect(again.message == "It was already small." && again.notes.count == 1)
        // The same file keeps its name, because it didn't get smaller.
        #expect(try Data(contentsOf: again.files[0]) == Data(contentsOf: once) && again.files[0].lastPathComponent == once.lastPathComponent)
    }

    /// A picture at 170 dots per inch that is already packed tightly. Balanced leaves it alone, Strong takes dots away.
    @Test func saysWhenAStrongerLevelHelps() async throws {
        let d = try QPDFDocument(url: album(side: 680, points: 288).url)
        try DocumentShrinker(d).tidy()
        _ = try DocumentShrinker(d).shrinkPictures(ShrinkLevel(dpi: 200, quality: 0.5)) { _ in }
        var options = QPDFWriteOptions(); options.maximumCompression = true
        let file = try F.save(d, name: "Scan", options)
        let out = try await F.run("compress", [file], ["level": .string("balanced")])
        let note = try #require(out.notes.first), copy = try Data(contentsOf: #require(out.files.first))
        #expect(out.message == "Nothing got smaller at this level, so the copy is the same as the original." && out.notes.count == 1 && note.hasPrefix("Strong would make it"), "\(out.message) \(out.notes)")
        #expect(try copy == Data(contentsOf: file.url) && out.files[0].lastPathComponent == "Scan.pdf")
        #expect(CompressRunner.message(5, 5, couldShrink: true, files: 2) == "Nothing got smaller at this level, so the copies are the same as the originals.")
        let strong = try await F.run("compress", [file], ["level": .string("strong")])
        let now = try size(#require(strong.files.first)), old = try size(file.url)
        #expect(now < old, "\(now) of \(old)")
    }

    @Test func meetsASizeLimitOrSaysWhyNot() async throws {
        let file = try album(points: 300)
        let out = try await F.run("compress", [file], ["level": .string("target"), "kilobytes": .number(150)])
        #expect(try size(#require(out.files.first)) <= 150_000)
        #expect(try F.words(out.files[0]).contains("Lease agreement") && out.notes.isEmpty, "\(out.notes)")
        let tiny = try await F.run("compress", [file], ["level": .string("target"), "kilobytes": .number(1)])
        #expect(tiny.notes.contains { $0.contains("can't get below") }, "\(tiny.notes)")
        #expect(try size(tiny.files[0]) < size(out.files[0]))
        #expect(try F.words(tiny.files[0]).contains("Lease agreement"))
        let fine = try await F.run("compress", [file], ["level": .string("target"), "kilobytes": .number(90_000)])
        #expect(try fine.notes.first?.contains("already under") == true && Data(contentsOf: fine.files[0]) == Data(contentsOf: file.url) && fine.files[0].lastPathComponent == "Album.pdf")
    }

    // MARK: Repair

    private func classic(_ pages: Int = 3) throws -> (InputFile, String) {
        var options = QPDFWriteOptions(); options.objectStreams = .disable
        let file = try F.save(F.document((0..<pages).map { [F.Text(words: "Sheet \($0 + 1)", x: 60, y: 90, size: 20)] }), name: "Broken", options)
        return (file, String(decoding: try Data(contentsOf: file.url), as: UTF8.self))
    }

    @Test func repairsDamagedFiles() async throws {
        let cases: [(String, (Data) throws -> Data)] = [
            ("index", { d in let r = try #require(d.range(of: Data("startxref".utf8), options: .backwards)); return d[..<r.lowerBound] + Data("startxref\n12\n%%EOF\n".utf8) }),
            ("cut", { d in let r = try #require(d.range(of: Data("xref".utf8))); return d[..<r.lowerBound] }),
            ("junk", { d in Data("HTTP/1.1 200 OK\r\n\r\n".utf8) + d }),
            ("catalog", { d in let r = try #require(d.range(of: Data("/Catalog".utf8))); var e = d; e.replaceSubrange(r, with: Data("/Cbtalog".utf8)); let x = try #require(e.range(of: Data("xref".utf8))); return e[..<x.lowerBound] }),
        ]
        for (name, damage) in cases {
            let (file, _) = try classic()
            try Data(damage(Data(contentsOf: file.url))).write(to: file.url)
            let out = try await F.run("repair", [file])
            let url = try #require(out.files.first)
            #expect(out.message == "The file is repaired." && !(out.notes + out.tips).isEmpty, "\(name): \(out.message)")
            // What is right again is nothing to check.
            if name == "index" || name == "junk" { #expect(out.notes.isEmpty && !out.tips.isEmpty, "\(name): \(out.notes)") }
            // Fonts or pictures may have stood behind the cut, and nothing else would say so.
            if name == "cut" { #expect(out.notes == ["The end of Broken was missing and was made again. Check that nothing else is missing."]) }
            let d = try QPDFDocument(url: url)
            #expect(d.isLinearized && d.takeWarnings().isEmpty, "\(name)")
            #expect(try (0..<3).map { try F.words(url, page: $0) } == ["Sheet 1", "Sheet 2", "Sheet 3"], "\(name)")
        }
    }

    @Test func onlyDamagedContentIsSomethingToCheck() {
        let all = RepairRunner.explain(["xref not found", "error decoding stream data for object 7 0", "unexpected object in kids array of pages", "expected a name"], "Invoice")
        #expect(all.notes == ["Some content in Invoice was damaged, and some text or pictures may be missing. Check the pages."] && all.tips.count == 3)
        #expect(RepairRunner.explain([], "Invoice").notes.isEmpty && RepairRunner.explain([], "Invoice").tips.isEmpty)
    }

    /// Without the part that says how to unlock it, the pages of a locked file can't be read any more.
    @Test func repairDoesNotHandOverScrambledPages() async throws {
        var options = QPDFWriteOptions(); options.objectStreams = .disable
        for (user, given) in [("open", "open"), ("", nil)] as [(String, String?)] {
            options.encryption = .aes256(user: user, owner: "own", permissions: PDFPermissions())
            let file = try F.save(F.document([F.letter]), name: "Locked", options)
            let whole = try Data(contentsOf: file.url)
            #expect(try await F.run("repair", [InputFile(url: file.url, password: given)]).message.hasPrefix("No damage was found."))
            try Data(whole[..<(try #require(whole.range(of: Data("\nxref".utf8))).lowerBound)]).write(to: file.url)
            #expect(await F.title { _ = try await F.run("repair", [InputFile(url: file.url, password: given)]) } == "This file can't be repaired")
        }
        #expect(RepairRunner.hasLock(Data("<</Filter /Standard/V 5>>".utf8)) && !RepairRunner.hasLock(Data("<< /Filter /FlateDecode >> /Standard".utf8)))
    }

    @Test func absurdPictureSizesAreLeftAlone() async throws {
        let d = try F.document([F.letter]), photo = image(d, 300, 300, pixels(300, 300)), mask = image(d, 300, 300, pixels(300, 300, 1), space: "/DeviceGray")
        photo["/Width"] = d.newInt(4_000_000_000); photo["/Height"] = d.newInt(4_000_000_000)
        let sound = image(d, 900, 900, pixels(900, 900)); mask["/Width"] = d.newInt(4_000_000_000); mask["/Height"] = d.newInt(4_000_000_000); sound["/SMask"] = mask
        for o in [photo, sound] {
            let name = d.addResource(o, category: "/XObject", prefix: "Im", toPage: 0)
            d.appendContent(Data("60 0 0 60 60 60 cm \(name) Do".utf8), toPage: d.page(0))
        }
        #expect(try await F.run("compress", [F.save(d)], ["level": .string("strong")]).files.count == 1)
    }

    @Test func repairIsHonestAboutSoundAndHopelessFiles() async throws {
        let (file, _) = try classic()
        #expect(try await F.run("repair", [file]).message == "No damage was found. The copy loads faster on the web.")
        #expect(try await !QPDFDocument(url: F.run("repair", [file], ["linearize": .bool(false)]).files[0]).isLinearized)
        let junk = try Fixture.folder().appendingPathComponent("Junk.pdf")
        try Data("this was never a PDF".utf8).write(to: junk)
        #expect(await F.title { _ = try await F.run("repair", [InputFile(url: junk)]) } == "This file can't be repaired")
        // One hopeless file doesn't stop the others.
        let both = try await F.run("repair", [InputFile(url: junk), file])
        #expect(both.files.count == 1 && both.notes.contains { $0.hasPrefix("Junk was left out.") })
    }

    // MARK: Inspect

    @Test func reportsWhatIsInside() throws {
        let d = try F.document([F.letter, F.letter])
        d.page(1)["/MediaBox"] = d.newArray(numbers: [0, 0, 595.3, 841.9])
        d.setInfo("Title", "Plan"); d.setInfo("CreationDate", "D:20260314120000Z")
        d.root["/AcroForm"] = try d.parse("<< /Fields [<< /FT /Tx /T (a) >> << /FT /Sig /T (s) /V << /Type /Sig >> >>] >>")
        d.root["/MarkInfo"] = try d.parse("<< /Marked true >>"); d.root["/StructTreeRoot"] = try d.parse("<< /Type /StructTreeRoot >>")
        let x = d.newStream(Data(XMPPacket.updated("<x pdfaid:part=\"2\" pdfaid:conformance=\"B\"", title: "", author: "", subject: "", keywords: "").utf8)); x["/Type"] = d.newName("/Metadata"); d.root["/Metadata"] = x
        let name = d.addResource(image(d, 80, 80, pixels(80, 80)), category: "/XObject", prefix: "Im", toPage: 0)
        d.appendContent(Data("40 0 0 40 60 60 cm \(name) Do".utf8), toPage: d.page(0))
        let sections = try Inspector.report(F.save(d))
        func value(_ section: String, _ label: String) -> [String] { sections.first { $0.title == section }?.rows.filter { $0.label == label }.map(\.value) ?? [] }
        #expect(value("File", "Title") == ["Plan"] && value("File", "Pages") == ["2"] && value("File", "Page size").count == 2 && value("File", "Created").count == 1)
        #expect(value("Fonts", "Helvetica") == ["Not included"])
        #expect(value("Content", "Pictures") == ["1"] && value("Content", "Form fields") == ["1"] && value("Content", "PDF/A") == ["Says it is PDF/A-2b"] && value("Content", "Tagged for screen readers") == ["Yes"])
        #expect(value("Security", "Digital signatures") == ["1"] && value("Security", "Locked") == ["No"])
        #expect(Inspector.size(595.3, 841.9, metric: true) == "210 × 297 mm (A4)")
        #expect(Inspector.size(792, 612, metric: false) == "11 × 8.5 in (Letter, sideways)")
    }

    @Test func attachesExtractsAndRemovesFiles() async throws {
        let folder = try Fixture.folder(), sheet = folder.appendingPathComponent("Zahlen.csv"), other = folder.appendingPathComponent("été.txt")
        try Data("a,b\n1,2\n".utf8).write(to: sheet); try Data("bonjour".utf8).write(to: other)
        let start = try F.document([F.letter])
        start.page(0)["/Annots"] = start.newArray([try start.parse("<< /Type /Annot /Subtype /FileAttachment /Rect [9 9 29 29] >>")])
        let pin = start.newStream(Data("pinned".utf8))
        start.page(0)["/Annots"]?[0]["/FS"] = start.makeIndirect(start.newDictionary(["/F": start.newString("../../evil/pin.txt"), "/EF": start.newDictionary(["/F": pin])]))
        let first = try await F.run("inspect", [F.save(start, name: "Case")], ["portfolio": .bool(true)], payload: .attachments(add: [sheet, other, sheet], remove: []))
        let file = InputFile(url: try #require(first.files.first))
        #expect(try Set(Inspector.attachments(file).map(\.name)) == ["Zahlen.csv", "été.txt", "Zahlen 2.csv", "pin.txt"])
        #expect(try Inspector.attachments(file).first { $0.name == "Zahlen.csv" }?.size == 8)
        #expect(try Inspector.isPortfolio(file) && first.message.contains("Added 3 files."))
        let out = try Fixture.folder()
        #expect(try String(contentsOf: Inspector.extract("été.txt", from: file, to: out), encoding: .utf8) == "bonjour")
        let saved = try Inspector.extract("pin.txt", from: file, to: out)
        #expect(saved.deletingLastPathComponent().path == out.path)
        #expect(try Inspector.extract("pin.txt", from: file, to: out).lastPathComponent == "pin 2.txt")
        let less = try await F.run("inspect", [file], payload: .attachments(add: [], remove: ["pin.txt", "Zahlen.csv", "Zahlen 2.csv"]))
        let result = InputFile(url: less.files[0])
        #expect(try Inspector.attachments(result).map(\.name) == ["été.txt"] && !Inspector.isPortfolio(result))
        #expect(try QPDFDocument(url: result.url).page(0)["/Annots"]?.count == 0)
        #expect(await F.title { _ = try await F.run("inspect", [F.save(F.document([F.letter]))], ["portfolio": .bool(true)]) } == "Add a file first")
    }
}
