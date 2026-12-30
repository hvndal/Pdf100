import CoreGraphics
import FormatKit
import PDFKit
import QPDFKit
import Security
import Testing
import ToolModel
@testable import PDFTools

@Suite struct CertificateTests {
    /// A key that only lives in memory, with a certificate it signs itself.
    private func identity(_ name: String, elliptic: Bool) throws -> SigningIdentity {
        let attributes: [String: Any] = [kSecAttrKeyType as String: elliptic ? kSecAttrKeyTypeECSECPrimeRandom : kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: elliptic ? 256 : 2048,
                                         kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: false]]
        let key = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
        let open = try #require(SecKeyCopyPublicKey(key)), raw = try #require(SecKeyCopyExternalRepresentation(open, nil)) as Data
        let algorithm: SecKeyAlgorithm = elliptic ? .ecdsaSignatureMessageX962SHA256 : .rsaSignatureMessagePKCS1v15SHA256
        let now = Date()
        let made = try X509Certificate.selfSigned(name: name, publicKeyInfo: X509Certificate.publicKeyInfo(raw, curve: elliptic ? 256 : nil), isElliptic: elliptic, serial: Data([1, 2, 3, 4]),
                                                  from: now.addingTimeInterval(-86_400), to: now.addingTimeInterval(86_400 * 365)) { body in
            try #require(SecKeyCreateSignature(key, algorithm, body as CFData, nil)) as Data
        }
        return SigningIdentity(key: key, certificate: try #require(X509Certificate(made)), chain: [])
    }
    private func job(_ file: InputFile) throws -> ToolJob { ToolJob(tool: "certificate", files: [file], options: OptionValues(defaultsFor: Catalog.tool("certificate")!), directory: try Fixture.folder()) }
    private func sign(_ file: InputFile, _ who: SigningIdentity) throws -> InputFile {
        let j = try job(file)
        return InputFile(url: try CertificateRunner().sign(file, with: who, reason: "I approve", j).files[0])
    }
    private func checks(_ data: Data) throws -> [SignatureCheck] { SignatureCheck.all(in: try QPDFDocument(data: data), data: data, password: nil) }
    private func isBroken(_ c: SignatureCheck) -> Bool { if case .broken = c.verdict { return true }; return false }

    @Test(arguments: [true, false]) func signsAndChecks(elliptic: Bool) async throws {
        let file = try Fixture.pdf(pages: 2), original = try Data(contentsOf: file.url)
        let signed = try sign(file, try identity("Zoë Tester", elliptic: elliptic)), data = try Data(contentsOf: signed.url)
        // Signing only adds to the end, so nothing that was there can change.
        #expect(data.count > original.count && data.prefix(original.count) == original)
        #expect(PDFDocument(data: data)?.pageCount == 2)
        let c = try #require(try checks(data).first)
        #expect(c.verdict == .valid && c.trust == .selfSigned && c.signature?.signer?.name == "Zoë Tester" && c.stored.reason == "I approve")
        #expect(abs((c.time?.date ?? .distantPast).timeIntervalSinceNow) < 120)

        let r = try await Fixture.run("certificate", [signed], ["mode": .string("verify")])
        #expect(r.files.isEmpty && r.message.contains("valid") && r.report.count == 1)
        #expect(r.report[0].rows.contains { $0.label == "Signed by" && $0.value == "Zoë Tester" } && r.report[0].rows.contains { $0.label == "Identity" && $0.value.contains("Self-signed") })
    }
    @Test func noticesEveryChangedByte() throws {
        let signed = try sign(try Fixture.pdf(pages: 1), try identity("A", elliptic: true))
        var data = try Data(contentsOf: signed.url)
        // A byte in the header comment, which no reader would notice.
        let at = try #require(data.firstIndex(of: 0x0A)) + 2
        data[at] ^= 1
        #expect(isBroken(try #require(try checks(data).first)))
    }
    @Test func severalPeopleCanSign() throws {
        let first = try sign(try Fixture.pdf(pages: 1), try identity("First", elliptic: true))
        let both = try sign(first, try identity("Second", elliptic: false))
        let c = try checks(try Data(contentsOf: both.url))
        #expect(c.map { $0.signature?.signer?.name } == ["First", "Second"] && c.allSatisfy { $0.verdict == .valid })
    }
    @Test func tellsWhatWasAddedLater() throws {
        let signed = try sign(try Fixture.pdf(pages: 1), try identity("A", elliptic: true))
        let data = try Data(contentsOf: signed.url), doc = try QPDFDocument(data: data)
        // An update by hand that gives the page other content.
        let page = doc.page(0), table = try #require(Self.lastTable(data)), size = try #require(doc.trailer["/Size"]?.int)
        var update = Data("\n".utf8), offsets: [(Int, Int)] = []
        func object(_ id: Int, _ body: String) { offsets.append((id, data.count + update.count)); update += Data("\(id) 0 obj\n\(body)\nendobj\n".utf8) }
        let drawing = "1 0 0 rg 0 0 500 500 re f"
        object(size, "<< /Length \(drawing.utf8.count) >>\nstream\n\(drawing)\nendstream")
        object(page.objectID, "<< /Type /Page /Parent \(try #require(page["/Parent"]).objectID) 0 R /MediaBox [0 0 612 792] /Contents \(size) 0 R >>")
        let start = data.count + update.count
        update += Data("xref\n".utf8)
        for (id, offset) in offsets.sorted(by: { $0.0 < $1.0 }) { update += Data("\(id) 1\n\(String(format: "%010d", offset)) 00000 n \n".utf8) }
        update += Data("trailer\n<< /Size \(size + 1) /Root \(doc.root.objectID) 0 R /Prev \(table) >>\nstartxref\n\(start)\n%%EOF\n".utf8)
        let c = try #require(try checks(data + update).first)
        guard case let .extended(why) = c.verdict else { Issue.record("\(c.verdict)"); return }
        #expect(why.contains("Page 1"))
    }
    private static func lastTable(_ data: Data) -> Int? {
        let tail = String(decoding: data.suffix(200), as: UTF8.self)
        return tail.components(separatedBy: "startxref").last?.split(whereSeparator: \.isWhitespace).first.flatMap { Int($0) }
    }
    @Test func opensCertificateFiles() async throws {
        // Older systems would put the key into the login keychain, which a test must not do.
        #if os(macOS)
        guard #available(macOS 15.0, *) else { return }
        #endif
        let data = try #require(Data(base64Encoded: Self.p12))
        #expect(throws: ToolError.self) { try SigningIdentity.open(data, password: "wrong") }
        #expect(throws: ToolError.self) { try SigningIdentity.open(Data("not a certificate".utf8), password: "secret") }
        let who = try SigningIdentity.open(data, password: "secret")
        #expect(!who.certificate.isElliptic && who.certificate.name == "Zoë Signer rsa")
        let url = try Fixture.folder().appendingPathComponent("me.p12")
        try data.write(to: url)
        let r = try await Fixture.run("certificate", [try Fixture.pdf()], ["certificate": .file(url), "password": .string("secret"), "reason": .string("Agreed")])
        let c = try #require(try checks(try Data(contentsOf: r.files[0])).first)
        #expect(c.verdict == .valid && r.report[0].rows.contains { $0.label == "Reason" && $0.value == "Agreed" })
    }
    @Test func explainsWhatIsMissing() async throws {
        let file = try Fixture.pdf()
        let r = try await Fixture.run("certificate", [file], ["mode": .string("verify")])
        #expect(r.files.isEmpty && r.message.contains("no digital signature"))
        await #expect(throws: ToolError.self) { try await Fixture.run("certificate", [file]) }
        // Changing a signed file has to be mentioned.
        let signed = try sign(file, try identity("A", elliptic: true))
        let stamped = try await Fixture.run("watermark-text", [signed])
        #expect(stamped.notes.contains { $0.contains("digitally signed") })
    }

    /// Made for this test only. Password "secret".
    private static let p12 = """
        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
        """.filter { !$0.isWhitespace }
}
