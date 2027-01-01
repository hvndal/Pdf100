import CoreGraphics
import CoreML
import Foundation
import os
import PDFKit
import QPDFKit
import Testing
import ToolModel
import Vision
@testable import PDFTools

/// Builds files for the scan, protection and compression tests, and runs those tools.
enum ScanFixture {
    struct Text { var words: String; var x, y, size: Double /* y from the top */ }

    static let letter: [Text] = [
        Text(words: "Lease agreement", x: 60, y: 90, size: 26),
        Text(words: "This lease is made on 14 March 2026 between the owner", x: 60, y: 150, size: 14),
        Text(words: "of the house and the person who will live there. Rent is", x: 60, y: 172, size: 14),
        Text(words: "transferred on the first day of the month. It covers water,", x: 60, y: 194, size: 14),
        Text(words: "heating and the garden behind the building.", x: 60, y: 216, size: 14),
        Text(words: "The keys must be returned when the lease ends. Any damage", x: 60, y: 260, size: 14),
        Text(words: "is repaired by the person who caused it, and both sides", x: 60, y: 282, size: 14),
        Text(words: "agree to talk before they write letters.", x: 60, y: 304, size: 14),
    ]

    /// A page of real text for each entry.
    static func document(_ pages: [[Text]], width: Double = 500, height: Double = 700) throws -> QPDFDocument {
        let document = QPDFDocument()
        let tree = try #require(document.root["/Pages"])
        for texts in pages {
            var content = "BT\n"
            for t in texts {
                let safe = t.words.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
                content += "/F1 \(t.size) Tf 1 0 0 1 \(t.x) \(height - t.y) Tm (\(safe)) Tj\n"
            }
            let page = document.makeIndirect(try document.parse("<< /Type /Page /MediaBox [0 0 \(width) \(height)] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>"))
            page["/Contents"] = document.newStream(Data((content + "ET").utf8))
            page["/Parent"] = tree
            tree["/Kids"]?.append(page)
            tree["/Count"] = document.newInt((tree["/Count"]?.int ?? 0) + 1)
        }
        // Reopening refreshes the page list.
        return try QPDFDocument(data: document.write())
    }
    static func save(_ document: QPDFDocument, name: String = "Sample", _ options: QPDFWriteOptions = QPDFWriteOptions()) throws -> InputFile {
        let url = try Fixture.folder().appendingPathComponent("\(name).pdf")
        try document.write(to: url, options)
        return InputFile(url: url)
    }

    /// The first page of a text document as a picture, turned by `tilt` degrees counterclockwise and then by quarter turns clockwise.
    static func picture(_ texts: [Text] = letter, dpi: Double = 150, tilt: Double = 0, quarters: Int = 0, width: Double = 500, height: Double = 700) throws -> CGImage {
        let image = try with(document([texts], width: width, height: height).write()) { page in
            try #require(PageImage.context(page, dpi: dpi, gray: true, turn: tilt * .pi / 180).makeImage())
        }
        return try #require(ScanPagesRunner.rotate(image, quarters))
    }
    /// A PDF whose pages are only pictures, like a scan.
    static func scan(_ images: [CGImage], dpi: Double = 150, name: String = "Scan") throws -> InputFile {
        let sizes = images.map { (Double($0.width) / dpi * 72, Double($0.height) / dpi * 72) }
        let document = try document(images.map { _ in [] })
        for (i, image) in images.enumerated() {
            let page = document.page(i)
            page["/MediaBox"] = document.newArray(numbers: [0, 0, sizes[i].0, sizes[i].1])
            let picture = try PageRebuild.stream(image, quality: 0.8, in: document)
            let label = document.addResource(picture, category: "/XObject", prefix: "Im", toPage: i)
            page["/Contents"] = document.newStream(Data("q \(sizes[i].0) 0 0 \(sizes[i].1) 0 0 cm \(label) Do Q".utf8))
        }
        return try save(document, name: name)
    }

    /// Runs one of the tools of this group directly.
    static func run(_ id: ToolID, _ files: [InputFile], _ options: [String: OptionValue] = [:], payload: ToolPayload = .none) async throws -> ToolResult {
        let tool = try #require(Catalog.tool(id))
        var values = OptionValues(defaultsFor: tool)
        for (k, v) in options { values[k] = v }
        let runner = try #require(runners.first { $0.tools.contains(id) })
        return try await runner.init().run(ToolJob(tool: id, files: files, options: values, payload: payload, directory: Fixture.folder()))
    }
    static let runners: [any ToolRunner.Type] = [OCRRunner.self, ScanPagesRunner.self, ScanSplitRunner.self, AutoRenameRunner.self, PasswordRunner.self, PrivacyRunner.self, InspectRunner.self, CompressRunner.self, RepairRunner.self]

    /// Gives access to a page while keeping its document alive, which pages don't do themselves.
    static func with<T>(_ data: Data, page: Int = 0, _ body: (PDFPage) throws -> T) throws -> T {
        let document = try PDFSource.document(data)
        return try withExtendedLifetime(document) { try body(#require(document.page(at: page))) }
    }
    static func with<T>(_ url: URL, page: Int = 0, _ body: (PDFPage) throws -> T) throws -> T { try with(Data(contentsOf: url), page: page, body) }
    static func words(_ url: URL, page: Int = 0) throws -> String {
        let text = try with(url, page: page) { $0.string ?? "" }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func map(_ url: URL, page: Int = 0, side: Double = 1000) throws -> GrayMap {
        try with(url, page: page) { try PageImage.map($0, side: side) }
    }
    static func title(_ body: () async throws -> Void) async -> String? {
        do { try await body(); return nil } catch let e as ToolError { return e.title } catch { return "\(error)" }
    }
}

/// Whether this machine can read text in pictures at all. Asks Vision directly and in several ways, so a mistake in `OCR` still fails the tests.
enum VisionProbe {
    struct Outcome: Sendable {
        /// `ran` is true if Vision gave any answer without an error, even an empty one.
        var works = false, ran = false, lines: [String] = []
        var text: String { lines.map { "PROBE package, \($0)" }.joined(separator: "\n") }
    }
    static var outcome: Outcome { get async { await task.value } }

    private static let task = Task.detached { () -> Outcome in
        let (answers, send) = AsyncStream.makeStream(of: Outcome.self)
        DispatchQueue(label: "probe").async { send.yield(look()) }
        DispatchQueue(label: "probe.clock").asyncAfter(deadline: .now() + 120) { send.yield(Outcome(lines: ["Vision gave no answer in 120 seconds"])) }
        for await answer in answers { return answer }
        return Outcome()
    }
    private static func look() -> Outcome {
        var out = Outcome(lines: ["\(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) cores"])
        let word = ScanFixture.Text(words: "Garden window", x: 40, y: 120, size: 50)
        guard let image = try? ScanFixture.picture([word], width: 500, height: 200) else { out.lines.append("the test picture couldn't be drawn"); return out }
        let ways: [(name: String, fast: Bool, finds: Bool, processor: Bool, revision: Int?)] = [
            ("accurate", false, true, false, nil), ("accurate on the processor", false, true, true, nil), ("accurate in English on the processor", false, false, true, nil),
            ("older model on the processor", false, false, true, VNRecognizeTextRequestRevision2), ("fast on the processor", true, false, true, nil),
        ]
        for way in ways {
            let start = Date()
            do {
                let request = VNRecognizeTextRequest()
                if let revision = way.revision { request.revision = revision }
                request.recognitionLevel = way.fast ? .fast : .accurate
                request.usesLanguageCorrection = way.finds
                request.automaticallyDetectsLanguage = way.finds
                if !way.finds { request.recognitionLanguages = ["en-US"] }
                if way.processor {
                    for (stage, devices) in try request.supportedComputeStageDevices {
                        let processor = devices.first { if case .cpu = $0 { return true } else { return false } }
                        if let processor { request.setComputeDevice(processor, for: stage) } else { out.lines.append("\(way.name): \(stage.rawValue) has no processor") }
                    }
                }
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                out.ran = true
                let found = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                if found.lowercased().contains("garden") { out.works = true }
                out.lines.append("\(way.name): read \"\(found)\" in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            } catch {
                let e = error as NSError
                out.lines.append("\(way.name): failed in \(Int(Date().timeIntervalSince(start) * 1000)) ms, domain \(e.domain), code \(e.code), \(e.localizedDescription), \(String(reflecting: error))".replacingOccurrences(of: "\n", with: " "))
            }
        }
        return out
    }
}

extension Trait where Self == ConditionTrait {
    /// For tests that can only pass where Vision works. `thisMachineCanReadText` says so when it doesn't.
    static var needsVision: Self { .enabled("Vision can't read text on this machine") { await VisionProbe.outcome.works } }
}

@Suite(.serialized) struct ScanTests {
    /// The menu must not offer a language this system can't read. The store texts name the same languages.
    @Test func everyLanguageInTheMenuCanBeRead() throws {
        let known = try VNRecognizeTextRequest().supportedRecognitionLanguages()
        print("READS|" + known.joined(separator: " "))
        let tool = try #require(Catalog.tool("ocr")), menu = try #require(tool.options.first { $0.id == "language" })
        guard case let .menu(choices) = menu.kind else { Issue.record("The language is not a menu"); return }
        #expect(choices.count > 20)
        for c in choices where c.id != "auto" { #expect(known.contains(c.id), "\(c.title) is offered but can't be read") }
    }

    typealias F = ScanFixture

    // MARK: Text recognition

    @Test func thisMachineCanReadText() async throws {
        let probe = await VisionProbe.outcome
        print(probe.text)
        guard !probe.works else { return }
        withKnownIssue("Vision can't read text on this machine, so the tests that need it were left out") { Issue.record("\(probe.text)") }
        // The tool must say so in plain words. It isn't the file's fault.
        let scan = try F.scan([F.picture()])
        let title = await F.title { _ = try await F.run("ocr-text", [scan]) }
        // Where Vision answers but never sees a word, the tool can't know more than that either.
        let plain = ["The text couldn't be read", "Reading the text took too long"] + (probe.ran ? ["No text found"] : [])
        #expect(plain.contains(title ?? ""), "\(title ?? "no error")\n\(probe.text)")
    }

    /// Vision needs some of Swift's threads for itself, so more readings than there are threads used to wait for each other forever.
    @Test(.needsVision) func manyReadingsAtOnceAllFinish() async throws {
        let scan = try F.scan([F.picture()]), count = ProcessInfo.processInfo.activeProcessorCount * 3
        let texts = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<count { group.addTask { try await F.run("ocr-text", [scan]).text ?? "" } }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        #expect(texts.count == count && texts.allSatisfy { $0.lowercased().contains("lease agreement") })
    }

    private struct Late: Error {}
    private struct Busy: Error {}

    @Test func slowWorkRunsOneByOneAndHoldsNoThread() async throws {
        let slow = SlowWork("test.one", limit: 20, late: Late()), running = OSAllocatedUnfairLock(initialState: 0)
        // Far more than there are threads. Each looks whether another one runs at the same time.
        let alone = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<60 {
                group.addTask {
                    try await slow.run { turn in
                        try turn.step {}
                        let first = running.withLock { n in n += 1; return n == 1 }
                        usleep(2000)
                        running.withLock { n in n -= 1 }
                        return first
                    }
                }
            }
            return try await group.reduce(into: [Bool]()) { $0.append($1) }
        }
        #expect(alone.count == 60 && alone.allSatisfy { $0 })
        await #expect(throws: Busy.self) { try await slow.run { _ -> Int in throw Busy() } }
    }

    @Test func slowWorkStopsWhenCancelled() async throws {
        let slow = SlowWork("test.stop", limit: 20, late: Late()), stopped = DispatchSemaphore(value: 0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let running = Task {
            try await slow.run { turn -> Int in
                try turn.step { stopped.signal() }
                start.yield()
                _ = stopped.wait(timeout: .now() + 10)
                try turn.check()
                return 1
            }
        }
        for await _ in started { break }
        let waiting = Task { try await slow.run { _ in 2 } }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        running.cancel()
        await #expect(throws: CancellationError.self) { try await running.value }
        #expect(try await slow.run { _ in 3 } == 3)
    }

    @Test func slowWorkGivesUpOnAStepThatHangs() async throws {
        let slow = SlowWork("test.late", limit: 1, late: Late()), end = DispatchSemaphore(value: 0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let stuck = Task { try await slow.run { turn -> Int in try turn.step {}; start.yield(); end.wait(); return 1 } }
        for await _ in started { break }
        let waiting = Task { try await slow.run { _ in 2 } }
        await #expect(throws: Late.self) { try await stuck.value }
        await #expect(throws: Late.self) { try await waiting.value }
        await #expect(throws: Late.self) { try await slow.run { _ in 3 } }
        // It works again once the step has returned after all.
        end.signal()
        var last: Int?
        for _ in 0..<200 where last == nil { last = try? await slow.run { _ in 4 }; try await Task.sleep(for: .milliseconds(10)) }
        #expect(last == 4)
    }

    @Test func waitingInPlaceLeavesAThreadFree() async throws {
        let slow = SlowWork("test.place", limit: 20, late: Late(), places: 1), end = DispatchSemaphore(value: 0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let first = Task.detached { try slow.runInPlace(busy: Busy()) { turn -> Int in try turn.step {}; start.yield(); end.wait(); return 1 } }
        for await _ in started { break }
        let second = Task.detached { try slow.runInPlace(busy: Busy()) { _ in 2 } }
        await #expect(throws: Busy.self) { try await second.value }
        end.signal()
        #expect(try await first.value == 1)
        #expect(try await Task.detached { try slow.runInPlace(busy: Busy()) { _ in 3 } }.value == 3)
    }

    @Test func fallsBackToThePersonsOwnLanguages() {
        let known = ["en-US", "fr-FR", "de-DE", "pt-BR", "zh-Hans", "zh-Hant"]
        #expect(OCR.own(["en-DE", "de-DE", "en-US"], known: known) == ["en-US", "de-DE"])
        #expect(OCR.own(["zh-Hant-TW", "nl-NL", "fr-CA"], known: known) == ["zh-Hant", "fr-FR"])
        #expect(OCR.own(["ru-RU", "en-US"], known: known).isEmpty)
    }

    @Test(.needsVision) func scanBecomesSearchableOnUprightAndTurnedPages() async throws {
        let file = try F.scan([F.picture(), F.picture(quarters: 1)])
        // The second page is stored sideways and turned back by the viewer.
        let document = try PDFSource.structure(file)
        document.page(1)["/Rotate"] = document.newInt(270)
        let turned = try F.save(document)
        #expect(try F.words(turned.url).isEmpty)
        let out = try await F.run("ocr", [turned])
        let url = try #require(out.files.first)
        for page in 0..<2 {
            // Spaces are left out, because recognizers don't always agree on them.
            let text = try F.words(url, page: page).lowercased().replacingOccurrences(of: " ", with: "")
            #expect(text.contains("leaseagreement") && text.contains("march2026") && text.contains("building"), "page \(page): \(text)")
            // The words must lie on their pictures: look for the heading only where it is printed.
            let found = try F.with(url, page: page) { p in
                let r = p.uprightGeometry.pageRect(left: 50, top: 60, width: 230, height: 45)
                return p.selection(for: CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1]))?.string ?? ""
            }
            #expect(found.lowercased().contains("agreement") && !found.contains("owner"), "page \(page): \(found)")
        }
        // Nothing visible changed.
        let before = try F.map(turned.url), after = try F.map(url)
        #expect(zip(before.pixels, after.pixels).allSatisfy { abs(Int($0) - Int($1)) < 8 })
        // A second run finds the text and does nothing.
        #expect(try await F.run("ocr", [InputFile(url: url)]).message.contains("already"))
        // Reading again replaces the words and doesn't double them.
        let again = try await F.run("ocr", [InputFile(url: url)], ["skipText": .bool(false)])
        let text = try F.words(#require(again.files.first)).lowercased()
        #expect(text.components(separatedBy: "heating").count == 2, "\(text)")
    }

    @Test func textLayerKeepsEveryScript() throws {
        let document = try F.document([[]])
        let layer = try TextLayer(document)
        let samples = ["Grüße aus Köln", "漢字とかな", "한국어 문장", "Привет мир", "नमस्ते दुनिया", "👍🏽 ok"]
        for (n, s) in samples.enumerated() {
            let y = 0.9 - Double(n) * 0.1
            var x = 0.1
            let words = s.split(separator: " ").map { part -> OCRWord in
                let width = Double(part.count) * 0.025
                defer { x += width + 0.02 }
                return OCRWord(text: String(part), quad: OCRQuad(CGRect(x: x, y: y, width: width, height: 0.03)))
            }
            try layer.add([OCRLine(text: s, confidence: 1, quad: OCRQuad(CGRect(x: 0.1, y: y, width: x - 0.12, height: 0.03)), words: words)], toPage: 0)
        }
        layer.finish()
        let url = try F.save(document).url
        let text = try F.words(url)
        for s in samples { #expect(text.contains(s), "\(s) in \(text)") }
    }

    @Test func arabicIsStoredTheWayItIsPrinted() {
        #expect(TextLayer.visualOrder("سنة").joined() == "ةنس")
        #expect(TextLayer.visualOrder("(2026)ab").joined() == "ab)2026(")
        #expect(TextLayer.visualOrder("ל-12:30").joined() == "12:30-ל")
    }

    @Test func textFromRealPages() async throws {
        let real = try F.save(F.document([F.letter]), name: "Real")
        let out = try await F.run("ocr-text", [real])
        let text = try #require(out.text)
        #expect(text.contains("between the owner of the house and the person who will live there. Rent is transferred"), "\(text)")
        #expect(text.contains("Lease agreement\n"))
        let saved = try #require(out.files.first)
        #expect(saved.lastPathComponent == "Real.txt")
        #expect(try String(contentsOf: saved, encoding: .utf8) == text)
    }

    @Test(.needsVision) func textFromScansAndPhotos() async throws {
        let photo = try Fixture.folder().appendingPathComponent("Photo.png")
        try ImageCodec.encode(F.picture(), as: .png).write(to: photo)
        let both = try await F.run("ocr-text", [F.scan([F.picture()]), InputFile(url: photo)])
        let joined = try #require(both.text)
        #expect(joined.contains("Scan\n\n") && joined.contains("Photo\n\n"))
        #expect(joined.lowercased().components(separatedBy: "lease agreement").count == 3)
        let white = try F.scan([F.picture([])])
        #expect(await F.title { _ = try await F.run("ocr-text", [white]) } == "No text found")
    }

    @Test func columnsParagraphsAndLists() {
        typealias L = TextFlow.Line
        var lines = [L(text: "A heading over both columns", left: 50, top: 40, width: 480, height: 14)]
        for i in 0..<5 {
            lines.append(L(text: "left\(i)", left: 50, top: 80 + Double(i) * 14, width: 220, height: 10))
            lines.append(L(text: "right\(i)", left: 310, top: 80 + Double(i) * 14, width: 220, height: 10))
        }
        #expect(TextFlow.text(lines) == "A heading over both columns\n\nleft0 left1 left2 left3 left4\n\nright0 right1 right2 right3 right4")
        let table = [L(text: "Bread", left: 50, top: 50, width: 60, height: 10), L(text: "2.50", left: 400, top: 50, width: 30, height: 10),
                     L(text: "Milk", left: 50, top: 66, width: 50, height: 10), L(text: "1.10", left: 400, top: 66, width: 30, height: 10)]
        #expect(TextFlow.text(table) == "Bread\t2.50\nMilk\t1.10")
        let joined = [L(text: "This para-", left: 50, top: 50, width: 200, height: 10), L(text: "graph goes on", left: 50, top: 64, width: 200, height: 10),
                      L(text: "• one", left: 50, top: 78, width: 60, height: 10), L(text: "• two", left: 50, top: 92, width: 60, height: 10)]
        #expect(TextFlow.text(joined) == "This paragraph goes on\n• one\n• two")
        #expect(TextFlow.join("漢字", "かな") == "漢字かな")
        #expect(TextFlow.text([]) == "")
    }

    /// Long lines on a tilted photo reach much higher than short ones, which broke sentences and joined paragraphs.
    @Test(arguments: [-4.0, 0.0, 2.4, 90.0]) func tiltedLettersKeepTheirParagraphs(_ tilt: Double) {
        let a = tilt * .pi / 180
        func line(_ text: String, _ y: Double, _ width: Double) -> OCRLine {
            func corner(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: (x * cos(a) - y * sin(a)) / 600, y: 1 - (x * sin(a) + y * cos(a)) / 800) }
            return OCRLine(text: text, confidence: 1, quad: OCRQuad(topLeft: corner(60, y), topRight: corner(60 + width, y), bottomRight: corner(60 + width, y + 16), bottomLeft: corner(60, y + 16)), words: [])
        }
        let lines = [line("The beans are up, and the lupins are", 100, 450), line("thinking about it.", 124, 100), line("It has not been tuned since the flood.", 157, 460),
                     line("Come in June, for the trout do not", 190, 440), line("know you yet.", 214, 80)]
        #expect(OCRRunner.flow(lines, width: 600, height: 800) == "The beans are up, and the lupins are thinking about it.\n\nIt has not been tuned since the flood.\n\nCome in June, for the trout do not know you yet.")
    }

    // MARK: Turning and straightening

    @Test(.needsVision) func sidewaysPagesAreTurnedUpright() async throws {
        let blank = try F.picture([])
        let file = try F.scan([F.picture(), F.picture(quarters: 1), F.picture(quarters: 2), F.picture(quarters: 3), blank])
        let out = try await F.run("auto-rotate", [file])
        let document = try QPDFDocument(url: #require(out.files.first))
        #expect((0..<5).map { document.geometry(ofPage: $0).rotation } == [0, 270, 180, 90, 0])
        #expect(out.message == "Turned 3 pages upright.")
        #expect(out.notes.isEmpty, "\(out.notes)")
    }

    @Test func theVoteNeedsAClearWinner() {
        func r(_ w: Double) -> UprightVote.Reading { .init(weight: w, characters: Int(w)) }
        #expect(UprightVote.decide([r(5), r(80), r(10), r(2)]) == 1)
        #expect(UprightVote.decide([r(40), r(2), r(38), r(2)]) == nil)
        #expect(UprightVote.decide([r(3), r(0), r(0), r(0)]) == nil)
        // Read equally well both ways: the letter shapes decide.
        var up = r(80), down = r(80)
        up.above = 900; up.below = 200; down.above = 200; down.below = 900
        #expect(UprightVote.decide([down, r(0), up, r(0)]) == 2 && !UprightVote.isClear(down) && UprightVote.isClear(up))
    }

    @Test(arguments: [-7.0, -1.0, 0.0, 2.5, 12.0]) func measuresTilt(_ tilt: Double) throws {
        let angle = try #require(Skew.angle(F.map(F.scan([F.picture(tilt: tilt)]).url, side: 1400)))
        #expect(abs(angle - tilt) < 0.15, "\(angle)")
    }

    @Test func straightensScansAndRealPages() async throws {
        let scan = try F.scan([F.picture(tilt: 4), F.picture()])
        let out = try await F.run("deskew", [scan])
        let url = try #require(out.files.first)
        #expect(out.message == "Straightened 1 page.")
        #expect(abs(try #require(Skew.angle(F.map(url, side: 1400)))) < 0.2)

        // Real text stays text, and a link moves along.
        let document = try F.document([F.letter])
        let page = document.page(0)
        let turn = ScanPagesRunner.rotation(3 * .pi / 180, x: 250, y: 350)
        page["/Contents"] = document.newArray([document.newStream(Data("q \(turn.operatorText)\n".utf8)), try #require(page["/Contents"]), document.newStream(Data("\nQ".utf8))])
        page["/Annots"] = document.newArray([try document.parse("<< /Type /Annot /Subtype /Link /Rect [400 600 440 620] >>")])
        let live = try await F.run("deskew", [F.save(document)])
        let straight = try #require(live.files.first)
        #expect(try F.words(straight).contains("Lease agreement"))
        #expect(abs(try #require(Skew.angle(F.map(straight, side: 1400)))) < 0.2)
        let result = try QPDFDocument(url: straight)
        let rect = try #require(result.page(0)["/Annots"]?[0]["/Rect"]?.numbers)
        #expect(abs(rect[2] - rect[0] - 40) < 0.01 && rect[0] > 410 && rect[1] < 600, "\(rect)")
        #expect(PageSurvey(result.page(0)).pictures.isEmpty)
        #expect(try await F.run("deskew", [F.save(F.document([F.letter]))]).message == "Every page is already straight.")
    }

    @Test func blackAndWhiteScansStayBlackAndWhite() async throws {
        let map = try F.map(F.scan([F.picture(tilt: 3)]).url, side: 1458)
        let document = try F.document([[]])
        let picture = try PageRebuild.stream(ScanPagesRunner.bits(map, cut: 128), in: document)
        try PageRebuild.replace(document, 0, with: picture)
        let out = try await F.run("deskew", [F.save(document)])
        let url = try #require(out.files.first)
        let image = try #require(PageSurvey(QPDFDocument(url: url).page(0)).pictures.first?.image)
        #expect(image["/BitsPerComponent"]?.int == 1 && image.filters == ["/CCITTFaxDecode"])
        #expect(abs(try #require(Skew.angle(F.map(url, side: 1400)))) < 0.2)
    }

    // MARK: Cleaning

    /// A page photographed in bad light: a shadow from left to right, a yellow tint and specks.
    private func dirty() throws -> CGImage {
        let clean = try F.picture()
        let c = try #require(PageImage.bitmap(width: clean.width, height: clean.height))
        c.draw(clean, in: CGRect(x: 0, y: 0, width: clean.width, height: clean.height))
        let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<c.height {
            for x in 0..<c.width {
                let q = p + y * c.bytesPerRow + x * 4
                let light = 0.55 + 0.4 * Double(x) / Double(c.width)
                q[0] = UInt8(Double(q[0]) * light); q[1] = UInt8(Double(q[1]) * light * 0.97); q[2] = UInt8(Double(q[2]) * light * 0.8)
                if x % 97 == 40, y % 89 == 30 { q[0] = 20; q[1] = 20; q[2] = 20 }
            }
        }
        return try #require(c.makeImage())
    }

    @Test(arguments: ["color", "gray", "mono"]) func removesShadowTintAndSpecks(_ look: String) async throws { _ = try await cleaned(F.scan([dirty()]), look) }

    @Test(.needsVision, arguments: ["color", "gray", "mono"]) func cleaningKeepsTheWords(_ look: String) async throws {
        let searchable = try #require(try await F.run("ocr", [F.scan([dirty()])]).files.first)
        let url = try await cleaned(InputFile(url: searchable), look)
        #expect(try F.words(url).lowercased().contains("lease agreement"))
    }

    /// Cleans the dirty page and checks how it looks.
    private func cleaned(_ file: InputFile, _ look: String) async throws -> URL {
        let out = try await F.run("clean-scan", [file], ["look": .string(look)])
        let url = try #require(out.files.first)
        let c = try F.with(url) { try PageImage.context($0, dpi: 150) }
        let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        // Bare paper is white from side to side, and letters are still dark.
        var white = 0, total = 0, dark = 0
        for y in stride(from: 700, to: c.height - 30, by: 3) { for x in stride(from: 20, to: c.width - 20, by: 3) { let q = p + y * c.bytesPerRow + x * 4; total += 1; if min(q[0], q[1], q[2]) > 243 { white += 1 } } }
        for y in 150..<200 { for x in 125..<500 { let q = p + y * c.bytesPerRow + x * 4; if max(q[0], q[1], q[2]) < 90 { dark += 1 } } }
        #expect(Double(white) > Double(total) * 0.999, "\(look): \(white) of \(total)")
        #expect(dark > 1200, "\(look): \(dark)")
        let image = try #require(PageSurvey(QPDFDocument(url: url).page(0)).pictures.first?.image)
        #expect(image["/ColorSpace"]?.name == (look == "color" ? "/DeviceRGB" : "/DeviceGray"))
        #expect(image["/BitsPerComponent"]?.int == (look == "mono" ? 1 : 8))
        return url
    }

    @Test func cleaningLeavesRealPagesAlone() async throws {
        let real = try F.save(F.document([F.letter]))
        #expect(await F.title { _ = try await F.run("clean-scan", [real]) } == "There's no scan to clean up")
    }

    // MARK: Splitting

    private func spread(fold: Double) throws -> CGImage {
        var texts = F.letter.map { F.Text(words: String($0.words.prefix(34)), x: $0.x - 20, y: $0.y, size: 12) }
        texts += F.letter.map { F.Text(words: "RIGHT " + String($0.words.prefix(26)), x: $0.x + 1000 * fold - 10, y: $0.y, size: 12) }
        let flat = try F.picture(texts, width: 1000, height: 700)
        let c = try #require(PageImage.bitmap(width: flat.width, height: flat.height, gray: true))
        c.draw(flat, in: CGRect(x: 0, y: 0, width: flat.width, height: flat.height))
        let p = try #require(c.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<c.height { for x in 0..<c.width { let d = abs(Double(x) / Double(c.width) - fold); if d < 0.02 { p[y * c.bytesPerRow + x] = UInt8(Double(p[y * c.bytesPerRow + x]) * (0.6 + d * 20)) } } }
        return try #require(c.makeImage())
    }

    @Test func splitsSpreadsAtTheFold() async throws {
        let file = try F.scan([spread(fold: 0.46), F.picture()])
        let out = try await F.run("split-spreads", [file])
        let url = try #require(out.files.first)
        let document = try QPDFDocument(url: url)
        #expect(document.pageCount == 3)
        #expect(abs(document.geometry(ofPage: 0).width - 460) < 6 && abs(document.geometry(ofPage: 1).width - 540) < 6 && document.geometry(ofPage: 2).width < 510, "\(document.geometry(ofPage: 0))")
        let flipped = try await F.run("split-spreads", [file], ["rtl": .bool(true)])
        #expect(abs(try QPDFDocument(url: #require(flipped.files.first)).geometry(ofPage: 0).width - 540) < 6)
        let half = try await F.run("split-spreads", [file], ["detect": .bool(false)])
        #expect(abs(try QPDFDocument(url: #require(half.files.first)).geometry(ofPage: 0).width - 500) < 1)
        #expect(await F.title { _ = try await F.run("split-spreads", [file], ["coverSingle": .bool(true)]) } == "No spreads found")
    }

    @Test func findsTheFoldWithoutAShadow() {
        // Lines of text on both pages with an empty strip between them, or right across the sheet.
        func sheet(_ strip: Range<Int>) -> GrayMap {
            var map = GrayMap(width: 400, height: 200)
            for y in stride(from: 20, to: 180, by: 6) { for x in 20..<380 where !strip.contains(x) { map.pixels[y * 400 + x] = 0 } }
            return map
        }
        let found = Gutter.find(sheet(172..<196)), across = Gutter.find(sheet(0..<0)), empty = Gutter.find(GrayMap(width: 400, height: 200))
        #expect(found.reason == .gap && abs(found.position - 0.46) < 0.01, "\(found)")
        #expect(across.reason == .middle && across.position == 0.5, "\(across)")
        #expect(abs(empty.position - 0.5) < 0.01, "\(empty)")
    }

    @Test(.needsVision) func theRightHalfOfASpreadComesSecond() async throws {
        let out = try await F.run("split-spreads", [F.scan([spread(fold: 0.46), F.picture()])])
        let url = try #require(out.files.first)
        let image = try F.with(url, page: 1) { try PageImage.render($0, dpi: 150) }
        let right = OCRRunner.flow(try await OCR.recognize(image, language: "auto"), width: 1, height: 1)
        #expect(right.contains("RIGHT"), "\(right)")
    }

    @Test func splitsAtBlankSheets() async throws {
        // An empty sheet with a dirty edge is still empty. A page number alone isn't.
        let paper = try F.picture([])
        let c = try #require(PageImage.bitmap(width: paper.width, height: paper.height, gray: true))
        c.draw(paper, in: CGRect(x: 0, y: 0, width: paper.width, height: paper.height))
        c.setFillColor(gray: 0.2, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 20, height: paper.height))
        let empty = try #require(c.makeImage()), text = try F.picture(), number = try F.picture([F.Text(words: "12", x: 240, y: 600, size: 11)])
        let file = try F.scan([text, number, empty, text, empty, empty, text])
        let out = try await F.run("split-blank", [file])
        #expect(try out.files.map { try QPDFDocument(url: $0).pageCount } == [2, 1, 1])
        #expect(out.files.first?.lastPathComponent == "Scan part 1.pdf")
        // Leaving them out is what was asked for, so it is nothing to check.
        #expect(out.tips == ["3 pages were blank and left out."] && out.notes.isEmpty)
        let kept = try await F.run("split-blank", [file], ["keepBlank": .bool(true)])
        #expect(try kept.files.map { try QPDFDocument(url: $0).pageCount } == [3, 3, 1])
        let full = try F.scan([text])
        #expect(await F.title { _ = try await F.run("split-blank", [full]) } == "No blank sheets found")
        #expect(ScanSplitRunner.parts([true, false, true], keep: true) == [[0, 1, 2]])
        #expect(ScanSplitRunner.parts([true, false, true, false], keep: false) == [[1], [3]])
    }

    @Test func partsKeepWhatBelongsToTheirPages() async throws {
        let text = try F.picture(), empty = try F.picture([])
        let d = try QPDFDocument(url: F.scan([text, empty, text]).url)
        d.setInfo("Title", "Two letters")
        let field = d.makeIndirect(try d.parse("<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (Ada) /Rect [20 20 90 40] >>"))
        d.page(2)["/Annots"] = d.newArray([field])
        d.root["/AcroForm"] = d.newDictionary(["/Fields": d.newArray([field])])
        let out = try await F.run("split-blank", [F.save(d, name: "Letters")])
        let second = try QPDFDocument(url: #require(out.files.last))
        #expect(out.files.count == 2 && second.info("Title") == "Two letters")
        #expect(second.root["/AcroForm"]?["/Fields"]?[0]["/V"]?.string == "Ada")
    }

    // MARK: Names

    @Test func namesFilesAfterTheirContent() async throws {
        let plain = try F.save(F.document([F.letter]), name: "IMG_0042")
        let titled = try F.document([F.letter]); titled.setInfo("Title", "Microsoft Word - Garden plan: draft.docx")
        let out = try await F.run("auto-rename", [plain, F.save(titled, name: "b")])
        #expect(out.files.map(\.lastPathComponent) == ["2026-03-14 Lease agreement.pdf", "2026-03-14 Garden plan- draft.pdf"])
        #expect(try Data(contentsOf: out.files[0]) == Data(contentsOf: plain.url))
        let title = try await F.run("auto-rename", [plain], ["pattern": .string("title")])
        #expect(title.message == "Named it Lease agreement." && title.report.first?.title == "New name" && out.report.first?.title == "New names")
        #expect(try await F.run("auto-rename", [plain], ["pattern": .string("date")]).files.first?.lastPathComponent == "2026-03-14.pdf")
    }

    @Test(.needsVision) func namesScansAfterTheirContent() async throws {
        let files = [try F.save(F.document([F.letter]), name: "IMG_0042"), try F.scan([F.picture()], name: "Scan 7")]
        #expect(try await F.run("auto-rename", files).files.map(\.lastPathComponent) == ["2026-03-14 Lease agreement.pdf", "2026-03-14 Lease agreement 2.pdf"])
    }

    @Test func ignoresNamesThatProgramsMakeUp() {
        for s in ["Untitled", "Scan 2024-01-02", "Document1", "IMG_1234", "", "   ", "8f3a99120b7711", "C:\\temp\\x.doc"] { #expect(TitleGuess.stored(s) == nil, "\(s)") }
        #expect(TitleGuess.stored("Annual report 2025.pdf") == "Annual report 2025")
        #expect(TitleGuess.clean("a/b:c?  \"d\"\n") == "a-b-c - d")
        #expect(try! #require(TitleGuess.clean(String(repeating: "word ", count: 40))).count <= 80)
        #expect(TitleGuess.day(pdfDate: "D:20260314120000+01'00'") == "2026-03-14")
        #expect(TitleGuess.day(pdfDate: "D:20261399") == nil)
    }

    // MARK: Parts

    @Test func faxPagesDecodeToTheSameDots() throws {
        var bits = BitImage(width: 203, height: 97)
        var seed: UInt32 = 7
        for y in 0..<97 { for x in 0..<203 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = seed >> 28 == 0, shape = (x / 9 + y / 7) % 3 == 0 && y > 20
            if noise || shape || y == 5 || (y > 60 && x > 150) { bits.setBlack(x, y) }
        } }
        // A TIFF header around the data lets the system's own decoder check it.
        let data = FaxEncoder.encode(bits)
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        let tags = [(256, 203), (257, 97), (258, 1), (259, 4), (262, 0), (273, 8 + 2 + 9 * 12 + 4), (277, 1), (278, 97), (279, data.count)]
        let header: [UInt8] = [0x49, 0x49, 42, 0] + le(8, 4) + le(tags.count, 2) + tags.flatMap { le($0.0, 2) + le(4, 2) + le(1, 4) + le($0.1, 4) } + le(0, 4)
        let url = try Fixture.folder().appendingPathComponent("fax.tiff")
        try (Data(header) + data).write(to: url)
        var wrong = -1
        try ImageCodec.frames(url) { image, _, _ in
            guard image.width == 203, image.height == 97, let c = PageImage.bitmap(width: 203, height: 97, gray: true) else { return }
            c.interpolationQuality = .none
            c.draw(image, in: CGRect(x: 0, y: 0, width: 203, height: 97))
            let map = try GrayMap(c)
            wrong = 0
            for y in 0..<97 { for x in 0..<203 where bits.isBlack(x, y) != (map.pixels[y * 203 + x] < 128) { wrong += 1 } }
        }
        #expect(wrong == 0)
    }

    @Test func contentParserHandlesOddSyntax() {
        var seen: [String] = []
        let s = "q % note (\n1 0 0 1 -.5 +3 cm /A#20b Do (a \\) (b)) Tj [(x) -20 <41>] TJ BI /W 2 /H 1 /BPC 8 ID \u{1}EIx EI Q <</A [1 2]>> BDC T*"
        ContentParser.parse(Data(s.utf8)) { seen.append("\($0.range.count):\($0.numbers.count):\($0.label ?? "")") }
        #expect(seen.count == 9, "\(seen)")
        #expect(seen[1].hasSuffix(":6:") && seen[2].hasSuffix(":/A b"))
    }
}
