import CryptoKit
import Foundation
import Security

/// A signature or initials kept for later. The picture is a PNG with a see-through background.
struct SavedSignature: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case signature, initials }
    var id = UUID()
    var kind: Kind
    var created = Date()
    var picture: Data
    var width: Double
    var height: Double
    var size: CGSize { CGSize(width: width, height: height) }
}

/// Holds the secret that signatures are locked with.
protocol VaultKeyStore: Sendable {
    /// Nil if no key was made yet. Throws if there is one but it can't be read right now.
    func load() throws -> SymmetricKey?
    func save(_ key: SymmetricKey) throws
}

enum VaultProblem: Error, Equatable { case noKey(Int), unreadable }

/// Keeps the key in the Keychain of this device. It never leaves it: not to iCloud, not into a backup.
struct KeychainKeyStore: VaultKeyStore {
    var service = "com.pdf100.app.signatures"
    var account = "vault-key"
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }

    func load() throws -> SymmetricKey? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data, data.count == 32 else { throw VaultProblem.noKey(Int(status)) }
        return SymmetricKey(data: data)
    }
    func save(_ key: SymmetricKey) throws {
        var q = query
        q[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultProblem.noKey(Int(status)) }
    }
}

#if targetEnvironment(simulator)
/// Simulator builds that aren't signed have no Keychain. The simulator has no protected storage either way, so tests keep the key in a file there.
/// None of this is part of the app on a phone.
struct SimulatorKeyStore: VaultKeyStore {
    let keychain = KeychainKeyStore()
    private var url: URL { URL.applicationSupportDirectory.appending(path: "simulator-key") }
    func load() throws -> SymmetricKey? {
        if let key = try? keychain.load() { return key }
        return (try? Data(contentsOf: url)).map { SymmetricKey(data: $0) }
    }
    func save(_ key: SymmetricKey) throws {
        do { try keychain.save(key) } catch {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            try key.withUnsafeBytes { Data($0) }.write(to: url)
        }
    }
}
#endif

/// Stores signatures on this iPhone only. Each one is a file encrypted with AES-GCM, readable only while the phone is unlocked.
struct SignatureVault: Sendable {
    let folder: URL
    let keys: any VaultKeyStore

    init(folder: URL, keys: any VaultKeyStore) { self.folder = folder; self.keys = keys }
    /// The vault the app uses.
    static let app: SignatureVault = {
        let folder = URL.applicationSupportDirectory.appending(path: "Signatures", directoryHint: .isDirectory)
        #if targetEnvironment(simulator)
        return SignatureVault(folder: folder, keys: SimulatorKeyStore())
        #else
        return SignatureVault(folder: folder, keys: KeychainKeyStore())
        #endif
    }()

    private func url(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).signature") }

    /// Newest first. A file that can't be opened, for example after moving to a new phone, is skipped and left alone.
    func all() throws -> [SavedSignature] {
        guard let names = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let files = names.filter { $0.pathExtension == "signature" }
        guard !files.isEmpty, let key = try keys.load() else { return [] }
        return files.compactMap { try? Self.open(Data(contentsOf: $0), with: key) }.sorted { $0.created > $1.created }
    }
    func save(_ s: SavedSignature) throws {
        let key = try currentKey()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var home = folder
        var values = URLResourceValues()
        // Backups can't be opened without the key, and the key stays here, so there is no point in backing them up.
        values.isExcludedFromBackup = true
        try? home.setResourceValues(values)
        try Self.seal(s, with: key).write(to: url(s.id), options: [.atomic, .completeFileProtection])
    }
    func delete(_ id: UUID) throws {
        let file = url(id)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
    private func currentKey() throws -> SymmetricKey {
        if let key = try keys.load() { return key }
        let key = SymmetricKey(size: .bits256)
        try keys.save(key)
        return key
    }

    static func seal(_ s: SavedSignature, with key: SymmetricKey) throws -> Data {
        guard let sealed = try AES.GCM.seal(JSONEncoder().encode(s), using: key).combined else { throw VaultProblem.unreadable }
        return sealed
    }
    static func open(_ data: Data, with key: SymmetricKey) throws -> SavedSignature {
        try JSONDecoder().decode(SavedSignature.self, from: AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key))
    }
}
