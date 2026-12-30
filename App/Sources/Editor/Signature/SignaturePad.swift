import PhotosUI
import SwiftUI
import ToolModel
import UIKit

/// The sheet for a new signature: draw it, type it, or photograph one on paper.
struct SignaturePad: View {
    var kind = SavedSignature.Kind.signature
    let onSave: (SavedSignature) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var way = Way.draw
    @State private var color = SignatureArt.black
    @State private var strokes: [[InkBrush.Dab]] = []
    @State private var words = ""
    @State private var font = SignatureArt.fonts[0].name
    @State private var scan: SavedSignature?
    @State private var photo: Data?
    @State private var picked: PhotosPickerItem?
    @State private var showsPhotos = false
    @State private var showsCamera = false
    @State private var isReading = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    private enum Way: String, CaseIterable { case draw, type, scan
        var title: String { switch self { case .draw: "Draw"; case .type: "Type"; case .scan: "Scan" } } }

    private var noun: String { kind == .initials ? "initials" : "signature" }
    private var title: String {
        switch way { case .draw: "Draw your \(noun)"; case .type: "Type your \(kind == .initials ? "initials" : "name")"; case .scan: "Scan your \(noun)" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Segments(choices: Way.allCases.map { Choice($0.rawValue, $0.title) }, value: Binding(get: { way.rawValue }, set: { choose(Way(rawValue: $0) ?? .draw) }))
                area
                if let problem { FieldNote(text: problem, isProblem: true) }
                tools
                PrimaryButton("Save \(noun)", isBusy: isReading) { save() }.disabled(!isReady).accessibilityIdentifier("save-signature")
                Text("Saved on this iPhone only.").font(.small).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 28).padding(.bottom, 16)
        }
        // Dragging on the pad must draw, not scroll.
        .scrollDisabled(way == .draw && !isLarge)
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.card.ignoresSafeArea())
        .presentationDetents(way == .draw ? [.height(470), .large] : [.height(520), .large])
        .presentationDragIndicator(.visible).presentationCornerRadius(28)
        .photosPicker(isPresented: $showsPhotos, selection: $picked, matching: .images)
        .fullScreenCover(isPresented: $showsCamera) {
            CameraScanView { files in
                showsCamera = false
                guard let url = files.first?.url else { return }
                read { try? Data(contentsOf: url) }
            }
        }
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            read { try? await item.loadTransferable(type: Data.self) }
        }
    }
    @Environment(\.dynamicTypeSize) private var type
    private var isLarge: Bool { type.isAccessibilitySize }
    private var isReady: Bool {
        switch way { case .draw: !strokes.isEmpty; case .type: !words.trimmingCharacters(in: .whitespaces).isEmpty; case .scan: scan != nil }
    }
    private func choose(_ w: Way) {
        withAnimation(Motion.settle) { way = w; problem = nil }
        isTyping = w == .type
    }

    // MARK: The pad

    @ViewBuilder private var area: some View {
        switch way {
        case .draw:
            ZStack(alignment: .topLeading) {
                paper
                Color(red: 0xD5 / 255, green: 0xD0 / 255, blue: 0xC8 / 255).frame(height: 1).padding(.horizontal, 24).padding(.top, 124).accessibilityHidden(true)
                InkPad(strokes: $strokes, color: color)
            }
            .frame(height: 170).clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
        case .type:
            TextField(kind == .initials ? "Your initials" : "Your name", text: $words).focused($isTyping).textContentType(kind == .initials ? nil : .name).autocorrectionDisabled()
                .submitLabel(.done).modifier(FieldBox(isActive: isTyping)).accessibilityIdentifier("signature-name")
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { ForEach(SignatureArt.fonts, id: \.name) { fontTile($0.name, $0.title) } }.padding(.vertical, 2) }
        case .scan:
            ZStack {
                paper
                if let scan { SignaturePicture(signature: scan).padding(18).transition(.opacity) } else if isReading { ProgressView().tint(Theme.crimson) } else {
                    Text("Sign on white paper with a dark pen. Only the ink is kept.").font(.bodyText).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center).padding(24)
                }
            }
            .frame(height: 150)
            HStack(spacing: 10) {
                SecondaryButton("Camera", icon: "camera") { Haptics.tap(); showsCamera = true }
                SecondaryButton("Photos", icon: "photo") { Haptics.tap(); showsPhotos = true }
            }
        }
    }
    private var paper: some View {
        // Always paper colored, also in the dark: ink is black or blue.
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Color(red: 0xFB / 255, green: 0xFA / 255, blue: 0xF8 / 255))
            .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
    }
    private func fontTile(_ name: String, _ title: String) -> some View {
        let on = name == font, sample = words.isEmpty ? (kind == .initials ? "AB" : "Your name") : words
        return Button { withAnimation(Motion.quick) { font = name }; Haptics.tick() } label: {
            Text(sample).font(.custom(name, fixedSize: 30)).foregroundStyle(Color(cgColor: CGColor.hex(color))).lineLimit(1).minimumScaleFactor(0.5)
                .padding(.horizontal, 16).frame(width: 170, height: 84)
                .background(Color.white, in: .rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.crimson : Theme.line, lineWidth: on ? 2 : 1.5) }
        }
        .buttonStyle(PressStyle()).accessibilityLabel("\(title) handwriting").accessibilityAddTraits(on ? .isSelected : [])
    }
    private var tools: some View {
        HStack(spacing: 4) {
            dot(SignatureArt.black, "Black ink"); dot(SignatureArt.blue, "Blue ink")
            Spacer()
            if way == .draw {
                Button("Clear") { withAnimation(Motion.quick) { strokes = [] }; Haptics.tap() }.disabled(strokes.isEmpty)
                    .font(.bodyText).foregroundStyle(strokes.isEmpty ? Theme.inkSoft.opacity(0.5) : Theme.inkSoft).frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("clear-signature")
            }
        }
    }
    private func dot(_ hex: String, _ name: String) -> some View {
        let on = color == hex
        return Button { withAnimation(Motion.quick) { color = hex }; Haptics.tick(); if photo != nil { extract() } } label: {
            Circle().fill(Color(cgColor: CGColor.hex(hex))).frame(width: 22, height: 22).padding(3)
                .overlay { Circle().strokeBorder(on ? Theme.ink : .clear, lineWidth: 1.5) }
                .overlay { Circle().strokeBorder(Theme.line, lineWidth: 0.5).padding(3) }
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Reading and saving

    private func read(_ load: @escaping () async -> Data?) {
        isReading = true; scan = nil; problem = nil
        Task {
            photo = await load()
            if photo == nil { isReading = false; problem = "That picture couldn't be loaded. Choose another one."; return }
            extract()
        }
    }
    private func extract() {
        guard let photo else { return }
        isReading = true; problem = nil
        let color = self.color, kind = self.kind
        Task {
            let found = await Task.detached(priority: .userInitiated) { SignatureArt.scanned(photo, color: color, kind: kind) }.value
            isReading = false
            withAnimation(Motion.settle) { scan = found }
            if found == nil { problem = "No ink was found. Use a dark pen on plain white paper, and leave some space around it."; Haptics.warning() } else { Haptics.tap() }
        }
    }
    private func save() {
        let made: SavedSignature? = switch way {
        case .draw: SignatureArt.drawn(strokes, color: color, kind: kind)
        case .type: SignatureArt.typed(words, font: font, color: color, kind: kind)
        case .scan: scan
        }
        guard let made else { problem = way == .draw ? "Draw a little more first." : "This can't be drawn in that handwriting. Choose another one."; Haptics.warning(); return }
        Haptics.success()
        onSave(made)
        dismiss()
    }
}

/// Where the finger or pencil draws.
private struct InkPad: UIViewRepresentable {
    @Binding var strokes: [[InkBrush.Dab]]
    let color: String
    func makeUIView(context: Context) -> InkPadView {
        let v = InkPadView()
        v.onStroke = { strokes.append($0) }
        return v
    }
    func updateUIView(_ v: InkPadView, context: Context) {
        v.onStroke = { strokes.append($0) }
        v.show(strokes, color: color)
    }
}

@MainActor final class InkPadView: UIView {
    var onStroke: (([InkBrush.Dab]) -> Void)?
    private var strokes: [[InkBrush.Dab]] = []
    private var color = SignatureArt.black
    private var touches: [InkBrush.Touch] = []
    private var finger: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Signature pad"
        accessibilityHint = "Draw with one finger. You can also type or scan your signature."
        accessibilityIdentifier = "signature-pad"
        // Lets a finger draw while VoiceOver is on.
        accessibilityTraits = .allowsDirectInteraction
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func show(_ s: [[InkBrush.Dab]], color: String) {
        guard s != strokes || color != self.color else { return }
        strokes = s; self.color = color
        accessibilityValue = s.isEmpty ? "Empty" : "Signed"
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        SignatureArt.draw(strokes, color: CGColor.hex(color), in: c)
        if !touches.isEmpty { SignatureArt.draw([InkBrush.signature(touches)], color: CGColor.hex(color), in: c) }
    }
    override func touchesBegan(_ new: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let t = new.first else { return }
        finger = t
        touches = [sample(t)]
        setNeedsDisplay()
    }
    override func touchesMoved(_ moved: Set<UITouch>, with event: UIEvent?) {
        guard let finger, moved.contains(finger) else { return }
        for t in event?.coalescedTouches(for: finger) ?? [finger] { touches.append(sample(t)) }
        setNeedsDisplay()
    }
    override func touchesEnded(_ ended: Set<UITouch>, with event: UIEvent?) { finish(ended) }
    override func touchesCancelled(_ ended: Set<UITouch>, with event: UIEvent?) { finish(ended) }
    private func finish(_ ended: Set<UITouch>) {
        guard let finger, ended.contains(finger) else { return }
        self.finger = nil
        let stroke = InkBrush.signature(touches)
        touches = []
        // Shown at once, so nothing flickers while the change travels through SwiftUI.
        strokes.append(stroke)
        onStroke?(stroke)
        setNeedsDisplay()
    }
    private func sample(_ t: UITouch) -> InkBrush.Touch { let p = t.preciseLocation(in: self); return InkBrush.Touch(x: Double(p.x), y: Double(p.y), time: t.timestamp) }
}
