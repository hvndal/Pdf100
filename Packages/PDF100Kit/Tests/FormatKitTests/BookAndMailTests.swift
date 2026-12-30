import Dispatch
import Foundation
import Testing
@testable import FormatKit

@Suite struct BookAndMailTests {
    // MARK: Books

    private func book(_ chapters: [(String, String, String)], meta: String = "", files: [String: Data] = [:], extra: [(String, String)] = []) throws -> Data {
        let opf = "<package xmlns=\"http://www.idpf.org/2007/opf\" unique-identifier=\"i\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:identifier id=\"i\">urn:uuid:1234</dc:identifier><dc:title>A &amp; B</dc:title><dc:language>en</dc:language>\(meta)</metadata><manifest>" + chapters.indices.map { "<item id=\"c\($0)\" href=\"\(chapters[$0].0)\" media-type=\"application/xhtml+xml\"/>" }.joined() + "</manifest><spine>" + chapters.indices.reversed().map { "<itemref idref=\"c\($0)\"/>" }.joined() + "</spine></package>"
        return try Sample.zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", "<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OPS/book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"), ("OPS/book.opf", opf)]
            + chapters.map { ("OPS/" + ($0.0.removingPercentEncoding ?? $0.0), "<?xml version=\"1.0\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head>\($0.1)</head>\($0.2)</html>") } + extra, files)
    }

    @Test func epubFollowsTheSpineAndRebasesEverything() throws {
        let data = try book([("text/b%20b.xhtml", "<link rel=\"stylesheet\" href=\"../css/a.css\"/>", "<body><h1 id=\"s\">Second</h1><p>See <a href=\"../a.xhtml#s\">first</a><a id=\"x\"/> tail</p><script>bad()</script></body>"), ("a.xhtml", "<link rel=\"stylesheet\" href=\"css/a.css\"/>", "<body class=\"front\"><h1 id=\"s\">First</h1><img src=\"img/p.png\" onerror=\"x()\"/></body>")],
                            files: ["OPS/img/p.png": Sample.png(5, 5), "OPS/css/a.css": Data("@import 'b.css'; body.front{color:red} h1#s{background:url(../img/p.png)} p{color:blue}".utf8), "OPS/css/b.css": Data("p{margin:0}".utf8)])
        let page = try EpubReader.read(data, name: "a.epub"), html = page.html
        #expect(page.title == "A & B" && page.pageSize == nil && page.resources.count == 1)
        #expect(try #require(html.range(of: "First</h1>")).lowerBound < #require(html.range(of: "Second</h1>")).lowerBound)
        // Both chapters have a name "s". The link leads to the right one.
        #expect(html.contains("id=\"c0-s\"") && html.contains("id=\"c1-s\"") && html.contains("<a href=\"#c0-s\">first</a><a id=\"c1-x\"></a> tail"))
        #expect(html.contains(".bk-s0.front{color:red}") && html.contains(".bk-s0 p{margin:0}") && html.contains("url('media/1.png')"))
        #expect(!html.contains("script") && !html.contains("onerror"))
    }

    @Test func epubSaysWhatIsMissing() throws {
        let data = try book([("a.xhtml", "", "<body><p>One</p></body>"), ("b.xhtml", "", "<body><p>Two</p></body>")])
        #expect(try EpubReader.read(data, name: "a.epub").notes.isEmpty)
        let page = try EpubReader.read(Sample.damage(data, "OPS/b.xhtml"), name: "a.epub")
        #expect(page.html.contains("One") && !page.html.contains("Two") && page.notes == ["1 chapter couldn't be read and is missing."])
    }

    @Test func epubWithFixedPages() throws {
        let page = try EpubReader.read(book([("2.xhtml", "<meta name=\"viewport\" content=\"width=400, height=600\"/>", "<body><p>two</p></body>"), ("1.xhtml", "<meta name=\"viewport\" content=\"width=800,height=1200\"/>", "<body><p>one</p></body>")], meta: "<meta property=\"rendition:layout\">pre-paginated</meta>"), name: "a.epub")
        #expect(page.pageSize?.width == 600 && page.pageSize?.height == 900)
        #expect(page.html.components(separatedBy: "width:800px;height:1200px").count >= 3 && page.html.contains("scale(2.0000)"))
    }

    @Test func epubFontsAreReadAndProtectionIsRespected() throws {
        // The first 1040 bytes of a font are mixed with a hash of the book's number.
        #expect(SHA1.hash("abc").prefix(4) == [0xA9, 0x99, 0x3E, 0x36])
        let font = Data([0, 1, 0, 0]) + Data(repeating: 7, count: 2000), key = SHA1.hash("urn:uuid:1234")
        let hidden = Data(font.enumerated().map { $0.offset < 1040 ? $0.element ^ key[$0.offset % 20] : $0.element })
        func locked(_ path: String, _ way: String) -> (String, String) { ("META-INF/encryption.xml", "<encryption xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><EncryptedData><EncryptionMethod Algorithm=\"\(way)\"/><CipherData><CipherReference URI=\"\(path)\"/></CipherData></EncryptedData></encryption>") }
        let chapter = [("a.xhtml", "<style>@font-face{font-family:F;src:url(f.ttf)}</style>", "<body><p>x</p></body>")]
        let page = try EpubReader.read(book(chapter, files: ["OPS/f.ttf": hidden], extra: [locked("OPS/f.ttf", "http://www.idpf.org/2008/embedding")]), name: "a.epub")
        #expect(page.resources["fonts/1.ttf"] == font && page.html.contains("url('fonts/1.ttf')"))
        #expect(Sample.reason { _ = try EpubReader.read(book(chapter, extra: [locked("OPS/a.xhtml", "http://www.w3.org/2001/04/xmlenc#aes128-cbc")]), name: "a.epub") } == .protected)
        #expect(Sample.reason { _ = try EpubReader.read(Sample.zip([("a", "b")]), name: "a.epub") } == .damaged)
    }

    // MARK: Mails

    private func mail(_ s: String) throws -> EmailMessage { try EmailReader.read(Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8), name: "a.eml") }

    @Test func mailWithPicturesAndAttachments() throws {
        let png = Sample.png(6, 6)
        let m = try mail("""
        From: =?utf-8?B?SsO8cmdlbg==?= <j@example.com>
        To: a@example.com
        Subject: =?iso-8859-1?Q?Gr=FC=DFe?= =?iso-8859-1?Q?_an_alle?=
        Date: Tue, 03 Mar 2026 09:05:00 +0100 (CET)
        Content-Type: multipart/mixed; boundary="X"

        --X
        Content-Type: multipart/alternative; boundary=Y

        --Y

        plain version
        --Y
        Content-Type: multipart/related; boundary=Z

        --Z
        Content-Type: text/html; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        <html><head><style>p{color:red} .a{background:url(http://evil.example/x)}</style></head><body onload=3D"x()"><p>Hallo =C3=A9<p>zwei<img src=3D"cid:p1"><img src=3D"https://evil.example/t.gif"><script>alert(1)</script><a href=3D"javascript:x()">j</a></body></html>
        --Z
        Content-Type: image/png
        Content-ID: <p1>
        Content-Transfer-Encoding: base64

        \(png.base64EncodedString())
        --Z--
        --Y--
        --X
        Content-Type: text/csv
        Content-Disposition: attachment; filename*0*=utf-8''%C3%9Cbersicht; filename*1="_2.csv"
        Content-Transfer-Encoding: base64

        \(Data("a;b".utf8).base64EncodedString())
        --X--
        """)
        #expect(m.subject == "Grüße an alle" && m.date == Date(timeIntervalSince1970: 1_772_525_100))
        #expect(m.attachments.map(\.name) == ["Übersicht_2.csv"] && m.attachments.first?.data == Data("a;b".utf8))
        let html = m.body.html
        #expect(m.body.resources == ["media/1.png": png] && html.contains("<p>Hallo é</p><p>zwei<img src=\"media/1.png\">"))
        #expect(html.contains("Jürgen &lt;j@example.com&gt;") && html.contains(".mail-1 p{color:red}"))
        for bad in ["evil", "script", "onload", "plain version"] { #expect(!html.contains(bad), "\(bad)") }
    }

    @Test func plainMails() throws {
        let m = try mail("From: a@example.com\nSubject: Test\nContent-Type: text/plain; format=flowed\n\nThis line \ngoes on.\n> quoted\nsee https://example.com/?a=1&b=2.\n\nbegin 644 cat.txt\n#0V%T\n`\nend\n")
        let html = Sample.body(m.body)
        #expect(html.contains("This line goes on.") && html.contains("<blockquote>quoted") && html.contains("<a href=\"https://example.com/?a=1&amp;b=2\">https://example.com/?a=1&amp;b=2</a>."))
        #expect(m.attachments.first?.name == "cat.txt" && m.attachments.first?.data == Data("Cat".utf8) && m.date == nil)
    }

    @Test func attachedMailsAndUnsafeNames() throws {
        let m = try mail("From: a@example.com\nContent-Type: multipart/mixed; boundary=X\n\n--X\n\nhi\n--X\nContent-Type: message/rfc822\n\nSubject: Inner\n\nx\n--X\nContent-Disposition: attachment; filename=\"../../etc/passwd\"\n\n1\n--X\nContent-Disposition: attachment; filename=\"passwd\"\n\n2\n--X--\n")
        #expect(m.attachments.map(\.name) == ["Inner.eml", "passwd", "passwd 2"])
        #expect(Sample.body(m.body).contains("No subject"))
    }

    @Test func encryptedMailsAndOtherFiles() {
        #expect(Sample.reason { _ = try mail("From: a\nContent-Type: multipart/encrypted; boundary=X\n\n--X\n\nx\n--X--\n") } == .protected)
        #expect(Sample.reason { _ = try mail("From: a\nContent-Type: application/pkcs7-mime; smime-type=enveloped-data; name=smime.p7m\n\nxxxx\n") } == .protected)
        #expect(Sample.reason { _ = try mail("This is no mail at all\n\nreally") } == .damaged)
    }

    @Test func outlookMails() throws {
        let m = try EmailReader.read(Sample.quickMsg, name: "quick.msg")
        #expect(m.subject == "Test the content transformer" && Sample.body(m.body).contains("The quick brown fox jumps over the lazy dog") && m.body.html.contains("Kevin Roast"))
        #expect(m.date.map { Int($0.timeIntervalSince1970) } == 1_181_814_173)
        let u = try EmailReader.read(Sample.utf8Msg, name: "u.msg")
        #expect(u.subject == "Subject öäü Subject" && Sample.body(u.body).contains("HTML öäü"))
        // Outlook mails inside of others are written as normal mails and can be read again.
        let again = try EmailReader.read(OutlookMail.eml(m), name: "b.eml")
        #expect(again.subject == m.subject && abs(again.date?.timeIntervalSince(m.date ?? .distantPast) ?? 99) < 1 && Sample.body(again.body).contains("lazy dog"))
    }

    @Test func outlookKeepsHTMLInsideOfRTF() throws {
        let rtf = #"{\rtf1\ansi\ansicpg1252\fromhtml1 {\fonttbl{\f0 Arial;}}{\*\htmltag19 <html>}{\*\htmltag64 <p class=\{x\}>}\htmlrtf {\b\htmlrtf0 a < b \'e9\htmlrtf }\htmlrtf0 {\*\htmltag84 &nbsp;}\u8364?{\*\mhtmltag84 no}{\*\htmltag72 </p>}}"#
        #expect(OutlookMail.html(inside: Array(rtf.utf8)) == "<html><p class={x}>a &lt; b é&nbsp;€</p>")
        #expect(OutlookMail.html(inside: Array("{\\rtf1 x}".utf8)) == nil)
        // The example from Microsoft's description of the format.
        let packed: [UInt8] = [0x2D, 0, 0, 0, 0x2B, 0, 0, 0, 0x4C, 0x5A, 0x46, 0x75, 0xF1, 0xC5, 0xC7, 0xA7, 0x03, 0, 0x0A, 0, 0x72, 0x63, 0x70, 0x67, 0x31, 0x32, 0x35, 0x42, 0x32, 0x0A, 0xF3, 0x20, 0x68, 0x65, 0x6C, 0x09, 0, 0x20, 0x62, 0x77, 0x05, 0xB0, 0x6C, 0x64, 0x7D, 0x0A, 0x80, 0x0F, 0xA0]
        #expect(OutlookMail.unpack(Data(packed)).map { String(decoding: $0, as: UTF8.self) } == "{\\rtf1\\ansi\\ansicpg1252\\pard hello world}\r\n")
    }
}

/// Files that were cut or changed on the way must never crash the app or take forever.
@Suite struct BrokenFileTests {
    private struct Dice: RandomNumberGenerator { var x: UInt64; mutating func next() -> UInt64 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x } }
    private func damaged(_ d: Data, _ r: inout Dice) -> Data {
        var b = [UInt8](d)
        for _ in 0..<Int.random(in: 1...4, using: &r) where !b.isEmpty {
            let i = Int.random(in: 0..<b.count, using: &r)
            switch Int.random(in: 0..<5, using: &r) {
            case 0: b.removeSubrange(i...)
            case 1: b[i] ^= 1 << UInt8.random(in: 0..<8, using: &r)
            case 2: b.replaceSubrange(i..<min(i + 4, b.count), with: [255, 255, 255, 127])
            case 3: b.replaceSubrange(i..<min(i + 2, b.count), with: Array("-99999999999".utf8))
            default: let e = min(i + 200, b.count); b.insert(contentsOf: b[i..<e], at: i)
            }
        }
        return Data(b)
    }
    private func attack(_ name: String, _ d: Data, _ read: (Data) throws -> Void) {
        var r = Dice(x: 88_172_645_463_325_252)
        let parts = (try? ZipReader(d)).map { z in z.paths.map { ($0, z.optional($0) ?? Data()) } } ?? []
        for n in 0..<60 {
            var m = damaged(d, &r)
            // Inside of a ZIP file, checksums would find nearly all changes.
            if !parts.isEmpty, n % 4 != 0 {
                let w = ZipWriter(), hit = Int.random(in: 0..<parts.count, using: &r)
                for (i, p) in parts.enumerated() { w.add(p.0, i == hit ? damaged(p.1, &r) : p.1) }
                m = (try? w.finish()) ?? m
            }
            do { try read(m) } catch is FormatError {} catch { Issue.record("\(name): \(error)") }
        }
    }

    @Test func everyReaderSurvives() throws {
        typealias R = RichDocument.Run
        let doc = RichDocument(title: "T", blocks: [.heading(level: 1, [R("H")]), .paragraph([R("a b", bold: true, link: "https://example.com")], .left), .listItem([R("x")], ordered: true, level: 1), .table([[[R("1")], [R("2")]]], header: true), .image(id: "p", width: 20, height: 20)], images: ["p": Sample.png(4, 4)])
        attack("docx", try DocxWriter.write(doc)) { _ = try WordReader.read($0, name: "a.docx") }
        attack("pptx", try PptxWriter.write([SlideContent(width: 100, height: 80, background: Sample.png(4, 4), boxes: [.init(x: 1, y: 1, width: 50, height: 20, paragraphs: [[R("t")]])])], title: "x")) { _ = try SlidesReader.read($0, name: "a.pptx") }
        attack("epub", try EpubWriter.write(doc)) { _ = try EpubReader.read($0, name: "a.epub") }
        attack("rtf", try RTFWriter.write(doc)) { _ = try RTFReader.read($0, name: "a.rtf") }
        attack("md", try MarkdownWriter.write(doc)) { _ = try MarkdownReader.read($0, name: "a.md") }
        attack("msg", Sample.quickMsg) { _ = try EmailReader.read($0, name: "a.msg") }
        attack("eml", OutlookMail.eml(try EmailReader.read(Sample.quickMsg, name: "a.msg"))) { _ = try EmailReader.read($0, name: "a.eml") }
        attack("csv", CSVWriter.write([["a", "b"], ["1", "\"2\n3\""]])) { _ = try SheetReader.read($0, name: "a.csv") }
    }

    @Test func deepAndEndlessNesting() throws {
        let n = 20_000
        for s in [String(repeating: "[", count: n), String(repeating: "[a](", count: n), String(repeating: "![[", count: n) + String(repeating: "]]", count: n), String(repeating: ">", count: n), String(repeating: "*a ", count: n), String(repeating: "- ", count: 2000) + "x"] { _ = try MarkdownReader.read(Data(s.utf8), name: "a.md") }
        for s in [String(repeating: "<div>", count: n), String(repeating: "<table><tr><td>", count: n), "<style>" + String(repeating: "@media all{", count: n) + "</style>", String(repeating: "<!--", count: n)] {
            let page = try EmailReader.read(Data(("From: a\nContent-Type: text/html\n\n" + s).utf8), name: "a.eml").body.html
            #expect(page.components(separatedBy: "<div").count < 400)
        }
        #expect(Sample.reason { _ = try RTFReader.read(Data(("{\\rtf1 " + String(repeating: "{", count: n) + "deep").utf8), name: "a.rtf") } != nil)
        let xml = "<w:document xmlns:w=\"x\"><w:body>" + String(repeating: "<w:tbl><w:tr><w:tc>", count: n)
        #expect(Sample.reason { _ = try WordReader.read(Sample.zip([("word/document.xml", xml)]), name: "a.docx") } != nil)
    }

    /// The threads that tools run on only have half a megabyte for nested calls.
    @Test func nestingFitsOnSmallThreads() throws {
        func nest(_ a: String, _ n: Int, _ inner: String, _ b: String) -> String { String(repeating: a, count: n) + inner + String(repeating: b, count: n) }
        let office = "xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\""
        var work: [(String, () throws -> Void)] = []
        for n in [30, 100, 200, 400, 2000] {
            for (a, b) in [("<w:tbl><w:tr><w:tc>", "</w:tc></w:tr></w:tbl>"), ("<w:sdt><w:sdtContent>", "</w:sdtContent></w:sdt>"), ("<w:p><w:r><w:pict><v:group><v:shape><v:textbox><w:txbxContent>", "</w:txbxContent></v:textbox></v:shape></v:group></w:pict></w:r></w:p>")] {
                let d = try Sample.zip([("word/document.xml", "<w:document xmlns:w=\"w\" xmlns:v=\"v\"><w:body>" + nest(a, n, "<w:p><w:r><w:t>x</w:t></w:r></w:p>", b) + "</w:body></w:document>")])
                work.append(("word \(n) \(a)", { _ = try WordReader.read(d, name: "a.docx") }))
            }
            for (a, b) in [("<text:list><text:list-item>", "</text:list-item></text:list>"), ("<table:table><table:table-row><table:table-cell>", "</table:table-cell></table:table-row></table:table>"), ("<text:section>", "</text:section>"), ("<draw:g>", "</draw:g>"), ("<text:p><draw:frame><draw:text-box>", "</draw:text-box></draw:frame></text:p>"), ("<text:span>", "</text:span>")] {
                let d = try Sample.zip([("mimetype", "application/vnd.oasis.opendocument.text"), ("content.xml", "<office:document-content \(office)><office:body><office:text>" + nest(a, n, "<text:p>x</text:p>", b) + "</office:text></office:body></office:document-content>")])
                work.append(("open \(n) \(a)", { _ = try ODFReader.read(d, name: "a.odt") }))
            }
            let slide = try Sample.zip([("ppt/presentation.xml", "<p:presentation xmlns:p=\"p\" xmlns:r=\"r\"><p:sldIdLst><p:sldId r:id=\"a\"/></p:sldIdLst><p:sldSz cx=\"9144000\" cy=\"5143500\"/></p:presentation>"), ("ppt/_rels/presentation.xml.rels", "<Relationships><Relationship Id=\"a\" Type=\"x/slide\" Target=\"s.xml\"/></Relationships>"), ("ppt/s.xml", "<p:sld xmlns:p=\"p\" xmlns:a=\"a\"><p:cSld><p:spTree>" + nest("<p:grpSp>", n, "<p:sp><p:spPr/><p:txBody><a:p><a:r><a:t>x</a:t></a:r></a:p></p:txBody></p:sp>", "</p:grpSp>") + "</p:spTree></p:cSld></p:sld>")])
            work.append(("slides \(n)", { _ = try SlidesReader.read(slide, name: "a.pptx") }))
            work.append(("markdown \(n)", { _ = try MarkdownReader.read(Data((String(repeating: "> - ", count: n) + String(repeating: "[*", count: n) + "x" + String(repeating: "*](https://a.example)", count: n)).utf8), name: "a.md") }))
            work.append(("rtf \(n)", { _ = try RTFReader.read(Data(("{\\rtf1 " + nest("{", n, "\\intbl\\itap\(n) x\\nestcell{\\*\\nesttableprops\\trowd\\cellx100\\nestrow}", "}") + "\\par}").utf8), name: "a.rtf") }))
            work.append(("mail \(n)", { _ = try EmailReader.read(Data(("Subject: x\n" + (0..<n).map { "Content-Type: multipart/mixed; boundary=b\($0)x\n\n--b\($0)x\n" }.joined() + "\nx").utf8), name: "a.eml") }))
        }
        for (name, one) in work {
            let done = DispatchSemaphore(value: 0)
            let thread = Thread { if ProcessInfo.processInfo.environment["NAMES"] != nil { FileHandle.standardError.write(Data((name + "\n").utf8)) }; do { try one() } catch {}; done.signal() }
            thread.stackSize = 512 << 10
            thread.start()
            #expect(done.wait(timeout: .now() + 60) == .success, "\(name) takes too long")
        }
    }
}
