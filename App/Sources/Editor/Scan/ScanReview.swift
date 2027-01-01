import SwiftUI
import UIKit

/// The scanned pages, one at a time. Take one again, turn it, move its corners, or delete it.
struct ScanReview: View {
    let model: ScanModel
    let onClose: () -> Void
    @State private var chosen: UUID?
    @State private var adjusting: ScanPage?

    private var page: ScanPage? { model.pages.first { $0.id == chosen } ?? model.pages.last }
    private var number: Int { (model.pages.firstIndex { $0.id == page?.id } ?? 0) + 1 }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button(action: onClose) { Image(systemName: "chevron.down").font(.system(size: 19, weight: .medium)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.rect) }
                    .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel("Back to scanning").accessibilityIdentifier("review-close")
                Spacer()
                Text("\(number) of \(model.pages.count)").font(.caption100.weight(.semibold)).monospacedDigit().foregroundStyle(.white).contentTransition(.numericText())
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            if let page {
                Image(uiImage: page.preview).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).opacity(model.isBusy ? 0.5 : 1)
                    .overlay { if model.isBusy { ProgressView().tint(.white) } }
                    .accessibilityLabel("Page \(number)")
                    .id(page.result).transition(.opacity)
                if let problem = model.problem { Text(problem).font(.caption100).foregroundStyle(.white).multilineTextAlignment(.center) }
            }
            strip
            buttons
        }
        .padding(.horizontal, 14).padding(.bottom, 8)
        .animation(Motion.settle, value: page?.id)
        .background(ScanLook.dark.ignoresSafeArea()).environment(\.colorScheme, .dark)
        // Chosen right away, so a page that is added meanwhile doesn't take the place of the one on screen.
        .onAppear { if chosen == nil { chosen = model.pages.last?.id } }
        .onChange(of: model.pages.isEmpty) { if model.pages.isEmpty { onClose() } }
        .fullScreenCover(item: $adjusting) { p in
            CornerEditor(page: p) { quad in
                adjusting = nil
                guard let quad, quad != p.quad else { return }
                Task { await model.recut(p.id, to: quad) }
            }
        }
    }
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { i, p in
                    let on = p.id == page?.id
                    Button { chosen = p.id; Haptics.tick() } label: {
                        Image(uiImage: p.preview).resizable().scaledToFill().frame(width: 44, height: 58).clipShape(.rect(cornerRadius: 5, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(on ? Theme.crimsonFill : .white.opacity(0.25), lineWidth: on ? 2.5 : 1) }
                    }
                    .buttonStyle(PressStyle()).accessibilityLabel("Page \(i + 1)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: 68)
    }
    private var buttons: some View {
        HStack(spacing: 0) {
            action("arrow.counterclockwise", "Retake") { if let page { model.retaking = page.id; onClose() } }
            action("rotate.right", "Turn") { if let page { Task { await model.turn(page.id) } } }
            action("crop", "Corners") { adjusting = page }
            action("trash", "Delete") { if let page { withAnimation(Motion.settle) { model.delete(page.id) }; chosen = nil } }
        }
        .disabled(model.isBusy || page == nil)
    }
    private func action(_ icon: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 19, weight: .medium)); Text(title).font(.small) }
                .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).accessibilityLabel("\(title) page \(number)")
    }
}

/// The whole photo with a handle on each corner of the page.
private struct CornerEditor: View {
    let page: ScanPage
    let onDone: (ScanQuad?) -> Void
    @State private var quad: ScanQuad
    @State private var photo: UIImage?
    @State private var dragging: Int?
    private static let names = ["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"]

    init(page: ScanPage, onDone: @escaping (ScanQuad?) -> Void) {
        self.page = page; self.onDone = onDone
        _quad = State(initialValue: page.quad)
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Cancel") { onDone(nil) }.font(.bodyText).foregroundStyle(.white).frame(minWidth: 64, minHeight: 44, alignment: .leading)
                Spacer()
                Text("Corners").font(.rowTitle).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Whole photo") { withAnimation(Motion.settle) { quad = .full }; Haptics.tick() }.font(.bodyText).foregroundStyle(.white).frame(minWidth: 64, minHeight: 44, alignment: .trailing)
            }
            GeometryReader { g in if let photo { picture(photo, in: g.size) } }
            Button { Haptics.tap(); onDone(quad) } label: {
                Text("Done").font(.button100).foregroundStyle(ScanLook.dark).frame(maxWidth: .infinity, minHeight: Theme.buttonHeight).background(.white, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("corners-done")
        }
        .padding(.horizontal, 22).padding(.bottom, 8)
        .background(ScanLook.dark.ignoresSafeArea()).environment(\.colorScheme, .dark)
        .task {
            let url = page.original
            photo = await Task.detached(priority: .userInitiated) { ScanDesk.thumbnail(url, longest: 1600) }.value
            if photo == nil { onDone(nil) }
        }
    }
    private func picture(_ image: UIImage, in room: CGSize) -> some View {
        let scale = min(room.width / max(1, image.size.width), room.height / max(1, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height).accessibilityHidden(true)
            QuadShape(quad: quad, isHole: true).fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            QuadShape(quad: quad, isHole: false).stroke(Theme.crimsonFill, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)).allowsHitTesting(false)
            ForEach(0..<4, id: \.self) { handle($0, size) }
        }
        .coordinateSpace(name: "photo")
        .frame(width: size.width, height: size.height).frame(width: room.width, height: room.height)
    }
    private func handle(_ i: Int, _ size: CGSize) -> some View {
        let p = quad.corners[i]
        return Circle().fill(.white).overlay { Circle().strokeBorder(Theme.crimsonFill, lineWidth: 2.5) }
            .frame(width: 24, height: 24).scaleEffect(dragging == i ? 1.3 : 1)
            // The middle is left open while dragging, so the corner of the paper stays visible.
            .opacity(dragging == i ? 0.6 : 1)
            .frame(width: 56, height: 56).contentShape(.circle)
            .accessibilityElement().accessibilityLabel(Self.names[i])
            .accessibilityValue("\(Int(p.x * 100)) percent from the left, \(Int(p.y * 100)) percent from the top")
            .accessibilityAction(named: "Move left") { nudge(i, -0.02, 0) }
            .accessibilityAction(named: "Move right") { nudge(i, 0.02, 0) }
            .accessibilityAction(named: "Move up") { nudge(i, 0, -0.02) }
            .accessibilityAction(named: "Move down") { nudge(i, 0, 0.02) }
            .position(x: p.x * size.width, y: p.y * size.height)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("photo"))
                .onChanged { v in
                    if dragging != i { dragging = i; Haptics.tick() }
                    quad = quad.moving(i, to: CGPoint(x: v.location.x / size.width, y: v.location.y / size.height))
                }
                .onEnded { _ in dragging = nil })
    }
    private func nudge(_ i: Int, _ dx: CGFloat, _ dy: CGFloat) { let p = quad.corners[i]; quad = quad.moving(i, to: CGPoint(x: p.x + dx, y: p.y + dy)) }
}

private struct QuadShape: Shape {
    let quad: ScanQuad
    /// Everything around the outline instead of the outline itself.
    let isHole: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isHole { p.addRect(rect) }
        p.addLines(quad.corners.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        p.closeSubpath()
        return p
    }
}
