import AppTrackingTransparency
import GoogleMobileAds
import Observation
import SwiftUI
import UserMessagingPlatform

/// Ads for people who haven't unlocked. Two kinds only: a small banner on calm screens, and a full-screen ad
/// after a finished job, never before or during work, and never more often than `interval`.
@MainActor @Observable final class Ads: NSObject, FullScreenContentDelegate {
    /// Google's public test units. Replace with your own from AdMob before release.
    enum Unit { static let banner = "ca-app-pub-3940256099942544/2435281174"; static let fullScreen = "ca-app-pub-3940256099942544/4411468910" }
    static let interval: TimeInterval = 180
    static let freeJobs = 2

    private(set) var isReady = false
    @ObservationIgnored private var ad: InterstitialAd?
    @ObservationIgnored private var lastShown = Date.distantPast
    @ObservationIgnored private var jobs = 0
    @ObservationIgnored private var onClose: (() -> Void)?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var isLoading = false

    /// Asks for consent where the law requires it, then loads. Call when the person is past onboarding and `isCalm` is true.
    /// The answers from the network can take a while, so `isCalm` is checked again before each question.
    /// If the person has begun something by then, this stops, and the next call starts over.
    func start(isCalm: @MainActor () -> Bool) async {
        guard isCalm(), !started, !ProcessInfo.processInfo.arguments.contains("-noads") else { return }
        started = true
        try? await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
        guard isCalm() else { started = false; return }
        if let root = Self.root { try? await ConsentForm.loadAndPresentIfRequired(from: root) }
        guard ConsentInformation.shared.canRequestAds, isCalm() else { started = false; return }
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined { _ = await ATTrackingManager.requestTrackingAuthorization() }
        await MobileAds.shared.start()
        isReady = true
        await loadFullScreen()
    }
    private func loadFullScreen() async {
        guard ad == nil, !isLoading else { return }
        isLoading = true; defer { isLoading = false }
        ad = try? await InterstitialAd.load(with: Unit.fullScreen, request: Request()); ad?.fullScreenContentDelegate = self
    }

    /// Call after a result is on screen. Shows an ad only if one is due, then calls `then`.
    func jobFinished(unlocked: Bool, then: @escaping () -> Void = {}) {
        jobs += 1
        // An earlier try may have failed, for example without a connection. This one is for the next job.
        if !unlocked, isReady, ad == nil { Task { await loadFullScreen() } }
        guard !unlocked, isReady, jobs > Self.freeJobs, Date().timeIntervalSince(lastShown) > Self.interval, let ad, let root = Self.root else { return then() }
        onClose = then; lastShown = Date(); ad.present(from: root)
    }
    var canChangePrivacy: Bool { ConsentInformation.shared.privacyOptionsRequirementStatus == .required }
    func changePrivacy() async { if let root = Self.root { try? await ConsentForm.presentPrivacyOptionsForm(from: root) } }

    nonisolated func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) { Task { @MainActor in finish() } }
    nonisolated func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) { Task { @MainActor in finish() } }
    private func finish() { ad = nil; onClose?(); onClose = nil; Task { await loadFullScreen() } }
    static var root: UIViewController? {
        var c = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = c?.presentedViewController { c = next }
        return c
    }
}

/// A banner that takes no space until an ad has loaded, and none at all once unlocked.
struct AdBanner: View {
    @Environment(AppModel.self) private var app
    @State private var loaded = false
    var body: some View {
        if !app.store.isUnlocked, app.ads.isReady {
            GeometryReader { g in BannerHost(width: g.size.width, loaded: $loaded) }
                .frame(height: loaded ? 60 : 1).opacity(loaded ? 1 : 0).clipShape(.rect(cornerRadius: 12, style: .continuous))
                .animation(Motion.settle, value: loaded).accessibilityLabel("Advertisement")
        }
    }
}
private struct BannerHost: UIViewRepresentable {
    let width: CGFloat
    @Binding var loaded: Bool
    func makeCoordinator() -> Coordinator { Coordinator { loaded = $0 } }
    func makeUIView(context: Context) -> BannerView {
        let v = BannerView(adSize: adSizeFor(cgSize: CGSize(width: max(300, width), height: 60)))
        v.adUnitID = Ads.Unit.banner; v.rootViewController = Ads.root; v.delegate = context.coordinator; v.load(Request()); return v
    }
    func updateUIView(_ v: BannerView, context: Context) {}
    final class Coordinator: NSObject, BannerViewDelegate {
        let set: (Bool) -> Void
        init(_ set: @escaping (Bool) -> Void) { self.set = set }
        func bannerViewDidReceiveAd(_ bannerView: BannerView) { set(true) }
        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: any Error) { set(false) }
    }
}
