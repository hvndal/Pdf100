import Foundation
import Testing
@testable import FormatKit

@Suite struct ArchiveTests {
    private func file(_ d: Data, _ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try d.write(to: url)
        return url
    }

    @Test func deflateRoundTrips() throws {
        var x: UInt32 = 7
        let noise = Data((0..<70_000).map { _ in x = x &* 1_103_515_245 &+ 12345; return UInt8(x >> 16 & 255) })
        for d in [Data(), Data([1]), Data(repeating: 65, count: 200_000), noise, Data(String(repeating: "The quick brown fox. ", count: 5000).utf8)] {
            #expect(try Deflate.inflate(Deflate.deflate(d), limit: 1 << 20) == d)
        }
        #expect(Deflate.deflate(Data(repeating: 65, count: 200_000)).count < 1000)
        // "hello hello hello", packed by zlib.
        #expect(try Deflate.inflate(Data([0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x57, 0xC8, 0x40, 0x90, 0x00]), limit: 100) == Data("hello hello hello".utf8))
        #expect(CRC32.of(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func zipRoundTripsNamesAndData() throws {
        let w = ZipWriter()
        w.add("mimetype", Data("x/y".utf8), compress: false)
        w.add("Ordner/Übersicht 日本.txt", Data(repeating: 66, count: 5000))
        w.add("../../evil.txt", Data([1]))
        w.add("a.txt", Data([1])); w.add("a.txt", Data([2]))
        let d = try w.finish(), r = try ZipReader(d)
        #expect(d[30..<38].elementsEqual(Data("mimetype".utf8)) && d[8] == 0)
        #expect(try r.data("Ordner/Übersicht 日本.txt") == Data(repeating: 66, count: 5000))
        #expect(try r.data("MIMETYPE") == Data("x/y".utf8))
        #expect(r.paths.count == 5 && !r.paths.contains { $0.contains("..") } && Set(r.paths).count == 5)
        #expect(Sample.reason { _ = try r.data("nothing") } != nil)
    }

    @Test func zipRefusesPasswordsBombsAndDamage() throws {
        let w = ZipWriter()
        w.add("a.txt", Data(repeating: 65, count: 100_000))
        var d = try w.finish()
        for cut in [0, 1, 10, 30, d.count / 2, d.count - 1] { #expect(Sample.reason { _ = try ZipReader(d.prefix(cut)).data("a.txt") } == .damaged) }
        // One changed byte of the content is found by the checksum.
        var bad = d
        bad[40] ^= 0x10
        #expect(Sample.reason { _ = try ZipReader(bad).data("a.txt") } == .damaged)
        // A bomb: the directory says that 100 bytes become 3 GB.
        var bomb = d
        let directory = try #require(d.range(of: Data([0x50, 0x4B, 1, 2])))
        for (i, b) in [0xFF, 0xFF, 0xFF, 0xBF].enumerated() { bomb[directory.lowerBound + 24 + i] = UInt8(b) }
        #expect(Sample.reason { _ = try ZipReader(bomb).data("a.txt") } != nil)
        d[6] |= 1; d[directory.lowerBound + 8] |= 1
        #expect(Sample.reason { _ = try ZipReader(d).data("a.txt") } == .protected)
    }

    @Test func rarFilesOpen() throws {
        let four = try RarReader.entries(file(Sample.rar4, "a.rar"))
        #expect(four.map(\.path) == ["test.txt", "testdir/test.txt"] && four.allSatisfy { $0.data == Data("test text document\r\n".utf8) })
        let five = try RarReader.entries(file(Sample.rar5, "b.rar"))
        #expect(five.map(\.path) == ["test.bin"] && CRC32.of(five[0].data) == 2_093_641_933)
        #expect(try RarReader.entries(file(Sample.rarUnicode, "c.rar")).first?.path == "👋🌎.txt")
        for locked in [Sample.rarLocked, Sample.rarLocked4] { #expect(Sample.reason { _ = try RarReader.entries(file(locked, "d.rar")) } == .protected) }
        #expect(Sample.reason { _ = try RarReader.entries(file(Data("nothing".utf8), "e.rar")) } == .damaged)
        #expect(Sample.reason { _ = try RarReader.entries(file(Sample.rar5.prefix(200), "f.rar")) } == .damaged)
    }

    @Test func rarFilesUnpackToDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try file(Sample.rar4, "a.rar"), files = try RarReader.extract(url, to: folder)
        #expect(try files.map(\.path) == RarReader.entries(url).map(\.path) && files.map { try Data(contentsOf: $0.file) } == RarReader.entries(url).map(\.data))
        #expect(files.allSatisfy { $0.file.deletingLastPathComponent().path == folder.path })
    }

    @Test func textIsDecoded() {
        #expect(TextDecoding.string(Data("Grüße".utf8)) == "Grüße")
        #expect(TextDecoding.string(Data([0xEF, 0xBB, 0xBF, 0x41])) == "A")
        #expect(TextDecoding.string(Data([0xFF, 0xFE, 0x41, 0, 0xAC, 0x20])) == "A€" && TextDecoding.string(Data([0xFE, 0xFF, 0, 0x41, 0x20, 0xAC])) == "A€")
        #expect(TextDecoding.string(Data([0x47, 0x72, 0xFC, 0xDF, 0x65, 0x20, 0x80])) == "Grüße €")
        #expect(TextDecoding.string(Data("äöü".utf8) + Data([0xC3]), charset: "utf-8").hasPrefix("äöü"))
        #expect(TextDecoding.string(Data([0xCF, 0xF0, 0xE8]), charset: "windows-1251") == "При")
    }

    @Test func olderAlphabetsAreRecognized() throws {
        // Files that don't name their alphabet, as Excel saves them. The numbers are those of Core Foundation.
        let samples: [(code: UInt, text: String)] = [
            (0x502, "Имя;Город;Сумма\r\nИван Петров;Москва;100"), (0x502, "Назва;Місто\nОлена Шевченко;Львів"), (0xA02, "Привет, мир. Это простой текст на русском языке."),
            (0x501, "Imię;Miasto\nŁukasz Żółć;Łódź"), (0x501, "Jméno;Město\nJiří Dvořák;Plzeň"), (0x501, "Név;Város\nKovács Győző;Győr"),
            (0x503, "Όνομα;Πόλη\nΓιώργος Παπαδόπουλος;Αθήνα"), (0x504, "Ad;Şehir\nAyşe Yılmaz;Iğdır\nGökhan Çağlar;İstanbul"), (0x505, "שם;עיר;סכום\nדוד כהן;תל אביב;100"),
            (0x506, "الاسم;المدينة;المبلغ\nمحمد علي;القاهرة;100"), (0x507, "Vardas;Miestas\nŽydrūnas Šimkus;Šiauliai\nGintarė Vaičiūnė;Panevėžys"),
            (0x421, "你好，世界。这是一个简单的中文文本。"), (0x423, "姓名,城市,金額\n陳小明,台北市,100\n王美麗,高雄市,20"), (0x422, "이름,도시,금액\n김철수,서울,100\n이영희,부산,20"),
        ]
        for (code, text) in samples {
            let data = text.data(using: String.Encoding(rawValue: 0x8000_0000 | code))
            guard let data else { Issue.record("can't write \(text)"); continue }
            #expect(TextDecoding.string(data) == text)
        }
        let japanese = "名前,住所,金額\n山田太郎,東京都新宿区,100\nさとう花子,大阪市,20".data(using: .shiftJIS)
        #expect(japanese.map { TextDecoding.string($0) } == "名前,住所,金額\n山田太郎,東京都新宿区,100\nさとう花子,大阪市,20")
        // Western text stays as it is.
        for text in ["Müller;Gänseweg 5;100 m²\nGroß;Köln;20 m³", "Café", "¿Qué tal? ¡Mañana! 1ª planta", "Søren;Århus", "He said “hello” – it’s £5", "São Paulo, ações, coração"] {
            let data = try #require(text.data(using: .windowsCP1252))
            #expect(TextDecoding.string(data) == text && TextDecoding.note(data) == nil)
        }
        // A guess is said to be one, unless it is the language of the phone.
        let russian = try #require("Имя;Город;Сумма".data(using: .windowsCP1251))
        #expect(!TextGuess.codePage(russian, language: "en-US").isSure && TextGuess.codePage(russian, language: "ru-RU").isSure)
    }

    @Test func oneBrokenLetterDoesNotSpoilTheRest() {
        // A file that was cut in the middle of a letter
        let cut = Data(String(repeating: "Größe über Straße\n", count: 3).utf8) + Data([0xC3])
        #expect(TextDecoding.string(cut) == String(repeating: "Größe über Straße\n", count: 3) + "\u{FFFD}")
        #expect(TextDecoding.note(cut)?.contains("damaged") == true && TextDecoding.note(Data("Größe".utf8)) == nil)
    }

    @Test func iWorkPreviews() throws {
        let small = Sample.png(10, 10), large = Sample.png(40, 60), pdf = Data("%PDF-1.4 test".utf8)
        let new = try file(Sample.zip([("Index/Document.iwa", "x")], ["preview.jpg": large, "preview-micro.jpg": small]), "a.pages")
        guard case .image(let picture) = try IWorkReader.preview(new) else { Issue.record("no picture"); return }
        #expect(picture == large)
        let old = try file(Sample.zip([("index.apxl", "x")], ["QuickLook/Preview.pdf": pdf, "QuickLook/Thumbnail.jpg": small]), "b.key")
        guard case .pdf(let d) = try IWorkReader.preview(old) else { Issue.record("no PDF"); return }
        #expect(d == pdf)
        // The same as a folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".numbers")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("QuickLook"), withIntermediateDirectories: true)
        try pdf.write(to: folder.appendingPathComponent("QuickLook/Preview.pdf"))
        try Data().write(to: folder.appendingPathComponent("Index.zip"))
        guard case .pdf = try IWorkReader.preview(folder) else { Issue.record("no PDF in the folder"); return }
        #expect(Sample.reason { _ = try IWorkReader.preview(file(Sample.zip([("Index.zip", "x"), (".iwph", "x")]), "c.pages")) } == .protected)
        #expect(Sample.reason { _ = try IWorkReader.preview(file(Sample.zip([("Index.zip", "x")]), "d.pages")) } == .unsupported)
        #expect(Sample.reason { _ = try IWorkReader.preview(file(Data("x".utf8), "e.pages")) } == .damaged)
    }
}
