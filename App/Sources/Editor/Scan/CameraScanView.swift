import PhotosUI
import SwiftUI
import ToolModel
import UIKit

/// Photographs paper. Finds the page, takes the picture when it is held still, and straightens it.
/// Gives back one JPEG per page, or nothing if the person changes their mind.
struct CameraScanView: View {
    let onDone: ([InputFile]) -> Void
    @State private var model: ScanModel?

    init(onDone: @escaping ([InputFile]) -> Void) { self.onDone = onDone }
    var body: some View {
        ZStack {
            ScanLook.dark.ignoresSafeArea()
            if let model { ScanScreen(model: model, onDone: onDone) }
        }
        // Made here and not in init, because SwiftUI may build this view many times.
        .onAppear { if model == nil { model = ScanModel() } }
    }
}

enum ScanLook {
    static let dark = Color(red: 0x14 / 255, green: 0x13 / 255, blue: 0x15 / 255)
}

private struct ScanScreen: View {
    @Bindable var model: ScanModel
    let onDone: ([InputFile]) -> Void
    @State private var asksToLeave = false
    @State private var isReviewing = false
    @State private var showsPhotos = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var flash = 0.0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch model.access {
            case .unknown: explanation
            case .denied: denied
            case .ready: if model.failed { noCamera("The camera isn't available right now", "Another app may be using it. You can also choose pictures you already have.") } else { camera }
            case .missing: noCamera("This device has no camera", "Choose pictures of your pages instead. They are straightened the same way.")
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: phase) { if phase == .active { model.recheck(); model.start() } }
        .onChange(of: model.access) { model.start() }
        .photosPicker(isPresented: $showsPhotos, selection: $picked, maxSelectionCount: model.retaking == nil ? 50 : 1, selectionBehavior: .ordered, matching: .images)
        .onChange(of: picked) { load() }
        .onChange(of: showsPhotos || asksToLeave || isReviewing) { _, isCovered in model.isPaused = isCovered }
        .sheet(isPresented: $asksToLeave) {
            LeaveSheet(title: model.pages.count == 1 ? "Throw away this page?" : "Throw away \(model.pages.count) pages?", text: "They haven't been saved yet.", stay: "Keep scanning", leave: "Throw away") {
                asksToLeave = false
                cancel()
            }
        }
        .fullScreenCover(isPresented: $isReviewing) { ScanReview(model: model) { isReviewing = false } }
    }

    // MARK: Leaving

    private func close() { if model.pages.isEmpty { cancel() } else { asksToLeave = true } }
    private func cancel() {
        model.stop()
        model.throwAway()
        onDone([])
    }
    private func finish() {
        guard !model.pages.isEmpty, !model.isBusy else { return }
        model.stop()
        Haptics.success()
        onDone(model.finished().map { InputFile(url: $0) })
    }
    private func load() {
        guard !picked.isEmpty else { return }
        let items = picked
        picked = []
        model.add(items.map { item in { try? await item.loadTransferable(type: Data.self) } })
    }

    // MARK: The camera

    private var camera: some View {
        VStack(spacing: 0) {
            top
            ZStack(alignment: .bottom) {
                CameraPreview(session: model.worker.session, quad: model.quad, progress: held)
                Color.white.opacity(flash).allowsHitTesting(false)
                if let status { pill(status).padding(.bottom, 18).accessibilityAddTraits(.updatesFrequently) }
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous)).padding(.horizontal, 8)
            controls
        }
        .environment(\.colorScheme, .dark)
    }
    private var held: Double { if case let .holding(share) = model.step { return share }; return 0 }
    private var status: String? {
        if let problem = model.problem { return problem }
        if let loading { return loading }
        if model.isBusy { return "Straightening" }
        if model.retaking != nil { return "Take this page again" }
        guard model.isAuto else { return nil }
        switch model.step {
        case .searching: return "Point at a page"
        case .holding: return "Hold steady…"
        case .waiting: return "Next page"
        case .capture: return nil
        }
    }
    private var loading: String? { model.loading.map { $0.count == 1 ? "Loading" : "Loading \($0.number) of \($0.count)" } }
    private func pill(_ text: String) -> some View {
        Text(text).font(.caption100.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 9).background(Color.black.opacity(0.6), in: .capsule).padding(.horizontal, 20)
    }
    private var top: some View {
        HStack {
            icon("xmark", "Close") { close() }.accessibilityIdentifier("close")
            Spacer()
            Button { model.isAuto.toggle(); Haptics.tick() } label: {
                HStack(spacing: 6) { Image(systemName: "sparkles"); Text("Auto") }.font(.caption100.weight(.semibold))
                    .foregroundStyle(model.isAuto ? ScanLook.dark : .white).padding(.horizontal, 14).frame(minHeight: 34)
                    .background(model.isAuto ? Color.white : Color.white.opacity(0.16), in: .capsule).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(PressStyle()).accessibilityLabel("Take pictures automatically").accessibilityValue(model.isAuto ? "On" : "Off")
            Spacer()
            icon(model.usesFlash ? "bolt.fill" : "bolt.slash", "Flash") { model.usesFlash.toggle(); Haptics.tick() }
                .accessibilityValue(model.usesFlash ? "On" : "Off").opacity(model.isLive && !model.worker.hasFlash ? 0 : 1)
        }
        .padding(.horizontal, 10).padding(.bottom, 6)
    }
    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 19, weight: .medium)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(label)
    }
    private var controls: some View {
        HStack {
            stack.frame(maxWidth: .infinity, alignment: .leading)
            Button { shoot() } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 76, height: 76)
                    Circle().fill(.white).frame(width: 60, height: 60)
                }
                .opacity(model.isBusy ? 0.5 : 1)
            }
            .buttonStyle(PressStyle(scale: 0.92)).disabled(model.isBusy || !model.isLive).accessibilityLabel("Take picture").accessibilityIdentifier("shutter")
            doneButton.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .onChange(of: model.pages.count) { blink() }
    }
    private func shoot() { model.problem = nil; model.capture() }
    /// A short white blink, like a shutter. With Reduce Motion the counter is enough.
    private func blink() {
        guard !still, model.isLive else { return }
        flash = 0.5
        withAnimation(.easeOut(duration: 0.3)) { flash = 0 }
    }
    @ViewBuilder private var stack: some View {
        if let last = model.pages.last {
            Button { Haptics.tap(); isReviewing = true } label: {
                Image(uiImage: last.preview).resizable().scaledToFill().frame(width: 46, height: 60).clipShape(.rect(cornerRadius: 6, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Text("\(model.pages.count)").font(.small.weight(.bold)).monospacedDigit().foregroundStyle(Theme.onCrimson).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                            .background(Theme.crimsonFill, in: .capsule).offset(x: 10, y: -10).contentTransition(.numericText())
                    }
                    .frame(minWidth: 60, minHeight: 70, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(PressStyle()).transition(.opacity)
            .accessibilityLabel(model.pages.count == 1 ? "1 page. Check it" : "\(model.pages.count) pages. Check them").accessibilityIdentifier("scanned-pages")
        }
    }
    @ViewBuilder private var doneButton: some View {
        if !model.pages.isEmpty {
            Button { finish() } label: {
                Text("Done").font(.button100).foregroundStyle(ScanLook.dark).padding(.horizontal, 20).frame(minHeight: 44).background(.white, in: .capsule)
            }
            .buttonStyle(PressStyle()).disabled(model.isBusy).opacity(model.isBusy ? 0.5 : 1).accessibilityIdentifier("scan-done")
        }
    }

    // MARK: Without a camera

    private func badge(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 38, weight: .medium)).foregroundStyle(Theme.crimson).frame(width: 96, height: 96).background(Theme.tint, in: .circle).accessibilityHidden(true)
    }
    private func page<Buttons: View>(_ icon: String, _ title: String, _ text: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(spacing: 0) {
            CloseBar(label: "Close") { close() }.padding(.horizontal, Theme.gutter)
            ScrollView {
                VStack(spacing: 12) {
                    badge(icon).padding(.top, 70).padding(.bottom, 12)
                    Text(title).font(.screenTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(text).font(.bodyText).foregroundStyle(Theme.inkSoft)
                }
                .multilineTextAlignment(.center).padding(.horizontal, 32).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .bottomBar { buttons() }
        .background(Theme.paper.ignoresSafeArea())
    }
    /// Shown before iOS asks, so the question doesn't come out of nowhere.
    private var explanation: some View {
        page("camera", "Scan with your camera", "PDF 100 uses the camera only while you scan. Pictures stay on your iPhone.") {
            PrimaryButton("Continue") { Task { await model.ask() } }.accessibilityIdentifier("camera-continue")
            SecondaryButton("Not now") { cancel() }
        }
    }
    private var denied: some View {
        page("camera", "The camera is turned off", "Turn on Camera for PDF 100 in Settings to scan. You can also choose pictures you already have.") {
            PrimaryButton("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            photoButtons
        }
    }
    private func noCamera(_ title: String, _ text: String) -> some View { page("photo.on.rectangle", title, text) { photoButtons } }
    @ViewBuilder private var photoButtons: some View {
        if let problem = model.problem { FieldNote(text: problem, isProblem: true) }
        if model.isBusy { HStack(spacing: 10) { ProgressView().tint(Theme.crimson); if let loading { Text(loading).font(.caption100).foregroundStyle(Theme.inkSoft).monospacedDigit() } }.frame(minHeight: 44) }
        if model.pages.isEmpty {
            SecondaryButton("Choose photos", icon: "photo") { Haptics.tap(); showsPhotos = true }.disabled(model.isBusy).accessibilityIdentifier("scan-photos")
        } else {
            HStack(spacing: 10) {
                SecondaryButton("Add more", icon: "photo") { Haptics.tap(); showsPhotos = true }.disabled(model.isBusy)
                SecondaryButton(model.pages.count == 1 ? "Check 1 page" : "Check \(model.pages.count) pages") { Haptics.tap(); isReviewing = true }.disabled(model.isBusy)
            }
            PrimaryButton(model.retaking == nil ? "Done" : "Choose another photo") { if model.retaking == nil { finish() } else { showsPhotos = true } }.disabled(model.isBusy).accessibilityIdentifier("scan-done")
        }
    }
}
