import SwiftUI

/// Explains the one-time unlock. It removes ads and nothing else: every tool is free either way.
struct UnlockSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var couldNotLoad = false
    @State private var isRestoring = false
    @State private var message: Message?
    private struct Message: Equatable { let text: String; let isProblem: Bool }
    private let benefits = ["No banners", "No full-screen ads after a job", "Works on every iPhone with your Apple Account"]

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                MascotView(mood: app.store.isUnlocked ? .happy : .idle).frame(width: 200).padding(.top, 36)
                if app.store.isUnlocked { done } else { offer }
            }
            .padding(.horizontal, Theme.gutter).padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .bottomBar { if app.store.isUnlocked { PrimaryButton("Done") { dismiss() } } else { buttons } }
        .background(Theme.paper.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect) }
                .padding(12).accessibilityLabel("Close").accessibilityIdentifier("close-unlock")
        }
        .presentationCornerRadius(28)
        .animation(Motion.settle, value: app.store.isUnlocked)
        .task { await loadPrice() }
    }

    private var offer: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("PDF 100 without ads").font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text("All 100 tools stay free. This only removes the ads.").font(.bodyText).foregroundStyle(Theme.inkSoft)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Card(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(benefits, id: \.self) { b in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.crimson).accessibilityHidden(true)
                            Text(b).font(.bodyText).foregroundStyle(Theme.ink)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            price
            if let message {
                if message.isProblem { NoteBox(text: message.text) } else { Text(message.text).font(.caption100).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center) }
            }
        }
    }
    private var price: some View {
        VStack(spacing: 4) {
            if let price = app.store.price {
                Text(price).font(.screenTitle).foregroundStyle(Theme.ink).transition(.opacity).accessibilityIdentifier("price")
            } else if couldNotLoad {
                VStack(spacing: 4) {
                    Text("The price couldn't be loaded.").font(.bodyText).foregroundStyle(Theme.ink)
                    Button("Try again") { Task { await loadPrice() } }.font(.rowTitle).foregroundStyle(Theme.crimson).frame(minHeight: 44)
                }
            } else {
                Skeleton(radius: 10).frame(width: 110, height: 40).accessibilityLabel("Loading the price")
            }
            Text("One payment. Yours for good.").font(.caption100).foregroundStyle(Theme.inkSoft)
        }
        .animation(Motion.quick, value: app.store.price)
    }
    private var done: some View {
        VStack(spacing: 6) {
            Text("Ads are removed").font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text("Thank you for supporting PDF 100.").font(.bodyText).foregroundStyle(Theme.inkSoft)
        }
        .multilineTextAlignment(.center)
    }
    @ViewBuilder private var buttons: some View {
        PrimaryButton("Remove ads", isBusy: app.store.isBuying) { buy() }.disabled(app.store.price == nil).accessibilityIdentifier("buy")
        Button { restore() } label: {
            HStack(spacing: 8) { if isRestoring { ProgressView() }; Text("Restore purchase") }.font(.bodyText).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .disabled(isRestoring || app.store.isBuying)
    }

    private func loadPrice() async {
        couldNotLoad = false
        await app.store.load()
        couldNotLoad = app.store.price == nil
    }
    private func show(_ text: String, problem: Bool) { withAnimation(Motion.settle) { message = Message(text: text, isProblem: problem) } }
    private func buy() {
        message = nil
        Task {
            do {
                if try await app.store.buy() { Haptics.success() }
            } catch Store.Problem.pending {
                show("Your purchase is waiting for approval. The ads go away as soon as it's approved, so there's nothing more to do.", problem: false)
            } catch Store.Problem.unavailable {
                show("The App Store can't be reached right now. Check your connection and try again.", problem: true)
            } catch {
                Haptics.error()
                show("The App Store couldn't confirm the purchase. If you were charged, tap Restore purchase. Otherwise, try again.", problem: true)
            }
        }
    }
    private func restore() {
        message = nil; isRestoring = true
        Task {
            defer { isRestoring = false }
            do {
                if try await app.store.restore() { Haptics.success() } else { show("No earlier purchase was found on this Apple Account.", problem: false) }
            } catch is CancellationError {
                // They changed their mind, so there's nothing to report.
            } catch { show("The App Store couldn't be reached. Check your connection and try again.", problem: true) }
        }
    }
}
