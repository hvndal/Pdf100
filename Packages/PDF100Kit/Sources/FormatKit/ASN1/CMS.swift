import Foundation

/// Signatures in the Cryptographic Message Syntax, as PDF files store them.
public enum CMS {
    static let data = "1.2.840.113549.1.7.1", signedData = "1.2.840.113549.1.7.2"
    static let sha256 = "2.16.840.1.101.3.4.2.1"
    static let contentType = "1.2.840.113549.1.9.3", messageDigest = "1.2.840.113549.1.9.4", signingTime = "1.2.840.113549.1.9.5"
    static let signingCertificate = "1.2.840.113549.1.9.16.2.12", signingCertificateV2 = "1.2.840.113549.1.9.16.2.47", timeStamp = "1.2.840.113549.1.9.16.2.14"

    /// Builds a detached signature in the style of PAdES baseline B.
    /// - Parameters:
    ///   - digest: SHA-256 of the signed bytes.
    ///   - certificateHash: SHA-256 of the signer's certificate.
    ///   - chain: Other certificates to include, such as the issuer's.
    ///   - sign: Signs the given bytes with SHA-256 and the signer's key: PKCS #1 v1.5 for RSA, a DER signature for elliptic keys.
    public static func sign(digest: Data, certificate: X509Certificate, certificateHash: Data, chain: [Data], sign: (Data) throws -> Data) throws -> Data {
        func attribute(_ oid: String, _ value: Data) -> Data { DER.sequence([DER.oid(oid), DER.set([value])]) }
        let issuerAndSerial = DER.sequence([certificate.issuer, certificate.serial])
        // Ties the signature to this exact certificate. SHA-256 is the default there, so it isn't named.
        let issuerSerial = DER.sequence([DER.sequence([DER.context(4, certificate.issuer)]), certificate.serial])
        let identity = DER.sequence([DER.sequence([DER.sequence([DER.octets(certificateHash), issuerSerial])])])
        let attributes = DER.set([attribute(contentType, DER.oid(data)), attribute(messageDigest, DER.octets(digest)), attribute(signingCertificateV2, identity)])
        let signature = try sign(attributes)
        let hash = DER.sequence([DER.oid(sha256)])
        let algorithm = certificate.isElliptic ? DER.sequence([DER.oid("1.2.840.10045.4.3.2")]) : DER.sequence([DER.oid("1.2.840.113549.1.1.1"), DER.null])
        // The attributes are signed as a SET but stored under a context tag.
        let stored = Data([0xA0]) + attributes.dropFirst()
        let signer = DER.sequence([DER.integer(1), issuerAndSerial, hash, stored, algorithm, DER.octets(signature)])
        var certificates = [certificate.raw]
        for c in chain where !certificates.contains(c) { certificates.append(c) }
        let body = DER.sequence([DER.integer(1), DER.set([hash]), DER.sequence([DER.oid(data)]), DER.context(0, certificates.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)), DER.set([signer])])
        return DER.sequence([DER.oid(signedData), DER.context(0, body)])
    }

    public enum Hash: Sendable { case sha1, sha256, sha384, sha512
        init?(_ oid: String?) {
            switch oid {
            case "1.3.14.3.2.26", "1.2.840.113549.1.1.5", "1.2.840.10045.4.1": self = .sha1
            case CMS.sha256, "1.2.840.113549.1.1.11", "1.2.840.10045.4.3.2": self = .sha256
            case "2.16.840.1.101.3.4.2.2", "1.2.840.113549.1.1.12", "1.2.840.10045.4.3.3": self = .sha384
            case "2.16.840.1.101.3.4.2.3", "1.2.840.113549.1.1.13", "1.2.840.10045.4.3.4": self = .sha512
            default: return nil
            }
        }
    }
    public enum Scheme: Sendable { case rsa, rsaPSS, ecdsa }

    /// A signature read from a file, ready to be checked.
    public struct Signature: Sendable {
        public let certificates: [X509Certificate]
        /// The one that made this signature.
        public let signer: X509Certificate?
        public let hash: Hash
        public let scheme: Scheme
        /// The bytes the key signed: the signed attributes, or nil if it signed the document itself.
        public let signedAttributes: Data?
        /// What the attributes say the document's digest is.
        public let messageDigest: Data?
        /// Content carried inside, used by an old format that stores the document's SHA-1 digest there.
        public let embedded: Data?
        public let signature: Data
        public let signingTime: Date?
        /// From a time stamping service, if there is one.
        public let stampedTime: Date?
        /// Digest of the signer's certificate, if the signature is tied to it.
        public let certificateHash: (hash: Hash, value: Data)?
    }

    /// What a time stamping service confirmed: a digest and the moment it saw it.
    public static func stamp(_ embedded: Data) -> (hash: Hash, digest: Data, date: Date?)? {
        guard let info = DERNode(embedded), let imprint = info[2], let hash = Hash(imprint[0]?[0]?.oid), let digest = imprint[1]?.octets else { return nil }
        return (hash, digest, info.children.first { $0.tag == 24 }?.date)
    }

    public static func read(_ data: Data) -> Signature? {
        guard let root = DERNode(data), root[0]?.oid == signedData, let body = root[1]?[0] else { return nil }
        var certificates: [X509Certificate] = []
        for part in body.children where part.tag == 0xA0 { certificates += part.children.compactMap { X509Certificate($0.raw) } }
        guard let info = body.children.last, info.tag == 0x31, let s = info[0], s.children.count >= 5 else { return nil }
        var i = 1
        guard let id = s[i] else { return nil }
        let signer: X509Certificate?
        if id.tag == 0x30 {
            let issuer = id[0]?.raw, serial = id[1]?.raw
            signer = certificates.first { $0.serial == serial && $0.issuer == issuer } ?? certificates.first { $0.serial == serial }
        } else { signer = certificates.first { $0.subjectKeyID == id.content } }
        i += 1
        let digestOID = s[i]?[0]?.oid
        i += 1
        var attributes: DERNode?
        if s[i]?.tag == 0xA0 { attributes = s[i]; i += 1 }
        guard let algorithm = s[i], let algorithmOID = algorithm[0]?.oid, let signature = s[i + 1]?.octets, var hash = Hash(digestOID) else { return nil }
        let scheme: Scheme
        switch algorithmOID {
        case "1.2.840.113549.1.1.10":
            scheme = .rsaPSS
            if let h = Hash(algorithm[1]?.children.first { $0.tag == 0xA0 }?[0]?[0]?.oid) { hash = h }
        case let o where o.hasPrefix("1.2.840.10045"): scheme = .ecdsa
        default: scheme = .rsa
        }
        func first(_ oid: String, in node: DERNode?) -> DERNode? { node?.children.first { $0[0]?.oid == oid }?[1]?[0] }
        var tied: (Hash, Data)?
        if let v = first(signingCertificateV2, in: attributes)?[0]?[0] {
            if let h = v[0]?.octets, v[0]?.tag == 4 { tied = (.sha256, h) } else if let kind = Hash(v[0]?[0]?.oid), let h = v[1]?.octets { tied = (kind, h) }
        } else if let h = first(signingCertificate, in: attributes)?[0]?[0]?[0]?.octets { tied = (.sha1, h) }
        var stamped: Date?
        if let token = first(timeStamp, in: s.children.last { $0.tag == 0xA1 }), let inner = token[1]?[0]?[2]?[1]?[0]?.octets { stamped = DERNode(inner)?.children.first { $0.tag == 24 }?.date }
        let raw = attributes.map { Data([0x31]) + $0.raw.dropFirst() }
        return Signature(certificates: certificates, signer: signer, hash: hash, scheme: scheme, signedAttributes: raw, messageDigest: first(messageDigest, in: attributes)?.octets,
                         embedded: body[2]?[1]?[0]?.octets, signature: signature, signingTime: first(signingTime, in: attributes)?.date, stampedTime: stamped, certificateHash: tied)
    }
}
