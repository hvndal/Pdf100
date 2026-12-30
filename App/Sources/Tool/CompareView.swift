import PDFTools
import SwiftUI
import ToolModel
import UIKit

/// Two versions of a document: side by side, faded over each other, or with the differences marked.
struct CompareView: View {
    @Bindable var session: ToolSession
    let old: InputFile
    let new: InputFile
    let onRun: () -> Void
    @State private var model = CompareModel()
    @State private var mode = "side"
    @State private var fade = 50.0
    @State private var zoom: Zoom?
    private struct Zoom: Identifiable { let id = UUID(); let image: UIImage }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) { name(old, "Before"); name(new, "After") }
            Segments(choices: [Choice("side", "Side by side"), Choice("fade", "Overlay"), Choice("marks", "Changes")], value: $mode)
            if let problem = model.problem { NoteBox(text: problem) }
            page.frame(maxHeight: .infinity)
            if mode == "fade" { ValueSlider(title: "Before to after", range: 0...100, step: 1, unit: "%", value: $fade).transition(.opacity) }
            controls
        }
        .animation(Motion.settle, value: mode)
        .padding(.horizontal, Theme.gutter).padding(.top, 8).screen()
        .bottomBar {
            Text(model.summary).font(.caption100).foregroundStyle(Theme.inkSoft).contentTransition(.numericText()).animation(Motion.quick, value: model.summary).accessibilityIdentifier("compareSummary")
            PrimaryButton(session.tool.action, action: onRun).disabled(model.pairs.isEmpty).accessibilityIdentifier("run")
        }
        .task { await model.load(old, new) }
        .task(id: model.index) { await model.show(old, new) }
        .task(id: model.pairs.count) { await model.scan(old, new) }
        .sheet(item: $zoom) { z in ZoomSheet(image: z.image) }
    }
    private func name(_ file: InputFile, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
            Text(file.name).font(.caption100.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    @ViewBuilder private var page: some View {
        if let now = model.current {
            switch mode {
            case "side": HStack(alignment: .top, spacing: 10) { sheet(now.left, "Before"); sheet(now.right, "After") }
            case "fade": ZStack { sheet(now.left, "Before"); sheet(now.right, "After").opacity(fade / 100) }
            default: sheet(now.marks, "Page with the changes marked")
            }
        } else if model.problem == nil { HStack(spacing: 10) { Skeleton(); if mode == "side" { Skeleton() } }.aspectRatio(mode == "side" ? 1.45 : 0.7, contentMode: .fit) } else { Spacer() }
    }
    private func sheet(_ image: UIImage, _ label: String) -> some View {
        Button { zoom = Zoom(image: image) } label: {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit().overlay { Rectangle().strokeBorder(Theme.line, lineWidth: 1) }
        }.buttonStyle(PressStyle(scale: 0.99)).accessibilityLabel(label).accessibilityHint("Opens it larger")
    }
    private var controls: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous page", model.index > 0) { model.index -= 1 }
            Spacer()
            VStack(spacing: 2) {
                Text(model.position).font(.caption100.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                Button("Next change") { if let next = model.nextChange { model.index = next; Haptics.tick() } }
                    .font(.caption100.weight(.semibold)).foregroundStyle(model.nextChange == nil ? Theme.inkSoft : Theme.crimson).disabled(model.nextChange == nil).frame(minHeight: 44)
            }
            Spacer()
            arrow("chevron.right", "Next page", model.index < model.pairs.count - 1) { model.index += 1 }
        }
    }
    private func arrow(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tick() } label: { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? Theme.ink : Theme.inkSoft.opacity(0.5)).frame(width: 52, height: 52).background(Theme.soft, in: .circle) }
            .buttonStyle(PressStyle(scale: 0.94)).disabled(!on).accessibilityLabel(label)
    }
}

/// Matches pages, draws the one on screen and looks for changes in the background.
@MainActor @Observable final class CompareModel {
    struct Images { let left, right, marks: UIImage }
    private(set) var pairs: [PagePair] = []
    private(set) var current: Images?
    private(set) var changed: [Int] = []
    private(set) var checked = 0
    private(set) var problem: String?
    var index = 0

    var nextChange: Int? { changed.first { $0 > index } ?? changed.first { $0 != index } }
    var summary: String {
        if pairs.isEmpty { return problem == nil ? "Matching pages" : " " }
        if checked < pairs.count { return "Checked \(checked) of \(pairs.count) pages" }
        return changed.isEmpty ? "No visible changes" : changed.count == 1 ? "1 page changed" : "\(changed.count) pages changed"
    }
    /// Which page of each file is shown. Pages that were added or removed have no partner.
    var position: String {
        guard pairs.indices.contains(index) else { return " " }
        let p = pairs[index]
        switch (p.left, p.right) {
        case let (l?, r?): return l == r ? "Page \(l + 1)" : "Page \(l + 1), now page \(r + 1)"
        case let (nil, r?): return "Page \(r + 1) is new"
        case let (l?, nil): return "Page \(l + 1) was removed"
        default: return " "
        }
    }
    func load(_ a: InputFile, _ b: InputFile) async {
        guard pairs.isEmpty else { return }
        do { pairs = try await Task.detached(priority: .userInitiated) { try Comparison.pages(a, b) }.value } catch {
            problem = (error as? ToolError)?.message ?? "These files couldn't be compared. Try repairing them first."
        }
    }
    func show(_ a: InputFile, _ b: InputFile) async {
        while pairs.isEmpty, problem == nil { try? await Task.sleep(for: .milliseconds(40)); if Task.isCancelled { return } }
        guard pairs.indices.contains(index) else { return }
        let pair = pairs[index]
        do {
            let r = try await Task.detached(priority: .userInitiated) { try Comparison.image(pair, a, b, width: 1000) }.value
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { current = Images(left: UIImage(cgImage: r.left), right: UIImage(cgImage: r.right), marks: UIImage(cgImage: r.overlay)) }
            problem = nil
        } catch { if !Task.isCancelled { problem = "This page couldn't be drawn. Go to another page." } }
    }
    func scan(_ a: InputFile, _ b: InputFile) async {
        guard !pairs.isEmpty, checked < pairs.count else { return }
        for i in checked..<pairs.count {
            let pair = pairs[i]
            if pair.kind != .same { changed.append(i); checked = i + 1; continue }
            // Same words, but a picture or the layout may still have changed.
            let differs = await Task.detached(priority: .utility) { () -> Bool in
                guard let r = try? Comparison.image(pair, a, b, width: 420) else { return false }
                return PictureDiff.differs(r.left, r.right)
            }.value
            guard !Task.isCancelled else { return }
            if differs { changed.append(i) }
            checked = i + 1
        }
    }
}

/// Says if two pictures of a page look different to a person.
enum PictureDiff {
    static func differs(_ a: CGImage, _ b: CGImage) -> Bool {
        guard abs(Double(a.width) / Double(max(1, a.height)) - Double(b.width) / Double(max(1, b.height))) < 0.02 else { return true }
        let w = min(a.width, b.width), h = min(a.height, b.height)
        guard let x = gray(a, w, h), let y = gray(b, w, h) else { return false }
        var different = 0
        for i in 0..<min(x.count, y.count) where abs(Int(x[i]) - Int(y[i])) > 56 { different += 1 }
        return different > max(3, w * h / 60_000)
    }
    private static func gray(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        guard w > 0, h > 0, let c = PageImage.bitmap(width: w, height: h, gray: true) else { return nil }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self), stride = c.bytesPerRow
        var out: [UInt8] = []
        out.reserveCapacity(w * h)
        for row in 0..<h { out.append(contentsOf: UnsafeBufferPointer(start: bytes + row * stride, count: w)) }
        return out
    }
}

/// A picture to pinch and move around.
private struct ZoomSheet: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ZoomImage(image: image).ignoresSafeArea(edges: .bottom).background(Theme.soft)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.foregroundStyle(Theme.crimson) } }
        }.presentationDragIndicator(.visible)
    }
}
private struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView(), view = context.coordinator.view
        view.image = image; view.contentMode = .scaleAspectFit; view.isAccessibilityElement = true; view.accessibilityLabel = "Page"
        view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(view); scroll.maximumZoomScale = 6; scroll.delegate = context.coordinator; scroll.showsHorizontalScrollIndicator = false; scroll.showsVerticalScrollIndicator = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor), view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView, context: Context) { context.coordinator.view.image = image }
    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        let view = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }
    }
}
