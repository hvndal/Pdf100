import CryptoKit
import FormatKit
import Foundation
import Security
import ToolModel

/// A private key with its certificate.
struct SigningIdentity {
    let key: SecKey
    let certificate: X509Certificate
    /// Certificates of whoever issued it, as far as the file holds them.
    let chain: [Data]

    /// Opens a .p12 or .pfx file. The key stays in memory and is never added to the keychain on iPhone.
    static func open(_ data: Data, password: String) throws -> SigningIdentity {
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        #if os(macOS)
        // On a Mac the default is the login keychain.
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        #endif
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        if status == errSecAuthFailed || status == errSecPkcs12VerifyFailure {
            throw password.isEmpty ? ToolError("This certificate needs its password", "Type the password you got with the file.") : ToolError("That password doesn't open the certificate", "Check capital letters and try again.")
        }
        guard status == errSecSuccess, let list = items as? [[String: Any]] else {
            throw ToolError("This certificate file couldn't be opened", "Export it again as a .p12 or .pfx file, with its private key.")
        }
        for item in list {
            guard let value = item[kSecImportItemIdentity as String] else { continue }
            let identity = value as! SecIdentity
            var found: SecCertificate?, key: SecKey?
            guard SecIdentityCopyCertificate(identity, &found) == errSecSuccess, let certificate = found, SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
                  let parsed = X509Certificate(SecCertificateCopyData(certificate) as Data) else { continue }
            let chain = (item[kSecImportItemCertChain as String] as? [SecCertificate] ?? []).map { SecCertificateCopyData($0) as Data }.filter { $0 != parsed.raw }
            return SigningIdentity(key: key, certificate: parsed, chain: chain)
        }
        throw ToolError("There's no private key in this file", "Signing needs a .p12 or .pfx file that holds both the certificate and its private key.")
    }

    /// Signs with SHA-256.
    func sign(_ data: Data) throws -> Data {
        let algorithm: SecKeyAlgorithm = certificate.isElliptic ? .ecdsaSignatureMessageX962SHA256 : .rsaSignatureMessagePKCS1v15SHA256
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, algorithm, data as CFData, &error) else {
            error?.release()
            throw ToolError("This key can't be used for signing", "Ask whoever issued the certificate for one with an RSA or elliptic curve key.")
        }
        return signature as Data
    }
    func seal(_ digest: Data) throws -> Data {
        try CMS.sign(digest: digest, certificate: certificate, certificateHash: Data(SHA256.hash(data: certificate.raw)), chain: chain, sign: sign)
    }
}
