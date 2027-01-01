import Foundation
import Testing
@testable import PDF100
@Test func hasProduct() { #expect(Store.productID == "com.pdf100.app.lifetime") }
/// A confirmed purchase removes the ads by itself. A refunded one doesn't, and neither does anything else.
@Test func aConfirmedPurchaseUnlocks() {
    #expect(Store.unlocks("com.pdf100.app.lifetime", revoked: nil))
    #expect(!Store.unlocks("com.pdf100.app.lifetime", revoked: Date()) && !Store.unlocks("com.pdf100.app.other", revoked: nil))
}
