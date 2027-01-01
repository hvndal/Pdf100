import CoreGraphics
import FormatKit
import Foundation
import Network
import PDFKit
import QPDFKit
import Testing
import ToolModel
@testable import PDFTools

private func save(_ data: Data, _ name: String) throws -> InputFile {
    let url = try Fixture.folder().appendingPathComponent(name)
    try data.write(to: url)
    return InputFile(url: url)
}
private func picture(_ name: String, width: Int = 400, height: Int = 300, as format: ImageCodec.Format = .jpg) throws -> InputFile {
    try save(ImageCodec.encode(Fixture.image(width: width, height: height), as: format, quality: 0.8), name)
}
private func sizes(_ url: URL) throws -> [CGSize] {
    let document = try QPDFDocument(url: url)
    return (0..<document.pageCount).map { let g = document.geometry(ofPage: $0); return CGSize(width: g.displayWidth, height: g.displayHeight) }
}
private func zip(_ files: [(String, String)]) throws -> Data {
    let writer = ZipWriter()
    for (path, text) in files { writer.add(path, Data(text.utf8)) }
    return try writer.finish()
}
/// Red, green and blue at a point measured from the top left of a page, in points.
private func color(_ url: URL, page: Int = 0, x: Int, y: Int) throws -> [Int] {
    let document = try #require(PDFDocument(url: url))
    let image = try PageImage.render(try #require(document.page(at: page)), dpi: 72)
    let pixel = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    let c = try #require(PageImage.bitmap(width: 1, height: 1))
    c.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
    return [Int(p[0]), Int(p[1]), Int(p[2])]
}

@Suite struct CreateFromPictures {
    @Test func jpegBytesAreKeptAndBadFilesAreNamed() async throws {
        let good = try picture("Beach.jpg"), bad = try save(Data("not a picture".utf8), "Broken.jpg"), tall = try picture("Tall.jpg", width: 300, height: 400)
        let r = try await Fixture.run("from-jpg", [good, bad, tall])
        #expect(r.files.count == 1 && r.files[0].lastPathComponent == "Beach and 2 more.pdf")
        #expect(r.notes.count == 1 && r.notes[0].contains("Broken.jpg"))
        let document = try QPDFDocument(url: r.files[0])
        #expect(document.pageCount == 2)
        let image = try #require(document.page(0)["/Resources"]?["/XObject"]?["/Im0"])
        #expect(image.filters == ["/DCTDecode"])
        // The same picture data, without the notes around it
        let original = try Data(contentsOf: good.url)
        #expect(image.streamData(.raw) == (JPEGFile.withoutHiddenData(original)?.data ?? original))
        #expect(try sizes(r.files[0]) == [CGSize(width: 400, height: 300), CGSize(width: 300, height: 400)])
        let middle = try color(r.files[0], x: 200, y: 150), corner = try color(r.files[0], x: 5, y: 5)
        #expect(middle[2] > 150 && middle[0] < 90 && corner[0] > 240)
        await #expect(throws: ToolError.self) { try await Fixture.run("from-jpg", [bad]) }
    }
    @Test func turnedPhotosStandUpright() async throws {
        // Blue at the bottom left of the stored picture. Orientation 6 turns it a quarter clockwise, to the top left.
        let c = try #require(PageImage.bitmap(width: 400, height: 200))
        c.setFillColor(.hex("#FFFFFF")); c.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        c.setFillColor(.hex("#0000FF")); c.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        let jpeg = try ImageCodec.encode(try #require(c.makeImage()), as: .jpg, quality: 0.9)
        let exif: [UInt8] = [0xFF, 0xE1, 0, 34] + Array("Exif\0\0MM\0*".utf8) + [0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0]
        let turned = Data(jpeg.prefix(2)) + Data(exif) + Data(jpeg.dropFirst(2))
        let r = try await Fixture.run("from-jpg", [save(turned, "Turned.jpg")])
        #expect(try sizes(r.files[0]) == [CGSize(width: 200, height: 400)])
        // What the camera wrote about the photo stays out of the PDF.
        let stored = try #require(try QPDFDocument(url: r.files[0]).page(0)["/Resources"]?["/XObject"]?["/Im0"]?.streamData(.raw))
        #expect(stored.range(of: Data("Exif".utf8)) == nil && JPEGInfo(stored)?.hasNotes == false)
        let topLeft = try color(r.files[0], x: 20, y: 20), topRight = try color(r.files[0], x: 180, y: 20), bottomLeft = try color(r.files[0], x: 20, y: 380)
        #expect(topLeft[2] > 200 && topLeft[0] < 60, "\(topLeft)")
        #expect(topRight[0] > 200 && bottomLeft[0] > 200)
    }
    @Test func paperMarginAndSeparateFiles() async throws {
        let files = [try picture("Wide.png", as: .png), try picture("Tall.png", width: 300, height: 400, as: .png)]
        let r = try await Fixture.run("from-png", files, ["size": .string("a4"), "margin": .string("big"), "combine": .bool(false)])
        #expect(r.files.map(\.lastPathComponent) == ["Wide.pdf", "Tall.pdf"])
        let wide = try sizes(r.files[0])[0], tall = try sizes(r.files[1])[0]
        #expect(abs(wide.width - 841.89) < 0.1 && abs(tall.width - 595.28) < 0.1)
        let middle = try color(r.files[0], x: 420, y: 297), edge = try color(r.files[0], x: 30, y: 297)
        #expect(middle[2] > 150 && middle[0] < 90 && edge == [255, 255, 255])
    }
    @Test func everyFrameBecomesAPage() async throws {
        let a = Fixture.image(width: 200, height: 100)
        let gif = try save(ImageCodec.encode([a, a, a], as: .gif, delay: 0.1), "Moves.gif"), tiff = try save(ImageCodec.encode([a, a], as: .tiff), "Fax.tiff")
        #expect(try sizes(try await Fixture.run("from-gif", [gif]).files[0]).count == 3)
        #expect(try sizes(try await Fixture.run("from-tiff", [tiff]).files[0]).count == 2)
        for (tool, format) in [("from-heic", ImageCodec.Format.heic), ("from-webp", .webp), ("from-bmp", .bmp)] {
            let r = try await Fixture.run(ToolID(rawValue: tool), [picture("One.\(format.rawValue)", as: format)])
            #expect(try sizes(r.files[0]) == [CGSize(width: 400, height: 300)], "\(tool)")
            #expect(try color(r.files[0], x: 200, y: 150)[2] > 150, "\(tool)")
        }
    }
    @Test func comicPagesAreInReadingOrder() async throws {
        let writer = ZipWriter()
        for (name, width) in [("ch1/page10.jpg", 500), ("ch1/page2.jpg", 400), ("ch1/page1.jpg", 300), ("__MACOSX/ch1/._page1.jpg", 200)] {
            writer.add(name, try ImageCodec.encode(Fixture.image(width: width, height: 600), as: .jpg))
        }
        writer.add("ch1/notes.txt", Data("x".utf8))
        writer.add("ComicInfo.xml", Data("<ComicInfo><Series>Tales</Series><Number>3</Number><Manga>YesAndRightToLeft</Manga></ComicInfo>".utf8))
        // Named .cbr although it is a ZIP archive, as many comics are.
        let r = try await Fixture.run("from-comic", [save(writer.finish(), "Tales.cbr")])
        #expect(try sizes(r.files[0]).map { Int(($0.width / $0.height * 600).rounded()) } == [300, 400, 500])
        let document = try QPDFDocument(url: r.files[0])
        #expect(document.info("Title") == "Tales 3")
        #expect(document.root["/ViewerPreferences"]?["/Direction"]?.name == "/R2L")
    }
    @Test func cameraLooks() async throws {
        let page = try PageImage.render(try #require(PDFDocument(url: Fixture.pdf(texts: ["Invoice number\nTotal amount"]).url)?.page(at: 0)), dpi: 150)
        let file = try save(ImageCodec.encode(page, as: .jpg, quality: 0.9), "p1.jpg")
        let mono = try await Fixture.run("from-camera", [file, file], ["look": .string("mono"), "searchable": .bool(false)])
        let image = try #require(try QPDFDocument(url: mono.files[0]).page(0)["/Resources"]?["/XObject"]?["/Im0"])
        #expect(image["/BitsPerComponent"]?.int == 1)
        #expect(try sizes(mono.files[0]).count == 2 && color(mono.files[0], x: 5, y: 5) == [255, 255, 255])
    }
    @Test(.needsVision) func cameraPagesBecomeSearchable() async throws {
        let page = try PageImage.render(try #require(PDFDocument(url: Fixture.pdf(texts: ["Invoice number\nTotal amount"]).url)?.page(at: 0)), dpi: 150)
        let file = try save(ImageCodec.encode(page, as: .jpg, quality: 0.9), "p1.jpg")
        let gray = try await Fixture.run("from-camera", [file], ["look": .string("gray")])
        #expect(try Fixture.texts(gray.files[0])[0].contains("Invoice"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: gray.files[0].deletingLastPathComponent().path).count == 1)
    }
}

@Suite(.serialized) struct CreateFromDocuments {
    @Test func drawing() async throws {
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='200' height='100'><rect width='200' height='100' fill='#00f'/><text x='20' y='60' fill='#fff' font-size='30'>Hello</text></svg>"
        let r = try await Fixture.run("from-svg", [save(Data(svg.utf8), "Logo.svg")])
        #expect(try sizes(r.files[0]) == [CGSize(width: 150, height: 75)])
        #expect(try color(r.files[0], x: 5, y: 5)[2] > 200)
        await #expect(throws: ToolError.self) { try await Fixture.run("from-svg", [save(Data("<html>".utf8), "No.svg")]) }
    }
    @Test func bookTextSize() async throws {
        let words = String(repeating: "A long walk through the quiet woods. ", count: 60)
        let book = RichDocument(title: "The Walk", blocks: [.heading(level: 1, [.init("Chapter One")])] + (0..<12).map { _ in .paragraph([.init(words)], .left) })
        let file = try save(EpubWriter.write(book), "Walk.epub")
        let small = try await Fixture.run("from-epub", [file], ["size": .number(9)]), large = try await Fixture.run("from-epub", [file], ["size": .number(20)])
        let texts = try Fixture.texts(small.files[0])
        #expect(texts.joined().contains("Chapter One") && texts.joined().contains("quiet woods"))
        #expect(try sizes(large.files[0]).count > texts.count * 2)
        #expect(try QPDFDocument(url: small.files[0]).info("Title") == "The Walk")
    }
    @Test func markdownAndTextAndRTF() async throws {
        let md = try await Fixture.run("from-markdown", [save(Data("# Title\n\nSome **bold** words\n\n- first\n- second\n".utf8), "Notes.md")], ["paper": .string("letter"), "orientation": .string("landscape")])
        let text = try Fixture.texts(md.files[0]).joined()
        #expect(text.contains("Title") && text.contains("bold") && text.contains("second") && !text.contains("**"))
        #expect(try sizes(md.files[0])[0] == CGSize(width: 792, height: 612))

        let lines = (1...300).map { "Line \($0) <end>" }.joined(separator: "\n") + "\u{0C}After the break"
        let txt = try await Fixture.run("from-text", [save(Data(lines.utf8), "Log.txt")], ["font": .string("mono")])
        let pages = try Fixture.texts(txt.files[0]), all = pages.joined(separator: "\n")
        #expect(pages.count > 3 && pages.last == "After the break")
        for n in [1, 150, 299, 300] { #expect(all.components(separatedBy: "Line \(n) <end>").count == 2, "line \(n)") }
        await #expect(throws: ToolError.self) { try await Fixture.run("from-text", [save(Data(" \n ".utf8), "Empty.txt")]) }

        let rich = RichDocument(title: "Letter", blocks: [.paragraph([.init("Dear "), .init("reader", bold: true)], .left)])
        let rtf = try await Fixture.run("from-rtf", [save(RTFWriter.write(rich), "Letter.rtf")])
        #expect(try Fixture.texts(rtf.files[0])[0].contains("Dear reader"))
    }
    @Test func savedPageRunsNoScripts() async throws {
        let folder = try Fixture.folder(), page = folder.appendingPathComponent("Page.html")
        try Data(".gone{display:none}".utf8).write(to: folder.appendingPathComponent("s.css"))
        let html = "<html><head><title>My page</title><link rel=stylesheet href=s.css></head><body><p>Kept</p><p class=gone>Hidden</p><script>document.body.append('SCRIPT')</script><img src=x onerror=\"document.body.append('SCRIPT')\"><p style='page-break-before:always'>Second</p></body></html>"
        try Data(html.utf8).write(to: page)
        let r = try await Fixture.run("from-html", [InputFile(url: page)])
        #expect(try Fixture.texts(r.files[0]) == ["Kept", "Second"])
        #expect(r.files[0].lastPathComponent == "Page.pdf")
    }
    /// The promise that nothing leaves the phone: a server on this Mac must not see a single connection.
    @Test func filesNeverGoOnline() async throws {
        final class Counter: @unchecked Sendable { let lock = NSLock(); var value = 0; func add() { lock.withLock { value += 1 } }; var now: Int { lock.withLock { value } } }
        let counter = Counter()
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { counter.add(); $0.cancel() }
        listener.start(queue: .global())
        defer { listener.cancel() }
        for _ in 0..<100 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        let port = try #require(listener.port?.rawValue)
        #expect(port > 0)
        let site = "http://127.0.0.1:\(port)"
        let html = "<html><head><link rel=stylesheet href='\(site)/a.css'><style>@import url('\(site)/b.css'); body{background:url(\(site)/c.png)}</style></head><body>Text<img src='\(site)/d.png'><iframe src='\(site)/e'></iframe><video src='\(site)/f.mp4'></video></body></html>"
        let r = try await Fixture.run("from-html", [save(Data(html.utf8), "Tracker.html")])
        #expect(try Fixture.texts(r.files[0]).joined().contains("Text"))
        #expect(r.notes.contains { $0.contains("internet") })
        #expect(counter.now == 0)
    }
    @Test func addressProblemsAreExplained() async throws {
        for bad in ["", "not an address", "ftp://example.com", "example"] {
            await #expect(throws: ToolError.self, "\(bad)") { try await Fixture.run("from-html", [], ["url": .string(bad)]) }
        }
    }
    @Test func word() async throws {
        let rich = RichDocument(title: "Report", blocks: [.heading(level: 1, [.init("Summary")]), .paragraph([.init("All good")], .left), .table([[[.init("Item")], [.init("Price")]], [[.init("Tea")], [.init("4")]]], header: true)])
        let bad = try save(Data("PK broken".utf8), "Bad.docx")
        let r = try await Fixture.run("from-word", [save(DocxWriter.write(rich), "Report.docx"), bad])
        let text = try Fixture.texts(r.files[0]).joined()
        #expect(["Summary", "All good", "Tea", "4"].allSatisfy(text.contains))
        #expect(r.files.count == 1 && r.notes.contains { $0.contains("Bad.docx") })
    }
    @Test func sheetsRepeatTheirHeader() async throws {
        let rows = [["Product", "Units"]] + (1...150).map { ["Item \($0)", "\($0 * 7)"] }
        let r = try await Fixture.run("from-excel", [save(CSVWriter.write(rows), "Stock.csv")])
        let pages = try Fixture.texts(r.files[0])
        #expect(pages.count > 2 && pages.allSatisfy { $0.contains("Product") })
        #expect(pages.joined().contains("Item 150") && pages.joined().contains("1050"))
        #expect(try sizes(r.files[0]).allSatisfy { $0.width > $0.height })
        let old = try await Fixture.run("from-excel", [save(CreatePieces.oldWorkbook(), "Old.xls")])
        // "Käse 日本" is wider than its column and the next cell is filled, so it takes two lines. Japanese can break after any character, so line breaks are left out.
        // Compared without radicals, see `Fixture.words`. What the page really says is printed if a word is missing.
        let text = try Fixture.words(old.files[0]).joined().filter { !$0.isWhitespace }, raw = Fixture.scalars(try Fixture.texts(old.files[0]).joined())
        for part in ["Käse日本", "05.03.2024", "Summe"] { #expect(text.contains(part), "\(part) in \(text), stored as \(raw)") }
    }
    @Test func slidesFillTheirPages() async throws {
        let slides = ["First slide", "Second slide"].map { SlideContent(width: 960, height: 540, boxes: [.init(x: 60, y: 60, width: 700, height: 100, paragraphs: [[.init($0, size: 32)]])]) }
        let r = try await Fixture.run("from-powerpoint", [save(PptxWriter.write(slides, title: "Talk"), "Talk.pptx")])
        let texts = try Fixture.texts(r.files[0])
        #expect(texts.count == 2 && texts[0].contains("First slide") && texts[1].contains("Second slide"))
        for s in try sizes(r.files[0]) { #expect(abs(s.width - 960) < 1 && abs(s.height - 540) < 1) }
    }
    @Test func openDocumentAndPages() async throws {
        let names = "xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\""
        let odt = try zip([("mimetype", "application/vnd.oasis.opendocument.text"), ("content.xml", "<?xml version=\"1.0\"?><office:document-content \(names)><office:body><office:text><text:p>Open words</text:p></office:text></office:body></office:document-content>")])
        #expect(try Fixture.texts(try await Fixture.run("from-office", [save(odt, "Doc.odt")]).files[0])[0].contains("Open words"))
        let writer = ZipWriter()
        writer.add("Index/Document.iwa", Data([0]))
        writer.add("QuickLook/Preview.pdf", try Data(contentsOf: Fixture.pdf(pages: 2).url))
        let pages = try await Fixture.run("from-office", [save(writer.finish(), "Doc.pages")])
        #expect(try Fixture.texts(pages.files[0]) == ["Page 1", "Page 2"])
        let small = ZipWriter()
        small.add("Index/Document.iwa", Data([0]))
        small.add("preview.jpg", try ImageCodec.encode(Fixture.image(width: 300, height: 400), as: .jpg))
        let preview = try await Fixture.run("from-office", [save(small.finish(), "Doc2.pages")])
        #expect(try sizes(preview.files[0]).count == 1 && preview.notes.contains { $0.contains("first page") })
    }
    @Test func mailKeepsItsAttachments() async throws {
        let eml = "From: Anna Berg <anna@example.com>\r\nTo: bo@example.com\r\nSubject: =?utf-8?Q?Gr=C3=BC=C3=9Fe?=\r\nDate: Tue, 5 Mar 2024 10:00:00 +0000\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nSee you soon\r\n--b\r\nContent-Type: text/plain; name=\"list.txt\"\r\nContent-Disposition: attachment; filename=\"list.txt\"\r\nContent-Transfer-Encoding: base64\r\n\r\nbWlsaw==\r\n--b--\r\n"
        let file = try save(Data(eml.utf8), "Mail.eml")
        let r = try await Fixture.run("from-email", [file])
        let text = try Fixture.texts(r.files[0]).joined()
        for part in ["anna@example.com", "bo@example.com", "Grüße", "2024", "See you soon"] { #expect(text.contains(part), "\(part)") }
        #expect(text.components(separatedBy: "bo@example.com").count == 2, "one header block")
        let names = try #require(try QPDFDocument(url: r.files[0]).root["/Names"]?["/EmbeddedFiles"]?["/Names"])
        #expect(names[0].string == "list.txt" && names[1]["/EF"]?["/F"]?.streamData() == Data("milk".utf8))
        let without = try await Fixture.run("from-email", [file], ["attachments": .bool(false)])
        #expect(try QPDFDocument(url: without.files[0]).root["/Names"] == nil)
    }
}

// MARK: Pieces that work the same everywhere
@Suite struct CreatePieces {
    /// A small workbook in the format of Excel 97, with a date, a formula and merged cells.
    static func oldWorkbook() throws -> Data {
        let packed = "UEsDBBQAAAAIAHRlnl0bL/4sUgUAAAAYAAAFAAAAYS54bHPtWEtsVFUY/s+dR++UPqaFChYsIxXa0qEpkmiNYgdapPiqAoqPJjK0t6Uy02mm04QujINI4gISDQtYkBhiBRMTfCW6UGObuGCh0Q0LicZCbKKpi9H4CAnt+P3/PTNMx2kyU9D4mH/y33Pud8/jP+f8rzNfflE1dfqd2kuURXeTg+aSHnJnYArsSb14iQyNzSWTyRScLNK/imZ1yWfoxPm5wHzmJWBTn22pLov036OdFMEvRj7aRkMoozRGhdBN0JjM8fLpM5dnu3ypOP/i52f/zX7cAc5l/+zv2f6XgMvA5eAKcKUdAqgKXA1eCl4GrhGdIFoOXgG+GVwLXgleBb4FXAdereW4VZfMt6G+FrxOY40om4q+5y8lj4lTdLvow/LP+Mjl7C9BI952TopeXAb30DDrRkcw1Ov7u2iryBBULMMElHQzaopOAa2gtwT9SJ6bRftAAfK1aY1+wgiI7MfkuUaeFcT9P5A+FwXZCD38WrT8ZTECRSWqg4IUokHaBz84iBa1dJ7t63lpwdahtsgXbnV9X2+fNzfsSO0hCx74URpFiyF6Ei199JRgPupCOUh1zjIaZ8vcbg1Z0WCozllFr7NV9vX1tITDPS1joDpnOZ1h063319e3trS2cq+zGb2mxE7H6dekL8MnTPgYZ2EE/yU/3CgQp/8dPo69y7XPzXb7RDbetADuXwBfvwDuyYkT9EXkcWbjZxbAtfyN2fjZP63ruIHOcUpy6Y07pKyKu6WsjjulXBovkXJZ3JXcK7Z4BBFl1CX2Qdujv31rHYUMCr9JZYKJdh9TNANDQMBJ7JSp3AkOLCxq6gKSyZtoSYJdwiewAZMOKQQwc0IF8AxQ3U9eO4SZMBoTIcr8HVHsKnVI2HPZgz4cDFuodgZjo2F4w61WLBocKCGPQQ/QdzQCS/TRtOUfsGXmH+0aDYetJOKkSZUuO072mjXga/tTo0uDg6ntdL3znG4ZVtOHVbKbqpKVeTHcho5VM5fvqG1/RvA4XRtxLW83+dUhfJl0rpcezfJ8QdqmgvFhwV6U57p0/+/bGzLqjel6or0po34aztMDqUhOxMBsfrWizH14cu9Ue6pU9Bi+mPScLJvUObNSr7RCCkf6aRpeXffbLlFVCqZyYEYWNitJiJ12kH5TeFPpN0P2zn5T0pLn/BjhgWWvoXc/NZCYzLxUglbcxpAkhfdQGW7ZseU4h9WoGZK4gO5/LWBXPNSJ5U/UGeSaluENrXo/0iM8baLLPq6EqZWQx4UAiVYRxJloFNyT8ObIxgwqlX7ch1XwXqOa3nfbIY3oHtl+zpsq9VaSjic0AA0eMDMHUqkMsDTv3FEhu3KU2jmk1zRsW7Y/3cc520ODvdHISKQ/5tt2sNcK+e66c8Pu4D4rFLJEa7cO9ve3XU/uqmwrXjTNJUnOI8e4NHXk1Z+vdO/3vvmKSc0N733Fp3FS57ZK7y8rQJfOc3v0zu3X+W5M57xxnfce1bnyD7N2Dst9IsPW0PDYwRDpvJa/t+qxU5Rdj1+dtp4++Y3KrN/o9TNiXPj8wqmWld7jJ7B+/5VzneyxsrAenaen3Kc3Y40Pps2XxNfz9zb9PZBxd+C92jI8/LgVHRmMDM3fI97fTS0bqUj/TLqR93/RnywfkqsP61Rcu6g9mD1KB5BxsxwHCpa/Wvtip74H59vvYknKT3Rg3jBuON2Q4dlFze/IuIPn04dtaUfaT3XjPmAt+vw4kBV6/1+j7+p2BrMLN44wfkE5+x3Qgn45E0ZiuHVEgCxMjXp+VwH7Xw8+n56/EzP0igyWaGBh8rQtYv0N4DeK//8I/QFQSwECFAMUAAAACAB0ZZ5dGy/+LFIFAAAAGAAABQAAAAAAAAAAAAAApIEAAAAAYS54bHNQSwUGAAAAAAEAAQAzAAAAdQUAAAAA"
        return try ZipReader(try #require(Data(base64Encoded: packed))).data("a.xls")
    }
    @Test func oldWorkbookBecomesNew() throws {
        let zip = try ZipReader(LegacyExcel.xlsx(from: Self.oldWorkbook()))
        let sheet = String(decoding: try zip.data("xl/worksheets/sheet1.xml"), as: UTF8.self), strings = String(decoding: try zip.data("xl/sharedStrings.xml"), as: UTF8.self)
        #expect(strings.contains("Käse 日本") && strings.contains("Datum"))
        #expect(sheet.contains("<v>1234.5</v>") && sheet.contains("<v>2469.0</v>") && sheet.contains("<v>45356.0</v>") && sheet.contains("ref=\"A3:B3\""))
        #expect(String(decoding: try zip.data("xl/workbook.xml"), as: UTF8.self).contains("Größe"))
        #expect(throws: FormatError.self) { try LegacyExcel.xlsx(from: Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600)) }
    }
    @Test func oldWorkbookKeepsPrintAreaAndDirection() throws {
        // Two small sheets: one with a print area and a title row, one that runs from right to left
        let packed = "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"
        let old = try ZipReader(try #require(Data(base64Encoded: packed))).data("a.xls"), new = try LegacyExcel.xlsx(from: old), zip = try ZipReader(new)
        let book = String(decoding: try zip.data("xl/workbook.xml"), as: UTF8.self)
        #expect(book.contains("localSheetId=\"0\">'Left'!$B$2:$C$3</definedName>") && book.contains("'Left'!$1:$1</definedName>"))
        #expect(String(decoding: try zip.data("xl/worksheets/sheet2.xml"), as: UTF8.self).contains("rightToLeft=\"1\""))
        let page = try SheetReader.read(new, name: "a.xlsx")
        #expect(page.html.contains("R2C2") && !page.html.contains("R2C1") && page.html.contains("direction:rtl"))
    }
    @Test func jpegFacts() throws {
        func jpeg(_ parts: [[UInt8]]) -> Data { Data([0xFF, 0xD8] + parts.flatMap { $0 } + [0xFF, 0xDA, 0, 2, 0, 0xFF, 0xD9]) }
        let adobe: [UInt8] = [0xFF, 0xEE, 0, 14] + Array("Adobe".utf8) + [0, 100, 0, 0, 0, 0, 2]
        let cmyk: [UInt8] = [0xFF, 0xC0, 0, 20, 8, 0, 30, 0, 40, 4, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 4, 0x11, 0]
        let data = jpeg([adobe, cmyk])
        let info = try #require(JPEGInfo(data))
        #expect(info.width == 40 && info.height == 30 && info.components == 4 && info.hasAdobeMarker && info.canEmbed)
        let builder = try PageBuilder()
        try builder.add(jpeg: data, info, layout: ImageLayout(pixelWidth: 40, pixelHeight: 30, dpi: nil, page: .fit, margin: 0))
        let image = try #require(try QPDFDocument(data: builder.finish(title: "x").write()).page(0)["/Resources"]?["/XObject"]?["/Im0"])
        #expect(image["/ColorSpace"]?.name == "/DeviceCMYK" && image["/Decode"]?.numbers == [1, 0, 1, 0, 1, 0, 1, 0])
        var arithmetic = cmyk; arithmetic[1] = 0xC9
        #expect(JPEGInfo(jpeg([arithmetic]))?.canEmbed == false)
        #expect(JPEGInfo(Data([0xFF, 0xD8, 0xFF])) == nil)
    }
    @Test func layouts() {
        let fit = ImageLayout(pixelWidth: 3000, pixelHeight: 2000, dpi: nil, page: .fit, margin: 0)
        #expect(fit.pageHeight == 595 && abs(fit.pageWidth - 892.5) < 0.01)
        #expect(ImageLayout(pixelWidth: 2550, pixelHeight: 3300, dpi: 300, page: .fit, margin: 0).pageWidth == 612)
        let a4 = ImageLayout(pixelWidth: 400, pixelHeight: 100, dpi: nil, page: .paper(width: 595, height: 842), margin: 56)
        #expect(a4.pageWidth == 842 && a4.width == 730 && a4.x == 56 && abs(a4.y - (595 - 182.5) / 2) < 0.01)
        #expect(ImageLayout(pixelWidth: 100, pixelHeight: 90_000, dpi: nil, page: .fit, margin: 0).pageHeight <= 14_400)
    }
    @Test func thresholdFollowsTheShadow() {
        // Paper that gets darker to the right, with an equally faint line across all of it.
        let w = 400, h = 200
        var pixels = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { let paper = 230 - x * 110 / w; pixels[y * w + x] = UInt8(y >= 95 && y < 100 ? paper * 6 / 10 : paper) } }
        let bits = pixels.withUnsafeBufferPointer { ScanThreshold.blackAndWhite($0.baseAddress!, width: w, height: h, stride: w) }
        func isWhite(_ x: Int, _ y: Int) -> Bool { bits[y * 50 + x / 8] >> UInt8(7 - x % 8) & 1 == 1 }
        for x in [5, 200, 395] { #expect(!isWhite(x, 97) && isWhite(x, 20) && isWhite(x, 180), "\(x)") }
    }
    @Test func addresses() {
        #expect(PageSource.address(" example.com/a?b=c ")?.absoluteString == "https://example.com/a?b=c")
        #expect(PageSource.address("http://example.com")?.absoluteString == "https://example.com")
        for bad in ["", "hello", "two words.com", "ftp://example.com", "javascript:alert(1)", "https://a.com@evil.com", "file:///etc/hosts", "a..com"] { #expect(PageSource.address(bad) == nil, "\(bad)") }
    }
    @Test func pagesAreCleaned() {
        let page = PageSource.document("<html><head><title>A &amp; B</title><base href='http://x'><script>if(a<b){}</script><meta http-equiv=refresh content=1></head><body>Hi</body></html>", flow: true)
        #expect(!page.contains("<script") && !page.contains("<base") && !page.contains("refresh") && page.contains("Hi"))
        #expect(PageSource.title(of: page) == "A & B")
        #expect(PageSource.needsInternet("<img src=\"//a/b.png\">") && !PageSource.needsInternet("<a href=\"https://a\">x</a><img src='a.png'>"))
        #expect(PageSource.decode(Data([0x3C, 0x6D, 0x65, 0x74, 0x61, 0x20, 0x63, 0x68, 0x61, 0x72, 0x73, 0x65, 0x74, 0x3D]) + Data("windows-1251>".utf8) + Data([0xCF])).hasSuffix("П"))
    }
    @Test func drawingSizes() throws {
        let inches = try #require(PageSource.drawingSize("<svg width='1in' height='2in'>")), box = try #require(PageSource.drawingSize("<svg width='100%' viewBox='0 0 20,10'>"))
        #expect(inches.width == 96 && inches.height == 192 && box.width == 20 && box.height == 10)
        #expect(PageSource.drawingSize("<html>") == nil)
        let huge = try #require(PageSource.drawingSize("<svg viewBox='0 0 4000000 1000000'>")), line = try #require(PageSource.drawingSize("<svg width='1e300' height='1'>"))
        #expect(huge.width == 14_400 && huge.height == 3600 && line.width == 14_400 && line.height == 1)
        for odd in ["<svg width='1e999' height='5'>", "<svg viewBox='0 0 inf 10'>", "<svg viewBox='0 0 1e-300 1e300' width='1e300'>"] {
            let size = try #require(PageSource.drawingSize(odd))
            #expect(size.width >= 1 && size.width <= 14_400 && size.height >= 1 && size.height <= 14_400, "\(odd)")
        }
    }
    @Test func filesStayInTheirFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("inside")
        let page = try PageSource.write("x", ["../evil.png": Data([1]), "a/b%20c.png": Data([2])], to: folder)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("evil.png").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a/b c.png").path) && page.lastPathComponent == "page.html")
    }
    @Test func webArchive() throws {
        let main: [String: Any] = ["WebResourceData": Data("<title>T</title><img src=\"/i.png\"><img src='i.png'><a href='http://h/other'>o</a>".utf8), "WebResourceURL": "http://h/d/p.html", "WebResourceTextEncodingName": "UTF-8"]
        let parts: [[String: Any]] = [["WebResourceData": Data([7]), "WebResourceURL": "http://h/i.png", "WebResourceMIMEType": "image/png"], ["WebResourceData": Data([8]), "WebResourceURL": "http://h/d/i.png", "WebResourceMIMEType": "image/png"]]
        let bundle = try PageSource.webArchive(try PropertyListSerialization.data(fromPropertyList: ["WebMainResource": main, "WebSubresources": parts], format: .binary, options: 0))
        #expect(bundle.html.contains("src=\"parts/0.png\"") && bundle.html.contains("src=\"parts/1.png\"") && bundle.html.contains("http://h/other"))
        #expect(bundle.resources["parts/1.png"] == Data([8]) && bundle.title == "T")
    }
    @Test func oldExcelTextFormatsAreNamed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (text, word) in [("<?xml version=\"1.0\"?>\n<?mso-application progid=\"Excel.Sheet\"?>\n<Workbook xmlns=\"urn:schemas-microsoft-com:office:spreadsheet\"></Workbook>", "XML"), ("MIME-Version: 1.0\nContent-Type: multipart/related\n\n<html></html>", "web archive")] {
            let url = folder.appendingPathComponent("Old.xls")
            try Data(text.utf8).write(to: url)
            let job = ToolJob(tool: "from-excel", files: [InputFile(url: url)], options: OptionValues(), directory: folder)
            do { _ = try await DocumentsToPDF().run(job); Issue.record("read as text") } catch let e as ToolError { #expect(e.message.contains(word) && e.message.contains(".xlsx"), "\(e.message)") }
        }
    }
    @Test func comicOrder() {
        #expect(ComicPages.pages(["b/1.jpg", "a/10.png", "a/2.PNG", "__MACOSX/a/._2.png", "a/.hidden.jpg", "a/info.txt", "a/"]) == ["a/2.PNG", "a/10.png", "b/1.jpg"])
    }
    @Test func attachmentsGetTheirOwnNames() throws {
        let builder = try PageBuilder()
        try builder.add(bits: Data([0xFF]), width: 8, height: 1, layout: ImageLayout(pixelWidth: 8, pixelHeight: 1, dpi: nil, page: .fit, margin: 0))
        let document = try builder.finish(title: "x")
        try EmbeddedFiles.add([("b.txt", Data("1".utf8)), ("a.txt", Data("2".utf8)), ("b.txt", Data("3".utf8))], to: document)
        let names = try #require(try QPDFDocument(data: document.write()).root["/Names"]?["/EmbeddedFiles"]?["/Names"])
        #expect(stride(from: 0, to: names.count, by: 2).map { names[$0].string } == ["a.txt", "b 2.txt", "b.txt"])
        #expect(names[3]["/EF"]?["/F"]?.streamData() == Data("3".utf8))
    }
}
