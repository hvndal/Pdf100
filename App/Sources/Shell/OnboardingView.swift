import SwiftUI
import ToolModel

/// Three short pages: what the app is, that files stay on the phone, and a first file to start with.
struct OnboardingView: View {
    /// Called once, with the first files if the person picked some.
    let onDone: ([InputFile]) -> Void
    @State private var page: Int? = 0
    @State private var source: FileSource?
    @Environment(\.accessibilityReduceMotion) private var still
    private var current: Int { page ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip") { onDone([]) }
                    .font(.bodyText).foregroundStyle(Theme.inkSoft)
                    .frame(minWidth: 60, minHeight: 44).contentShape(.rect)
                    .accessibilityIdentifier("skip")
            }
            .padding(.horizontal, 8)
            pages
            dots.padding(.vertical, 16)
            buttons.padding(.horizontal, Theme.gutter).padding(.bottom, 8)
        }
        .screen()
        .fileSource($source, kinds: FileKind.openable, allowsMany: true) { onDone($0) }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                OnboardingPage(title: "All your PDF tools in one place",
                               text: "Merge, sign, scan, shrink and more. No digging through menus to find the right one.", isCurrent: current == 0) { WelcomePicture() }
                    .containerRelativeFrame(.horizontal).id(0)
                OnboardingPage(title: "Your files stay on your iPhone",
                               text: "Everything happens on this device. Your documents are never sent anywhere.", isCurrent: current == 1) { PrivacyPicture(isCurrent: current == 1) }
                    .containerRelativeFrame(.horizontal).id(1)
                OnboardingPage(title: "Start with a file",
                               text: "Pick a PDF and the app suggests what you can do with it.", isCurrent: current == 2) { FirstFilePicture(isCurrent: current == 2) }
                    .containerRelativeFrame(.horizontal).id(2)
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(i == current ? Theme.crimson : Theme.inkSoft.opacity(0.35)).frame(width: i == current ? 20 : 6, height: 6)
            }
        }
        .animation(Motion.settle, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(current + 1) of 3")
    }

    @ViewBuilder private var buttons: some View {
        if current < 2 {
            PrimaryButton("Continue") { withAnimation(still ? Motion.quick : Motion.settle) { page = current + 1 } }
        } else {
            VStack(spacing: 8) {
                PrimaryButton("Choose a file") { source = .files }
                SecondaryButton("Scan a document", icon: "doc.viewfinder") { Haptics.tap(); source = .camera }
                Button("I'll do this later") { onDone([]) }
                    .font(.bodyText).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 44)
            }
            .transition(.opacity)
        }
    }
}

private struct OnboardingPage<Picture: View>: View {
    let title: String
    let text: String
    let isCurrent: Bool
    @ViewBuilder let picture: Picture
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        // Scrolls only when large text doesn't fit.
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    moving.frame(maxWidth: .infinity, maxHeight: .infinity)
                    words.padding(.horizontal, Theme.gutter)
                }
                .frame(minHeight: g.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: isCurrent, initial: true) { _, now in
            if now { withAnimation(Motion.settle.delay(0.08)) { shown = true } }
        }
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.bodyText).foregroundStyle(Theme.inkSoft).lineSpacing(3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || still ? 0 : 12)
    }
    /// The picture moves a fifth slower than the page, so it seems to sit behind the words.
    @ViewBuilder private var moving: some View {
        if still { picture } else {
            picture.frame(maxWidth: .infinity).visualEffect { content, proxy in
                content.offset(x: -0.2 * proxy.frame(in: .scrollView(axis: .horizontal)).minX)
            }
        }
    }
}

private struct WelcomePicture: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.tint).frame(width: 300, height: 300)
            MascotView(mood: .wave).frame(width: 300)
        }
        .padding(.vertical, 16)
    }
}

private struct PrivacyPicture: View {
    let isCurrent: Bool
    @State private var ticked = false
    @Environment(\.accessibilityReduceMotion) private var still
    private let facts = ["Nothing is uploaded", "No account needed", "Works without internet"]
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "shield").font(.system(size: 52, weight: .medium)).foregroundStyle(Theme.crimson)
                .frame(width: 132, height: 132).background(Theme.tint, in: .circle).padding(.bottom, 14)
                .accessibilityHidden(true)
            ForEach(Array(facts.enumerated()), id: \.offset) { i, fact in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.crimson)
                        .scaleEffect(ticked || still ? 1 : 0.1).opacity(ticked ? 1 : 0)
                        .animation(Motion.bounce.delay(0.2 + Double(i) * 0.09), value: ticked)
                        .accessibilityHidden(true)
                    Text(fact).font(.caption100.weight(.medium)).foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Theme.card, in: .capsule).overlay { Capsule().strokeBorder(Theme.line) }
            }
        }
        .padding(.vertical, 16)
        .onChange(of: isCurrent, initial: true) { _, now in
            if now { ticked = true }
        }
    }
}

/// An example of the file screen. It is a picture, not buttons.
private struct FirstFilePicture: View {
    let isCurrent: Bool
    private let tools: [ToolID] = ["ocr", "compress", "sign"]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                PaperIcon().frame(width: 40, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lease agreement.pdf").font(.rowTitle).foregroundStyle(Theme.ink)
                    Text("14 pages, 38 MB").font(.small).foregroundStyle(Theme.inkSoft)
                }
            }
            .padding(.bottom, 6)
            Text("Suggested").font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
            ForEach(tools.compactMap { Catalog.tool($0) }) { tool in
                HStack(spacing: 12) {
                    Image(systemName: tool.icon).foregroundStyle(Theme.crimson).frame(width: 22)
                    Text(tool.name).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                }
                .font(.caption100.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 40)
                .background(Theme.soft, in: .rect(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16).frame(maxWidth: 300)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line) }
        .shadow(color: .black.opacity(0.08), radius: 20, y: 10)
        .padding(.vertical, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example: for a scanned file, the app suggests making it searchable, compressing it or signing it.")
    }
}

/// A tiny page with a few lines, for places where no real thumbnail exists.
struct PaperIcon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.card)
            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line) }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(Theme.inkSoft.opacity(0.45)).frame(width: 14, height: 3)
                    ForEach(0..<3, id: \.self) { i in Capsule().fill(Theme.line).frame(width: i == 1 ? 18 : 24, height: 2) }
                }
                .padding(7)
            }
            .accessibilityHidden(true)
    }
}
