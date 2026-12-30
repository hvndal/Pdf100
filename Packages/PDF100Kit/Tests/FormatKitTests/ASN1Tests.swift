import Foundation
import Testing
@testable import FormatKit

/// Made with OpenSSL: a certificate signed by "Test Root" and a CAdES signature over "hello" with SHA-384.
private enum Samples {
    static let certificate = Data(base64Encoded: """
        MIICLzCCARcCFAODPUX2mIwsoI+gCFLkEt8e8r2MMA0GCSqGSIb3DQEBCwUAMCcxEjAQBgNVBAMMCVRlc3QgUm9vdDERMA8GA1UECgwIVGVzdCBPcmcwHhcNMjYxMjMwMTI1NjE1WhcNMzUwMzE4MTI1NjE1WjBM
        MRcwFQYDVQQDDA5ab8OrIFNpZ25lciBlYzERMA8GA1UECgwIVGVzdCBPcmcxHjAcBgkqhkiG9w0BCQEWD3pvZUBleGFtcGxlLmNvbTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABLuqLwUccFhP6aca4tskPUsg
        iV9CFYsZ4+zN/z/Hg/lCjrQ9vWBXqmKVSf6gZyxKLRlPMgBUL3cAhB7Je9tAXXIwDQYJKoZIhvcNAQELBQADggEBACjQJ6gDA8MGyEM1CjMIY6N03jm9Y0FN64X8IO/7Ek6EwaKkGyRxfbcofJP6heBy2uxSDO5J
        yoFWvCDg8BWUyUofZ6ypsPqkzHO3+X+Z1jIZV/Mba2KHHUQHUPcaHJ2yo0potbriV6CYIdL2YWHCLQ1aFJ7m8Q5CL8M1XfvKrqXK466IP2hTbe+7+sMpPDWIRr/PhNz3jfEcp9renETIX/Qb/BPZtNi5k/oM68VA
        bRn+VEMM5UBjY00dyiR5M1RbN0Uh4zB0mbwAJmQqcQGTYYfAQyLa/mOByf5LW+8XeJbt0xUyxn85gnl8e/xCClcO5JvFErNVpHQYIa9b/oPc33o=
        """, options: .ignoreUnknownCharacters)!
    static let signature = Data(base64Encoded: """
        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
        """, options: .ignoreUnknownCharacters)!
}

@Suite struct ASN1Tests {
    @Test func writesDER() {
        #expect(DER.integer(0) == Data([2, 1, 0]) && DER.integer(128) == Data([2, 2, 0, 128]) && DER.integer(-129) == Data([2, 2, 0xFF, 0x7F]) && DER.integer(65537) == Data([2, 3, 1, 0, 1]))
        #expect(DER.integer(unsigned: Data([0, 0, 200])) == Data([2, 2, 0, 200]))
        #expect(DER.oid("1.2.840.113549.1.7.2") == Data([6, 9, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 7, 2]) && DER.oid("2.5.4.3") == Data([6, 3, 0x55, 4, 3]))
        #expect(DER.octets(Data(count: 300)).prefix(4) == Data([4, 0x82, 1, 0x2C]) && DER.octets(Data(count: 200)).prefix(3) == Data([4, 0x81, 200]))
        #expect(DER.set([DER.integer(5), DER.integer(1)]) == Data([0x31, 6, 2, 1, 1, 2, 1, 5]))
        #expect(DER.time(Date(timeIntervalSince1970: 0)) == Data([23, 13]) + Data("700101000000Z".utf8))
        #expect(DER.time(Date(timeIntervalSince1970: 2_600_000_000)).first == 24)
    }
    @Test func readsBack() throws {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let node = try #require(DERNode(DER.sequence([DER.integer(-300), DER.oid("2.16.840.1.101.3.4.2.1"), DER.utf8("Zoë"), DER.context(0, DER.time(when)), DER.bits(Data([1, 2]))])))
        #expect(node[0]?.integer == -300 && node[1]?.oid == "2.16.840.1.101.3.4.2.1" && node[2]?.string == "Zoë" && node[3]?[0]?.date == when && node[4]?.bits == Data([1, 2]))
        #expect(node[9] == nil)
    }
    @Test func readsUnknownLengthsAndSurvivesGarbage() {
        // A constructed octet string in two pieces, without lengths.
        let ber = Data([0x30, 0x80, 0x24, 0x80, 4, 2, 1, 2, 4, 1, 3, 0, 0, 0, 0])
        #expect(DERNode(ber)?[0]?.octets == Data([1, 2, 3]))
        for bad in [[], [0x30], [0x30, 5, 1], [0x30, 0x80, 4, 1], [4, 0x89, 1, 1, 1, 1, 1, 1, 1, 1, 1], [0x1F, 1, 1]] as [[UInt8]] { #expect(DERNode(Data(bad)) == nil) }
        #expect(DERNode(Data(repeating: 0x30, count: 5000)) == nil)
        for cut in stride(from: 0, to: Samples.signature.count, by: 37) { _ = CMS.read(Samples.signature.prefix(cut)) }
    }
    @Test func certificateDetails() throws {
        let c = try #require(X509Certificate(Samples.certificate))
        #expect(c.name == "Zoë Signer ec" && c.organization == "Test Org" && c.email == "zoe@example.com" && c.issuerName == "Test Root")
        #expect(!c.isSelfIssued && c.isElliptic && c.publicKey?.curve == 256 && c.publicKey?.key.count == 65)
        #expect(try #require(c.notAfter) > #require(c.notBefore))
    }
    @Test func readsASignatureFromOpenSSL() throws {
        let s = try #require(CMS.read(Samples.signature))
        #expect(s.certificates.count == 2 && s.signer?.raw == Samples.certificate && s.scheme == .ecdsa && s.hash == .sha384)
        #expect(s.messageDigest?.count == 48 && s.signedAttributes?.first == 0x31 && s.signingTime != nil && s.certificateHash?.value.count == 48 && s.certificateHash?.hash == .sha384)
        #expect(s.embedded == Data("hello".utf8) || s.embedded == nil)
    }
    @Test func buildsASignature() throws {
        let c = try #require(X509Certificate(Samples.certificate)), digest = Data(repeating: 7, count: 32), hash = Data(repeating: 9, count: 32)
        var signed = Data()
        let cms = try CMS.sign(digest: digest, certificate: c, certificateHash: hash, chain: [c.raw]) { signed = $0; return Data([1, 2, 3]) }
        let s = try #require(CMS.read(cms))
        #expect(s.signedAttributes == signed && s.messageDigest == digest && s.signature == Data([1, 2, 3]) && s.certificates.count == 1 && s.signer?.name == c.name)
        #expect(s.certificateHash?.hash == .sha256 && s.certificateHash?.value == hash && s.signingTime == nil && s.embedded == nil)
        // The attributes are a SET, so their order is fixed.
        let list = try #require(DERNode(signed)).children.map(\.raw)
        #expect(list == list.sorted { $0.lexicographicallyPrecedes($1) } && list.count == 3)
    }
    @Test func selfMadeCertificate() throws {
        let key = X509Certificate.publicKeyInfo(Data(repeating: 4, count: 65), curve: 256)
        let from = Date(timeIntervalSince1970: 1_700_000_000), to = Date(timeIntervalSince1970: 1_900_000_000)
        let c = try #require(X509Certificate(X509Certificate.selfSigned(name: "Me", publicKeyInfo: key, isElliptic: true, serial: Data([1]), from: from, to: to) { _ in Data([5]) }))
        #expect(c.name == "Me" && c.isSelfIssued && c.notBefore == from && c.notAfter == to && c.publicKey?.key == Data(repeating: 4, count: 65))
    }

    @Test func readsTimeStamps() throws {
        let digest = Data(repeating: 9, count: 32)
        let imprint = DER.sequence([DER.sequence([DER.oid("2.16.840.1.101.3.4.2.1"), DER.null]), DER.octets(digest)])
        let time = Data([24, 15]) + Data("20260102030405Z".utf8)
        let info = DER.sequence([DER.integer(1), DER.oid("1.2.3"), imprint, DER.integer(5), time])
        let stamp = try #require(CMS.stamp(info))
        #expect(stamp.hash == .sha256 && stamp.digest == digest && stamp.date == Date(timeIntervalSince1970: 1_767_323_045))
        #expect(CMS.stamp(Data("no".utf8)) == nil)
    }
}
