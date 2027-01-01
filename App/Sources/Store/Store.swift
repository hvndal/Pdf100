import Foundation
import Observation
import StoreKit

/// The one-time unlock that removes ads. Prices come from the App Store, already right for the person's country.
@MainActor @Observable final class Store {
    nonisolated static let productID = "com.pdf100.app.lifetime"
    enum Problem: Error { case unavailable, pending, failed }
    /// Remembered so ads never flash before the App Store answers. The App Store's answer always wins.
    private(set) var isUnlocked = UserDefaults.standard.bool(forKey: "unlocked")
    private(set) var product: Product?
    private(set) var isBuying = false
    @ObservationIgnored private var updates: Task<Void, Never>?

    func start() async {
        updates = updates ?? Task { [weak self] in
            for await result in Transaction.updates { if case let .verified(t) = result { await self?.take(t) } else { await self?.check() } }
        }
        await check()
        await load()
    }
    func load() async { if product == nil { product = try? await Product.products(for: [Self.productID]).first } }
    /// "$6.99" in the person's currency, or nil while loading.
    var price: String? { product?.displayPrice }

    /// Returns true if unlocked, false if the person changed their mind.
    func buy() async throws -> Bool {
        await load()
        guard let product else { throw Problem.unavailable }
        isBuying = true; defer { isBuying = false }
        switch try await product.purchase() {
        case let .success(.verified(t)):
            await take(t)
            // Silence would leave someone who just paid with ads and no explanation.
            guard isUnlocked else { throw Problem.failed }
            return true
        case .success: throw Problem.failed
        case .pending: throw Problem.pending
        case .userCancelled: return false
        @unknown default: return false
        }
    }
    /// Returns true if an earlier purchase was found. Throws `CancellationError` if the person closed Apple's sign-in box.
    func restore() async throws -> Bool {
        do { try await AppStore.sync() } catch StoreKitError.userCancelled { throw CancellationError() }
        await check()
        return isUnlocked
    }
    /// A purchase the App Store has confirmed counts at once. Its list of purchases can be a moment behind, and on some phones it stays empty.
    private func take(_ t: Transaction) async {
        await t.finish()
        if Self.unlocks(t.productID, revoked: t.revocationDate) { remember(true) } else { await check() }
    }
    private func check() async {
        var owned = false
        for await result in Transaction.currentEntitlements { if case let .verified(t) = result, Self.unlocks(t.productID, revoked: t.revocationDate) { owned = true } }
        // A second place to look, for phones where the list comes back empty. A refund shows here too.
        if !owned, case let .verified(t)? = await Transaction.latest(for: Self.productID) { owned = Self.unlocks(t.productID, revoked: t.revocationDate) }
        remember(owned)
    }
    nonisolated static func unlocks(_ id: String, revoked: Date?) -> Bool { id == productID && revoked == nil }
    private func remember(_ owned: Bool) {
        if isUnlocked != owned { isUnlocked = owned }
        UserDefaults.standard.set(owned, forKey: "unlocked")
    }
}
