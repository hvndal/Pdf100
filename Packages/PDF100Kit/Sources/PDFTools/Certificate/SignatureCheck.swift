import CryptoKit
import FormatKit
import Foundation
import QPDFKit
import Security
import ToolModel

/// Checks one signature of a file, without any server.
struct SignatureCheck {
    enum Verdict: Equatable {
        case valid
        /// The signed part is untouched, but the file grew afterwards.
        case extended(String)
        case broken(String)
        case unknown(String)
    }
    let stored: StoredSignature
    let signature: CMS.Signature?
    let verdict: Verdict
    /// Nil if there is no certificate to look at.
    let trust: Trust?
    enum Trust { case trusted, selfSigned, unknown, expired }
    let time: (date: Date, isStamped: Bool)?
    var isTimeStamp: Bool { stored.format == "ETSI.RFC3161" }

    static func all(in document: QPDFDocument, data: Data, password: String?) -> [SignatureCheck] {
        let list = StoredSignature.all(in: document, file: data)
        return list.enumerated().map { n, s in SignatureCheck(s, later: list.count - n - 1, document: document, data: data, password: password) }
    }

    init(_ s: StoredSignature, later: Int, document: QPDFDocument, data: Data, password: String?) {
        stored = s
        let cms = CMS.read(s.contents)
        signature = cms
        guard let cms else {
            verdict = .unknown(s.format == "adbe.x509.rsa_sha1" ? "It uses an old format from before 2006 that this app can't read." : "Its contents can't be read.")
            trust = nil
            time = s.date.map { (date: $0, isStamped: false) }
            return
        }
        let stamp = s.format == "ETSI.RFC3161" ? cms.embedded.flatMap(CMS.stamp) : nil
        let known: (date: Date, isStamped: Bool)?
        if let d = stamp?.date ?? cms.stampedTime { known = (d, true) } else { known = (cms.signingTime ?? s.date).map { (date: $0, isStamped: false) } }
        time = known
        guard let signer = cms.signer, let certificate = SecCertificateCreateWithData(nil, signer.raw as CFData), let key = SecCertificateCopyKey(certificate) else {
            verdict = .unknown("The signer's certificate is missing or can't be read.")
            trust = nil
            return
        }
        trust = Self.trust(certificate, signer, others: cms.certificates, at: known?.date ?? Date())
        let bytes = s.signedBytes(of: data)
        if !s.isWellFormed {
            verdict = .broken("The signature doesn't cover the whole document.")
        } else if s.format == "ETSI.RFC3161", stamp == nil {
            verdict = .unknown("The time stamp inside it can't be read.")
        } else if !Self.covers(cms, bytes, stamp: stamp, format: s.format) {
            verdict = .broken("The document was changed after it was signed.")
        } else if let tied = cms.certificateHash, Self.digest(signer.raw, tied.hash) != tied.value {
            verdict = .broken("The signature was made with another certificate than the one shown.")
        } else if !Self.isGenuine(cms, key, bytes) {
            verdict = .broken("The signature doesn't match the signer's key.")
        } else if let change = Self.change(after: s, later: later, document: document, data: data, password: password) {
            verdict = change
        } else { verdict = .valid }
    }

    // MARK: Pieces

    static func digest(_ d: Data, _ h: CMS.Hash) -> Data {
        switch h {
        case .sha1: return Data(Insecure.SHA1.hash(data: d))
        case .sha256: return Data(SHA256.hash(data: d))
        case .sha384: return Data(SHA384.hash(data: d))
        case .sha512: return Data(SHA512.hash(data: d))
        }
    }
    /// Whether the digest in the signature is the one of the document's bytes.
    private static func covers(_ cms: CMS.Signature, _ bytes: Data, stamp: (hash: CMS.Hash, digest: Data, date: Date?)?, format: String) -> Bool {
        if let stamp, let embedded = cms.embedded {
            return digest(bytes, stamp.hash) == stamp.digest && cms.messageDigest == digest(embedded, cms.hash)
        }
        if let embedded = cms.embedded, format == "adbe.pkcs7.sha1" {
            return digest(bytes, .sha1) == embedded && (cms.signedAttributes == nil || cms.messageDigest == digest(embedded, cms.hash))
        }
        // Without attributes the key signed the document itself, which the next step checks.
        return cms.signedAttributes == nil ? cms.embedded == nil : cms.messageDigest == digest(bytes, cms.hash)
    }
    private static func isGenuine(_ cms: CMS.Signature, _ key: SecKey, _ bytes: Data) -> Bool {
        let algorithm: SecKeyAlgorithm
        switch (cms.scheme, cms.hash) {
        case (.rsa, .sha1): algorithm = .rsaSignatureDigestPKCS1v15SHA1
        case (.rsa, .sha256): algorithm = .rsaSignatureDigestPKCS1v15SHA256
        case (.rsa, .sha384): algorithm = .rsaSignatureDigestPKCS1v15SHA384
        case (.rsa, .sha512): algorithm = .rsaSignatureDigestPKCS1v15SHA512
        case (.rsaPSS, .sha1): algorithm = .rsaSignatureDigestPSSSHA1
        case (.rsaPSS, .sha256): algorithm = .rsaSignatureDigestPSSSHA256
        case (.rsaPSS, .sha384): algorithm = .rsaSignatureDigestPSSSHA384
        case (.rsaPSS, .sha512): algorithm = .rsaSignatureDigestPSSSHA512
        case (.ecdsa, .sha1): algorithm = .ecdsaSignatureDigestX962SHA1
        case (.ecdsa, .sha256): algorithm = .ecdsaSignatureDigestX962SHA256
        case (.ecdsa, .sha384): algorithm = .ecdsaSignatureDigestX962SHA384
        case (.ecdsa, .sha512): algorithm = .ecdsaSignatureDigestX962SHA512
        }
        let signed = digest(cms.signedAttributes ?? cms.embedded ?? bytes, cms.hash)
        var error: Unmanaged<CFError>?
        let good = SecKeyVerifySignature(key, algorithm, signed as CFData, cms.signature as CFData, &error)
        error?.release()
        return good
    }
    /// Asks the system whether it knows who issued the certificate, using only what is on this device.
    private static func trust(_ certificate: SecCertificate, _ signer: X509Certificate, others: [X509Certificate], at date: Date) -> Trust {
        var made: SecTrust?
        let chain = [certificate] + others.filter { $0.raw != signer.raw }.compactMap { SecCertificateCreateWithData(nil, $0.raw as CFData) }
        if SecTrustCreateWithCertificates(chain as CFArray, SecPolicyCreateBasicX509(), &made) == errSecSuccess, let trust = made {
            _ = SecTrustSetNetworkFetchAllowed(trust, false)
            _ = SecTrustSetVerifyDate(trust, date as CFDate)
            if SecTrustEvaluateWithError(trust, nil) { return .trusted }
        }
        if let from = signer.notBefore, let to = signer.notAfter, date < from || date > to { return .expired }
        return signer.isSelfIssued ? .selfSigned : .unknown
    }

    /// What was added to the file after this signature.
    private static func change(after s: StoredSignature, later: Int, document: QPDFDocument, data: Data, password: String?) -> Verdict? {
        let rest = data.dropFirst(s.end)
        guard rest.contains(where: { ![0, 9, 10, 12, 13, 32].contains($0) }) else { return nil }
        guard let old = try? QPDFDocument(data: Data(data.prefix(s.end)), password: password) else { return .extended("Something was added to the file after it was signed, and this app can't tell what.") }
        switch VisibleChange.between(old, document) {
        case .pageCount: return .extended("Pages were added or removed after it was signed.")
        case let .pages(changed):
            let list = changed.prefix(8).map { String($0 + 1) }.joined(separator: ", ") + (changed.count > 8 ? " and more" : "")
            return .extended("\(changed.count == 1 ? "Page \(list) is" : "Pages \(list) are") different now, because something was added after it was signed.")
        case .layers: return .extended("Layers were changed after it was signed, so the pages can show other things now.")
        case let .signature(page): return .extended("Another signature was added on page \(page + 1) after it was signed. Check that its box doesn't cover anything.")
        case .values: return .extended("Form fields were filled in after it was signed. The pages themselves didn't change.")
        case let .fieldLooks(page): return .extended("A form field on page \(page + 1) looks different now, because something was added after it was signed.")
        case .scripts: return .extended("What happens when the file is opened was changed after it was signed. The pages look the same.")
        case nil: break
        }
        // Another signature on top is how several people sign one file.
        return later > 0 ? nil : .extended("Something was added after it was signed. The pages look the same.")
    }
}
