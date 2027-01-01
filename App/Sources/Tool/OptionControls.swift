import PDFTools
import PhotosUI
import SwiftUI
import ToolModel
import UniformTypeIdentifiers

/// Small grey heading above a group of controls.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// The amber or grey line under a control.
struct FieldNote: View {
    let text: String
    var isProblem = false
    var body: some View {
        Text(text).font(.small).foregroundStyle(isProblem ? Theme.amber : Theme.inkSoft)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }
}

/// Shakes sideways three times when `trigger` changes. Used for a wrong password.
struct Shake: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        let reach: Double = still ? 0 : 1
        return content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, x in
            view.offset(x: CGFloat(x * reach))
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-8.0, duration: 0.05)
                CubicKeyframe(8.0, duration: 0.1)
                CubicKeyframe(-6.0, duration: 0.05)
                CubicKeyframe(4.0, duration: 0.05)
                CubicKeyframe(0.0, duration: 0.05)
            }
        }
    }
}

/// The box around every text field: 52 points high, crimson while typing, amber when something is wrong.
struct FieldBox: ViewModifier {
    var isActive = false
    var isProblem = false
    func body(content: Content) -> some View {
        content.font(.bodyText).foregroundStyle(Theme.ink).padding(.horizontal, 14).frame(minHeight: 52)
            .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isProblem ? Theme.amber : isActive ? Theme.crimson : Theme.line, lineWidth: 1.5)
            }
            .animation(Motion.quick, value: isActive).animation(Motion.quick, value: isProblem)
    }
}

/// Cards with a title and a line of detail, one of them chosen.
struct ChoiceCards: View {
    let choices: [Choice]
    @Binding var value: String
    /// Extra text on the right by choice id. `nil` inside means it is still being worked out.
    var trailing: [String: String?] = [:]
    var body: some View {
        VStack(spacing: 8) { ForEach(choices) { card($0) } }.sensoryFeedback(.selection, trigger: value)
    }
    private func card(_ choice: Choice) -> some View {
        let on = choice.id == value
        return Button { withAnimation(Motion.quick) { value = choice.id } } label: {
            HStack(spacing: 14) {
                RadioMark(on: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.rowTitle).foregroundStyle(Theme.ink)
                    if let detail = choice.detail { Text(detail).font(.caption100).foregroundStyle(Theme.inkSoft) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                extra(choice.id, on: on)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 62).contentShape(.rect)
            .background(on ? Theme.tint.opacity(0.45) : Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Theme.crimson : Theme.line, lineWidth: 1.5) }
        }
        .buttonStyle(PressStyle(scale: 0.985)).accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("choice.\(choice.id)")
    }
    @ViewBuilder private func extra(_ id: String, on: Bool) -> some View {
        if let entry = trailing[id] {
            if let text = entry {
                Text(text).font(.caption100.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.inkSoft).contentTransition(.numericText()).transition(.opacity)
            } else { Skeleton(radius: 5).frame(width: 76, height: 14) }
        }
    }
}

/// The round mark that fills in when chosen.
struct RadioMark: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? Theme.crimson : Theme.line, lineWidth: 1.5)
            Circle().fill(Theme.crimson).scaleEffect(on ? 1 : 0.01).opacity(on ? 1 : 0)
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onCrimson).opacity(on ? 1 : 0)
        }.frame(width: 22, height: 22).accessibilityHidden(true)
    }
}

/// Two to four short choices side by side. Falls back to cards when the text is very large.
struct Segments: View {
    let choices: [Choice]
    @Binding var value: String
    @Namespace private var space
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        if type.isAccessibilitySize { ChoiceCards(choices: choices, value: $value) } else { bar }
    }
    private var bar: some View {
        HStack(spacing: 0) { ForEach(choices) { segment($0) } }
            .padding(3).background(Theme.soft, in: .rect(cornerRadius: 12, style: .continuous)).sensoryFeedback(.selection, trigger: value)
    }
    private func segment(_ choice: Choice) -> some View {
        let on = choice.id == value
        return Button { withAnimation(Motion.settle) { value = choice.id } } label: {
            Text(choice.title).font(.caption100.weight(on ? .semibold : .medium)).foregroundStyle(on ? Theme.ink : Theme.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised).shadow(color: .black.opacity(0.1), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "chosen", in: space)
                    }
                }.contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("choice.\(choice.id)")
    }
}

/// A slider with its value on the right. Ticks softly at each quarter.
struct ValueSlider: View {
    let title: String
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    @Binding var value: Double
    private var text: String { unit.isEmpty ? NumberText.text(value) : unit == "%" ? "\(NumberText.text(value))%" : "\(NumberText.text(value)) \(unit)" }
    private var quarter: Int { Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 4).rounded(.down)) }
    private var stepped: Binding<Double> {
        Binding(get: { value }, set: { new in
            let s = range.lowerBound + ((new - range.lowerBound) / step).rounded() * step
            value = min(max(s, range.lowerBound), range.upperBound)
        })
    }
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
                Spacer()
                Text(text).font(.caption100.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }.accessibilityHidden(true)
            Slider(value: stepped, in: range).tint(Theme.crimson).frame(minHeight: 44)
                .accessibilityLabel(title).accessibilityValue(text)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: value = min(value + step, range.upperBound)
                    case .decrement: value = max(value - step, range.lowerBound)
                    @unknown default: break
                    }
                }
        }.sensoryFeedback(.selection, trigger: quarter)
    }
}

/// A number with minus and plus. Tap the number to type it.
struct NumberStepper: View {
    let title: String
    let range: ClosedRange<Double>
    let unit: String
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 2) {
            button("minus", "Less", by: -1, enabled: value > range.lowerBound)
            HStack(spacing: 4) {
                TextField("", text: $text).keyboardType(NumberText.allowsFractions(range, unit: unit) ? .decimalPad : .numberPad).focusedValue(\.numberEntry, true)
                    .multilineTextAlignment(.center).focused($typing).monospacedDigit().font(.rowTitle).foregroundStyle(Theme.ink)
                    .frame(minWidth: 34, maxWidth: 74).fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
                    .accessibilityLabel(title).accessibilityIdentifier("number.\(title)")
                if !unit.isEmpty { Text(NumberText.text(value) == "1" ? singular : unit).font(.caption100).foregroundStyle(Theme.inkSoft).lineLimit(1).fixedSize() }
            }
            button("plus", "More", by: 1, enabled: value < range.upperBound)
        }
        .onAppear { text = NumberText.text(value) }
        .onChange(of: value) { if !typing { text = NumberText.text(value) } }
        .onChange(of: text) { if typing, let v = NumberText.parse(text, range: range, unit: unit) { value = v } }
        .onChange(of: typing) { if !typing { text = NumberText.text(value) } }
    }
    private var singular: String { ["pages": "page", "copies": "copy"][unit] ?? unit }
    private func button(_ icon: String, _ label: String, by n: Double, enabled: Bool) -> some View {
        Button { typing = false; value = NumberText.stepped(value, by: n, range: range, unit: unit); Haptics.tick() } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(enabled ? Theme.ink : Theme.inkSoft.opacity(0.5))
                .frame(width: 34, height: 34).background(Theme.soft, in: .circle).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.9)).buttonRepeatBehavior(.enabled).disabled(!enabled).accessibilityLabel("\(label), \(title)")
    }
}

/// A password field with an eye to show what was typed.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    var isProblem = false
    var isMatched = false
    var submit: SubmitLabel = .done
    var onSubmit: () -> Void = {}
    @State private var visible = false
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 8) {
            Group { if visible { TextField(title, text: $text) } else { SecureField(title, text: $text) } }
                // Tells iOS this isn't an account, so it doesn't offer to invent or save a login over the keyboard.
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing).submitLabel(submit).onSubmit(onSubmit)
                .accessibilityIdentifier("password.\(title)")
            if isMatched {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.green).transition(.scale.combined(with: .opacity)).accessibilityLabel("Passwords match")
            }
            Button { let was = typing; visible.toggle(); typing = was } label: {
                Image(systemName: visible ? "eye.slash" : "eye").foregroundStyle(Theme.inkSoft).frame(width: 44, height: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel(visible ? "Hide password" : "Show password")
        }
        .padding(.trailing, -12).modifier(FieldBox(isActive: typing, isProblem: isProblem)).animation(Motion.bounce, value: isMatched)
    }
}

/// Four bars that fill as a password gets harder to guess.
struct StrengthBars: View {
    let password: String
    private var level: FormLogic.Strength { FormLogic.strength(password) }
    private var color: Color { level.rawValue >= 3 ? Theme.green : Theme.amber }
    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...4, id: \.self) { n in Capsule().fill(n <= level.rawValue ? color : Theme.line).frame(height: 4) }
            Text(level.title).font(.small.weight(.semibold)).foregroundStyle(color).contentTransition(.opacity)
        }.animation(Motion.quick, value: level).accessibilityElement(children: .ignore).accessibilityLabel("Password strength: \(level.title)")
    }
}

/// Page numbers such as "1-3, 8", checked while typing.
struct PagesField: View {
    let title: String
    @Binding var text: String
    let pageCount: Int?
    @FocusState private var typing: Bool
    private var outcome: Result<[Int], PageSelection.Problem> {
        do { return .success(try PageSelection.parse(text, pageCount: pageCount ?? 100_000)) } catch let p as PageSelection.Problem { return .failure(p) } catch { return .success([]) }
    }
    private var isProblem: Bool { if case let .success(p) = outcome { p.isEmpty } else { true } }
    private var note: String {
        switch outcome {
        case let .failure(p): return p.message
        case let .success(p):
            if p.isEmpty { return "Type a page, such as 1-3." }
            // With several files this is the count of the shortest one. If that has one page, the others have more.
            guard let pageCount, pageCount > 1 else { return text.isEmpty ? "All pages" : "\(p.count == 1 ? "Page" : "Pages") \(PageSelection.format(p))" }
            if p.count == pageCount, Set(p).count == pageCount { return "All \(pageCount) pages" }
            return "\(p.count) of \(pageCount) pages"
        }
    }
    private let quick: [(String, String)] = [("All", ""), ("Odd", "odd"), ("Even", "even")]
    var body: some View {
        VStack(spacing: 8) {
            TextField("All pages", text: $text).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($typing).submitLabel(.done).accessibilityLabel(title).accessibilityIdentifier("pages")
                .modifier(FieldBox(isActive: typing, isProblem: isProblem))
            // Side by side if they fit, otherwise the note gets its own line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { FieldNote(text: note, isProblem: isProblem); chips }
                VStack(alignment: .leading, spacing: 2) { FieldNote(text: note, isProblem: isProblem); HStack(spacing: 8) { chips } }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var chips: some View {
        ForEach(quick, id: \.0) { name, value in
            Button { text = value; Haptics.tick() } label: {
                Text(name).font(.small.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(text == value ? Theme.crimson : Theme.ink).padding(.horizontal, 12).frame(minHeight: 32)
                    .background(text == value ? Theme.tint : Theme.soft, in: .capsule).frame(minHeight: 44).contentShape(.rect)
            }.buttonStyle(PressStyle()).accessibilityAddTraits(text == value ? .isSelected : [])
        }
    }
}

/// Six ready colors and the full picker.
struct ColorSwatches: View {
    let title: String
    @Binding var hex: String
    static let presets: [(hex: String, name: String)] = [("#1B1A1C", "Black"), ("#6F6C72", "Grey"), ("#C2183C", "Red"), ("#1F5FBF", "Blue"), ("#1F8A5B", "Green"), ("#E08A00", "Orange")]
    private var custom: Binding<Color> {
        Binding(get: { Color(cgColor: CGColor.hex(hex)) }, set: { hex = Self.hex(of: $0) })
    }
    static func hex(of color: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.presets, id: \.hex) { preset in
                let on = preset.hex == hex.uppercased()
                Button { withAnimation(Motion.quick) { hex = preset.hex }; Haptics.tick() } label: {
                    Circle().fill(Color(cgColor: CGColor.hex(preset.hex))).frame(width: 30, height: 30).padding(4)
                        .overlay { Circle().strokeBorder(on ? Theme.crimson : .clear, lineWidth: 2) }
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }.buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(preset.name).accessibilityAddTraits(on ? .isSelected : [])
            }
            ColorPicker("Another color for \(title)", selection: custom, supportsOpacity: false).labelsHidden().frame(minWidth: 44, minHeight: 44)
        }
    }
}

/// Words as chips, with a field to add more.
struct WordChips: View {
    let title: String
    let placeholder: String
    @Binding var words: [String]
    @State private var draft = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $draft).focused($typing).submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onSubmit { add(); typing = true }.accessibilityLabel(title)
                if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Add") { add() }.font(.button100).foregroundStyle(Theme.crimson).frame(minHeight: 44).transition(.opacity)
                }
            }.modifier(FieldBox(isActive: typing))
            if !words.isEmpty {
                FlowLayout(spacing: 8) { ForEach(words, id: \.self) { chip($0) } }
            }
        }
        .animation(Motion.settle, value: words)
        // A word that was typed but not added yet still counts.
        .onChange(of: typing) { if !typing { add() } }
    }
    private func chip(_ word: String) -> some View {
        Button { words.removeAll { $0 == word }; Haptics.tick() } label: {
            HStack(spacing: 6) { Text(word).lineLimit(1); Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.inkSoft) }
                .font(.caption100).foregroundStyle(Theme.ink).padding(.horizontal, 14).frame(minHeight: 36)
                .background(Theme.card, in: .capsule).overlay { Capsule().strokeBorder(Theme.line, lineWidth: 1.5) }.frame(minHeight: 44)
        }.buttonStyle(PressStyle()).accessibilityLabel("Remove \(word)").transition(.scale.combined(with: .opacity))
    }
    private func add() {
        let parts = draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for p in parts where !words.contains(p) { words.append(p) }
        draft = ""
    }
}

/// Lays views out in lines, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, width: proposal.width ?? 320).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spots = place(subviews, width: bounds.width).spots
        for (view, spot) in zip(subviews, spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }
    private func place(_ views: Subviews, width: CGFloat) -> (size: CGSize, spots: [CGRect]) {
        var spots: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in views {
            let ideal = v.sizeThatFits(.unspecified), size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), spots)
    }
}

/// Picks a picture from Photos or Files, or a file of certain kinds, and copies it into `folder`.
struct FilePickRow: View {
    let title: String
    let kinds: [FileKind]
    let allowsPhotos: Bool
    let folder: URL
    let current: URL?
    let onPick: (URL) -> Void
    @State private var showsFiles = false
    @State private var showsPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var problem: String?
    @State private var isLoading = false

    static func types(_ kinds: [FileKind]) -> [UTType] { kinds.flatMap(\.extensions).compactMap { UTType(filenameExtension: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                if let current {
                    PageThumb(file: InputFile(url: current), width: 40, height: 40, radius: 8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.rowTitle).foregroundStyle(Theme.ink)
                    if let current { Text(current.lastPathComponent).font(.caption100).foregroundStyle(Theme.inkSoft).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 8)
                if isLoading { ProgressView() } else { chooser }
            }
            if let problem { FieldNote(text: problem, isProblem: true) }
        }
        .padding(.horizontal, 16).padding(.vertical, 9).frame(minHeight: 62)
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: Self.types(kinds)) { result in
            guard case let .success(url) = result else { return }
            take(url)
        }
        .onChange(of: photo) { if let photo { load(photo) } }
    }
    @ViewBuilder private var chooser: some View {
        if allowsPhotos {
            Menu {
                Button("Photos", systemImage: "photo") { showsPhotos = true }
                Button("Files", systemImage: "folder") { showsFiles = true }
            } label: { chooseLabel }
        } else { Button { showsFiles = true } label: { chooseLabel } }
    }
    private var chooseLabel: some View {
        Text(current == nil ? "Choose" : "Change").font(.button100).foregroundStyle(Theme.crimson).frame(minWidth: 44, minHeight: 44).contentShape(.rect).accessibilityLabel("\(current == nil ? "Choose" : "Change") \(title)")
    }
    private func take(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let to = Library.free(url.lastPathComponent, in: folder)
        do { try FileManager.default.copyItem(at: url, to: to); problem = nil; onPick(to) } catch { problem = "That file couldn't be opened. Choose another one." }
    }
    private func load(_ item: PhotosPickerItem) {
        isLoading = true
        Task {
            defer { isLoading = false; photo = nil }
            let known = item.supportedContentTypes.compactMap(\.preferredFilenameExtension).first { FileKind.of(extension: $0) != nil }
            guard let data = try? await item.loadTransferable(type: Data.self) else { problem = "That picture couldn't be loaded. Choose another one."; return }
            let to = Library.free("Picture.\(known ?? "jpg")", in: folder)
            do { try data.write(to: to); problem = nil; onPick(to) } catch { problem = "There isn't enough free space for this picture." }
        }
    }
}
