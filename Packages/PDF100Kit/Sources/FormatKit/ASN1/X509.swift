import Foundation

/// The parts of a certificate that signing and checking need.
public struct X509Certificate: Sendable {
    public let raw: Data
    /// The part its issuer signed.
    public let signedPart: Data
    /// These keep their exact bytes, because signatures refer to them.
    public let serial, issuer, subject, publicKeyInfo: Data
    public let notBefore, notAfter: Date?
    public let keyAlgorithm: String
    public let signatureAlgorithm: String
    public let signature: Data
    public let subjectKeyID: Data?
    public let commonName, organization, email: String?
    public let issuerName: String?
    public var isSelfIssued: Bool { issuer == subject }
    public var isElliptic: Bool { keyAlgorithm == "1.2.840.10045.2.1" }
    /// Who this belongs to, in the best words available.
    public var name: String { commonName ?? organization ?? email ?? "Unknown" }

    public init?(_ data: Data) {
        guard let root = DERNode(data), root.tag == 0x30, let tbs = root[0], let algorithm = root[1]?[0]?.oid, let bits = root[2]?.bits else { return nil }
        var i = 0
        if tbs[0]?.tag == 0xA0 { i = 1 }
        guard let serial = tbs[i], serial.tag == 2, let issuer = tbs[i + 2], let validity = tbs[i + 3], let subject = tbs[i + 4], let key = tbs[i + 5], let keyOID = key[0]?[0]?.oid else { return nil }
        raw = root.raw; signedPart = tbs.raw; signatureAlgorithm = algorithm; signature = bits
        self.serial = serial.raw; self.issuer = issuer.raw; self.subject = subject.raw; publicKeyInfo = key.raw; keyAlgorithm = keyOID
        notBefore = validity[0]?.date; notAfter = validity[1]?.date
        var names: [String: String] = [:], from: [String: String] = [:]
        for set in subject.children { for a in set.children { if let o = a[0]?.oid, let s = a[1]?.string { names[o] = s } } }
        for set in issuer.children { for a in set.children { if let o = a[0]?.oid, let s = a[1]?.string { from[o] = s } } }
        var keyID: Data?, mail = names["1.2.840.113549.1.9.1"]
        for e in tbs.children where e.tag == 0xA3 {
            for x in e[0]?.children ?? [] {
                guard let value = x.children.last?.octets else { continue }
                if x[0]?.oid == "2.5.29.14" { keyID = DERNode(value)?.octets }
                if x[0]?.oid == "2.5.29.17", mail == nil { mail = DERNode(value)?.children.first { $0.tag == 0x81 }.map { String(decoding: $0.content, as: UTF8.self) } }
            }
        }
        subjectKeyID = keyID; email = mail
        commonName = names["2.5.4.3"]; organization = names["2.5.4.10"]
        issuerName = from["2.5.4.3"] ?? from["2.5.4.10"]
    }

    /// Wraps a bare public key, as the Security framework exports it, in the form certificates use.
    /// - Parameter curve: 256, 384 or 521 for elliptic keys, nil for RSA.
    public static func publicKeyInfo(_ key: Data, curve: Int?) -> Data {
        guard let curve else { return DER.sequence([DER.sequence([DER.oid("1.2.840.113549.1.1.1"), DER.null]), DER.bits(key)]) }
        let name = curve == 384 ? "1.3.132.0.34" : curve == 521 ? "1.3.132.0.35" : "1.2.840.10045.3.1.7"
        return DER.sequence([DER.sequence([DER.oid("1.2.840.10045.2.1"), DER.oid(name)]), DER.bits(key)])
    }
    /// The key inside, without its wrapping, and the size of its curve if it is elliptic.
    public var publicKey: (key: Data, curve: Int?)? {
        guard let n = DERNode(publicKeyInfo), let key = n[1]?.bits else { return nil }
        guard isElliptic else { return (key, nil) }
        switch n[0]?[1]?.oid { case "1.2.840.10045.3.1.7": return (key, 256); case "1.3.132.0.34": return (key, 384); case "1.3.132.0.35": return (key, 521); default: return nil }
    }

    /// Makes a certificate that vouches for itself. `sign` gets the bytes to sign with SHA-256.
    public static func selfSigned(name: String, publicKeyInfo: Data, isElliptic: Bool, serial: Data, from: Date, to: Date, sign: (Data) throws -> Data) rethrows -> Data {
        let algorithm = isElliptic ? DER.sequence([DER.oid("1.2.840.10045.4.3.2")]) : DER.sequence([DER.oid("1.2.840.113549.1.1.11"), DER.null])
        let who = DER.sequence([DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8(name)])])])
        // Key usage: digital signature and non-repudiation.
        let usage = DER.sequence([DER.oid("2.5.29.15"), DER.boolean(true), DER.octets(DER.value(3, Data([6, 0xC0])))])
        let body = DER.sequence([DER.context(0, DER.integer(2)), DER.integer(unsigned: serial), algorithm, who, DER.sequence([DER.time(from), DER.time(to)]), who, publicKeyInfo, DER.context(3, DER.sequence([usage]))])
        return DER.sequence([body, algorithm, DER.bits(try sign(body))])
    }
}
