import PDFTools
import PhotosUI
import SwiftUI
import ToolModel
import UIKit
import UniformTypeIdentifiers

/// What can be done with the mark that is selected.
struct SelectionBar: View {
    let model: EditorModel
    let mark: PageMark
    let onSpread: () -> Void
    @Environment(AppModel.self) private var app

    private var isStamp: Bool { model.state.stamps[mark.id] != nil }
    private var canTurn: Bool { switch mark.kind { case .image, .text, .shape: true; default: false } }
    private var canCopy: Bool { switch mark.kind { case .replaceText, .replaceImage, .highlight, .underline, .strikethrough: false; default: true } }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                switch mark.kind {
                case .text: chip("Edit", "character.cursor.ibeam", id: "edit-text") { model.typing = mark.id }
                case let .replaceText(_, new):
                    chip("Edit", "character.cursor.ibeam", id: "edit-text") { model.typing = mark.id }
                    if !new.isEmpty { chip("Delete line", "text.badge.minus", id: "delete-line") { model.deleteLine(mark.id) } }
                case .note: chip("Edit note", "square.and.pencil", id: "edit-note") { model.openNote = mark.id }
                default: EmptyView()
                }
                // Early in the row, so it is in sight on every phone. The others can be scrolled to.
                switch mark.kind {
                case .replaceText, .replaceImage: chip("Undo change", "arrow.uturn.backward", id: "delete-mark") { model.delete(mark.id) }
                default: chip("Delete", "trash", id: "delete-mark") { remove() }
                }
                if canCopy {
                    if model.pageCount > 1 { chip("More pages", "square.stack", id: "spread", action: onSpread) }
                    chip("Copy", "plus.square.on.square", id: "duplicate") { model.duplicate(mark.id) }
                }
                if canTurn { chip("Turn", "rotate.right", id: "turn") { model.turn(mark.id, by: 15) } }
            }
            .padding(.horizontal, Theme.gutter)
        }
        .transition(.opacity)
    }
    private func remove() {
        guard let gone = model.state.deleted(mark.id) else { return }
        model.delete(mark.id)
        // The message stays for a few seconds, and more can be changed meanwhile.
        app.say("Deleted", undo: { model.restore(gone) })
    }
    private func chip(_ title: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        ShellChip(title: title, icon: icon, action: action).accessibilityIdentifier(id)
    }
}

// MARK: Sign

struct SignPanel: View {
    let model: EditorModel
    @State private var shelf = SignatureShelf.shared
    @State private var making: SavedSignature.Kind?
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(shelf.items.isEmpty ? "Add a signature" : "Your signatures")
                if !shelf.items.isEmpty {
                    Button("Edit") { showsAll = true }.font(.small.weight(.semibold)).foregroundStyle(Theme.ink).frame(minWidth: 44, minHeight: 32).contentShape(.rect)
                        .accessibilityLabel("Edit your signatures")
                }
            }
            .padding(.horizontal, Theme.gutter)
            if let problem = shelf.problem { NoteBox(text: problem).padding(.horizontal, Theme.gutter) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(shelf.signatures(.signature)) { tile($0) }
                    newTile
                    initials
                    dates
                }
                .padding(.horizontal, Theme.gutter).padding(.vertical, 2)
            }
        }
        .onAppear { shelf.load() }
        .sheet(isPresented: Binding(get: { making != nil }, set: { if !$0 { making = nil } })) {
            SignaturePad(kind: making ?? .signature) { s in shelf.add(s); take(s) }
        }
        .sheet(isPresented: $showsAll) { NavigationStack { SavedSignaturesView() }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
    }
    private func take(_ s: SavedSignature) {
        withAnimation(Motion.quick) { model.armed = .picture(s.picture, size: s.size, isSignature: true) }
        model.selected = nil
        Haptics.tick()
        // Without this someone using VoiceOver wouldn't know what comes next.
        UIAccessibility.post(notification: .announcement, argument: model.armed?.hint)
    }
    private func isInHand(_ s: SavedSignature) -> Bool { if case let .picture(data, _, _)? = model.armed { return data == s.picture }; return false }
    private func tile(_ s: SavedSignature) -> some View {
        let on = isInHand(s)
        return Button { if on { model.armed = nil } else { take(s) } } label: {
            SignaturePicture(signature: s).padding(.horizontal, 12).padding(.vertical, 9).frame(width: 108, height: 58)
                .background(Color.white, in: .rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.crimson : Theme.line, lineWidth: on ? 2 : 1.5) }
        }
        .buttonStyle(PressStyle()).contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { shelf.delete(s) } }
        .accessibilityLabel(s.kind == .initials ? "Your initials" : "Signature from \(s.created.formatted(date: .abbreviated, time: .omitted))")
        .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(s.kind == .initials ? "saved-initials" : "saved-signature")
    }
    private var newTile: some View {
        Button { Haptics.tap(); making = .signature } label: { plain("New", "plus", isMain: true) }
            .buttonStyle(PressStyle()).accessibilityLabel("New signature").accessibilityIdentifier("new-signature")
    }
    @ViewBuilder private var initials: some View {
        let saved = shelf.signatures(.initials)
        ForEach(saved) { tile($0) }
        if saved.isEmpty { Button { Haptics.tap(); making = .initials } label: { plain("Initials", "textformat") }.buttonStyle(PressStyle()).accessibilityIdentifier("initials") }
    }
    private var dates: some View {
        Menu {
            ForEach(DateText.Style.allCases) { style in
                let text = DateText.text(Date(), style)
                Button(text) { withAnimation(Motion.quick) { model.armed = .text(text) }; Haptics.tick() }
            }
        } label: { plain("Date", "calendar") }
            .accessibilityIdentifier("date")
    }
    private func plain(_ title: String, _ icon: String, isMain: Bool = false) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)); Text(title).lineLimit(1).fixedSize() }
            .font(.caption100.weight(.semibold)).foregroundStyle(isMain ? Theme.crimson : Theme.ink).padding(.horizontal, 12).frame(minWidth: 108, minHeight: 58)
            .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1.5) }.contentShape(.rect)
    }
}

// MARK: Stamp

struct StampPanel: View {
    let model: EditorModel
    @State private var chosen = ""
    @State private var color = StampDesign.presets[0].color
    @State private var own = ""
    @State private var isNaming = false
    @State private var hasDate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StampDesign.presets) { p in ShellChip(title: p.title, isOn: chosen == p.id) { pick(p) }.accessibilityIdentifier("stamp-\(p.id)") }
                    ShellChip(title: own.isEmpty ? "Your own" : own, icon: "plus", isOn: chosen == "own") { isNaming = true }.accessibilityIdentifier("stamp-own")
                }
                .padding(.horizontal, Theme.gutter)
            }
            // Wider than most iPhones, so it scrolls. Otherwise it would push the whole editor past the edges.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ColorSwatches(title: "Stamp", hex: Binding(get: { shownColor }, set: { recolor($0) }))
                    Toggle("Add date", isOn: Binding(get: { hasDate }, set: { hasDate = $0; redate() })).toggleStyle(.button).font(.caption100).tint(Theme.crimson).disabled(chosen == "date")
                }
                .padding(.horizontal, Theme.gutter)
            }
        }
        .alert("Your own stamp", isPresented: $isNaming) {
            TextField("RECEIVED", text: $own).textInputAutocapitalization(.characters)
            Button("Use it") { useOwn() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Up to 24 letters.") }
    }
    private var today: String { DateText.text(Date(), .medium) }
    private var shownColor: String { selectedStamp?.color ?? color }
    private var selectedStamp: StampDesign? { model.selected.flatMap { model.state.stamps[$0] } }

    private func pick(_ p: StampDesign.Preset) {
        chosen = p.id; color = p.color
        arm(StampDesign(p, on: Date()))
    }
    private func useOwn() {
        own = String(own.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        guard !own.isEmpty else { return }
        chosen = "own"
        arm(StampDesign(text: own.uppercased(), color: color))
    }
    private func arm(_ d: StampDesign) {
        var design = d
        if hasDate, chosen != "date" { design.detail = today }
        model.selected = nil
        withAnimation(Motion.quick) { model.armed = .stamp(design) }
        UIAccessibility.post(notification: .announcement, argument: model.armed?.hint)
    }
    private func recolor(_ hex: String) {
        color = hex
        update { $0.color = hex }
    }
    private func redate() {
        let detail = hasDate ? today : nil
        update { $0.detail = detail }
    }
    /// Changes the stamp in hand, or the selected one on the page.
    private func update(_ edit: (inout StampDesign) -> Void) {
        if let id = model.selected, var d = model.state.stamps[id], let m = model.state[id] {
            let letters = m.rect.height / StampDesign.height(d.detail != nil)
            edit(&d)
            let design = d
            // Another text needs another shape. The size of the letters stays.
            let height = letters * StampDesign.height(design.detail != nil)
            var n = m
            n.rect = PageMark.Rect(center: m.rect.center, width: height * StampArt.aspect(design), height: height)
            let changed = n
            model.change { s in s.stamps[id] = design; s.put(changed) }
        } else if case let .stamp(d)? = model.armed {
            var design = d
            edit(&design)
            model.armed = .stamp(design)
        }
    }
}

// MARK: Annotate

struct AnnotatePanel: View {
    let model: EditorModel
    private struct Choice: Identifiable { let id, title, icon: String; let tool: CanvasTool }
    private let tools: [Choice] = [
        Choice(id: "highlight", title: "Highlight", icon: "highlighter", tool: .highlight), Choice(id: "underline", title: "Underline", icon: "underline", tool: .underline),
        Choice(id: "strike", title: "Strike", icon: "strikethrough", tool: .strikethrough), Choice(id: "pen", title: "Pen", icon: "pencil.tip", tool: .pen),
        Choice(id: "arrow", title: "Arrow", icon: "arrow.up.right", tool: .shape(.arrow)), Choice(id: "line", title: "Line", icon: "line.diagonal", tool: .shape(.line)),
        Choice(id: "box", title: "Box", icon: "rectangle", tool: .shape(.rectangle)), Choice(id: "oval", title: "Oval", icon: "circle", tool: .shape(.ellipse)),
        Choice(id: "note", title: "Note", icon: "note.text", tool: .note), Choice(id: "eraser", title: "Eraser", icon: "eraser", tool: .eraser),
    ]
    static let markers: [(hex: String, name: String)] = [("#FFD60A", "Yellow"), ("#34C759", "Green"), ("#32ADE6", "Blue"), ("#FF6482", "Pink"), ("#FF9F0A", "Orange")]
    static let inks: [(hex: String, name: String)] = [("#1B1A1C", "Black"), ("#1F4FBF", "Blue"), ("#C2183C", "Red"), ("#1F8A5B", "Green"), ("#E08A00", "Orange")]

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) { ForEach(tools) { button($0) } }.padding(.horizontal, 14)
            }
            options.padding(.horizontal, Theme.gutter).frame(minHeight: 44)
        }
        .sensoryFeedback(.selection, trigger: model.canvasTool)
    }
    private func button(_ c: Choice) -> some View {
        let on = model.canvasTool == c.tool
        return Button { withAnimation(Motion.quick) { model.use(c.tool) } } label: {
            VStack(spacing: 4) {
                Image(systemName: c.icon).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 34)
                    .background(on ? Theme.tint : .clear, in: .rect(cornerRadius: 11, style: .continuous))
                Text(c.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.crimson : Theme.ink).frame(minWidth: 58, minHeight: 54).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).accessibilityLabel(c.title).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tool-choice-\(c.id)")
    }
    @ViewBuilder private var options: some View {
        switch model.canvasTool {
        case .highlight: InkDots(colors: Self.markers, chosen: model.markColor) { pick($0, isMarker: true) }
        case .underline, .strikethrough: InkDots(colors: Self.inks, chosen: model.penColor) { pick($0, isMarker: false) }
        case .pen: HStack(spacing: 12) { InkDots(colors: Self.inks, chosen: model.penColor) { pick($0, isMarker: false) }; WidthMenu(model: model) }
        case let .shape(s):
            HStack(spacing: 8) {
                InkDots(colors: Self.inks, chosen: model.penColor) { pick($0, isMarker: false) }
                if s == .rectangle || s == .ellipse {
                    Button { model.fillsShapes.toggle(); Haptics.tick() } label: {
                        Image(systemName: model.fillsShapes ? "square.fill" : "square").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle()).accessibilityLabel("Filled").accessibilityValue(model.fillsShapes ? "On" : "Off")
                }
                WidthMenu(model: model)
            }
        case .note: Text("Notes open when someone taps them.").font(.small).foregroundStyle(Theme.inkSoft)
        case .eraser: Text("Rub over anything you added.").font(.small).foregroundStyle(Theme.inkSoft)
        default: EmptyView()
        }
    }
    /// Also recolors what is selected.
    private func pick(_ hex: String, isMarker: Bool) {
        if isMarker { model.markColor = hex } else { model.penColor = hex }
        guard var m = model.selection else { return }
        let isHighlight: Bool = if case .highlight = m.kind { true } else { false }
        guard isHighlight == isMarker, m.color != hex else { return }
        if case .note = m.kind { return }
        m.color = hex
        let n = m
        model.change { $0.put(n) }
    }
}

/// A row of round colors.
struct InkDots: View {
    let colors: [(hex: String, name: String)]
    let chosen: String
    let onPick: (String) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(colors, id: \.hex) { c in
                let on = c.hex == chosen
                Button { withAnimation(Motion.quick) { onPick(c.hex) }; Haptics.tick() } label: {
                    Circle().fill(Color(cgColor: CGColor.hex(c.hex))).frame(width: 26, height: 26).padding(4)
                        .overlay { Circle().strokeBorder(on ? Theme.ink : .clear, lineWidth: 2) }
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(c.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// How thick lines are.
private struct WidthMenu: View {
    let model: EditorModel
    private let widths: [(value: Double, name: String)] = [(1, "Thin"), (2.5, "Medium"), (5, "Thick"), (10, "Very thick")]
    var body: some View {
        Menu {
            Picker("Thickness", selection: Binding(get: { model.penWidth }, set: { set($0) })) { ForEach(widths, id: \.value) { Text($0.name).tag($0.value) } }
        } label: {
            Capsule().fill(Theme.ink).frame(width: 22, height: CGFloat(max(1.5, model.penWidth))).frame(width: 44, height: 36)
                .background(Theme.soft, in: .rect(cornerRadius: 12, style: .continuous)).frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel("Thickness").accessibilityValue(widths.first { $0.value == model.penWidth }?.name ?? "")
    }
    private func set(_ w: Double) {
        model.penWidth = w
        Haptics.tick()
        guard var m = model.selection else { return }
        let points = w * MarkGeometry.unit(model.size(m.page))
        switch m.kind {
        case let .shape(s, _, filled): m.kind = .shape(s, lineWidth: points, filled: filled)
        case let .ink(strokes): m.kind = .ink(strokes.map { PageMark.Stroke(points: $0.points, width: points) })
        default: return
        }
        let n = m
        model.change { $0.put(n) }
    }
}

// MARK: Add text and images

struct PlacePanel: View {
    let model: EditorModel

    private var showsStyle: Bool {
        if model.typing != nil || model.armed == .typing { return true }
        if case .text? = model.selection?.kind { return true }
        return false
    }
    var body: some View {
        VStack(spacing: 10) {
            if showsStyle { TextStylePanel(model: model).transition(.opacity) }
            if model.typing == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("Text", "textformat", .typing, id: "add-text")
                        PicturePick { data, size in arm(.picture(data, size: size, isSignature: false)) } label: { ChipLabel(title: "Picture", icon: "photo", isOn: hasPicture) }.accessibilityIdentifier("add-picture")
                        chip("Check", "checkmark", .check, id: "add-check")
                        chip("Cross", "xmark", .cross, id: "add-cross")
                        dates
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
        }
        .animation(Motion.settle, value: showsStyle)
    }
    private var hasPicture: Bool { if case .picture? = model.armed { return true }; return false }
    private func chip(_ title: String, _ icon: String, _ what: Placeable, id: String) -> some View {
        ShellChip(title: title, icon: icon, isOn: model.armed == what) { if model.armed == what { model.armed = nil } else { arm(what) } }.accessibilityIdentifier(id)
    }
    private var dates: some View {
        Menu {
            ForEach(DateText.Style.allCases) { style in
                let text = DateText.text(Date(), style)
                Button(text) { arm(.text(text)) }
            }
        } label: { ChipLabel(title: "Date", icon: "calendar") }
            .accessibilityIdentifier("add-date")
    }
    private func arm(_ what: Placeable) {
        model.selected = nil
        withAnimation(Motion.quick) { model.armed = what }
        Haptics.tick()
        UIAccessibility.post(notification: .announcement, argument: what.hint)
    }
}

/// The look of a chip for things that aren't plain buttons, such as menus.
struct ChipLabel: View {
    let title: String
    let icon: String
    var isOn = false
    var body: some View {
        HStack(spacing: 6) { Image(systemName: icon).font(.system(size: 14, weight: .medium)).accessibilityHidden(true); Text(title) }
            .font(.caption100.weight(.medium)).foregroundStyle(isOn ? Theme.paper : Theme.ink).padding(.horizontal, 14).frame(minHeight: 36)
            .background(isOn ? Theme.ink : Theme.card, in: .capsule).overlay { Capsule().strokeBorder(isOn ? Color.clear : Theme.line) }
            .frame(minHeight: 44).contentShape(.rect)
    }
}

/// Size, weight, font and color of text.
private struct TextStylePanel: View {
    let model: EditorModel
    private var style: EditorModel.TextStyle { model.shownStyle }
    private func set(_ edit: (inout EditorModel.TextStyle) -> Void) { var s = style; edit(&s); model.setStyle(s) }
    private static let fonts: [(id: String, title: String)] = [("sans", "Sans"), ("serif", "Serif"), ("mono", "Mono")]
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                step("textformat.size.smaller", "Smaller text", by: -1)
                Text("\(Int(style.size.rounded()))").font(.rowTitle).monospacedDigit().foregroundStyle(Theme.ink).frame(minWidth: 30).contentTransition(.numericText()).accessibilityLabel("Text size \(Int(style.size.rounded()))")
                step("textformat.size.larger", "Larger text", by: 1)
                Button { set { $0.isBold.toggle() }; Haptics.tick() } label: {
                    Image(systemName: "bold").font(.system(size: 17, weight: .semibold)).foregroundStyle(style.isBold ? Theme.paper : Theme.ink).frame(width: 44, height: 36)
                        .background(style.isBold ? Theme.ink : Theme.soft, in: .rect(cornerRadius: 11, style: .continuous)).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Bold").accessibilityAddTraits(style.isBold ? .isSelected : []).accessibilityIdentifier("bold")
                Spacer(minLength: 4)
                Menu {
                    Picker("Font", selection: Binding(get: { style.font }, set: { f in set { $0.font = f }; Haptics.tick() })) { ForEach(Self.fonts, id: \.id) { Text($0.title).tag($0.id) } }
                } label: {
                    HStack(spacing: 6) { Text(Self.fonts.first { $0.id == style.font }?.title ?? "Sans"); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)) }
                        .font(.caption100.weight(.medium)).foregroundStyle(Theme.ink).padding(.horizontal, 12).frame(minHeight: 36).background(Theme.soft, in: .rect(cornerRadius: 11, style: .continuous)).frame(minHeight: 44)
                }
                .accessibilityLabel("Font").accessibilityValue(Self.fonts.first { $0.id == style.font }?.title ?? "")
            }
            ColorSwatches(title: "Text", hex: Binding(get: { style.color }, set: { c in set { $0.color = c } }))
        }
        .padding(.horizontal, Theme.gutter)
    }
    private func step(_ icon: String, _ name: String, by d: Double) -> some View {
        Button { set { $0.size = min(144, max(5, $0.size.rounded() + d)) }; Haptics.tick() } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 36)
                .background(Theme.soft, in: .rect(cornerRadius: 11, style: .continuous)).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled).accessibilityLabel(name)
    }
}

/// Picks a picture from Photos or Files and gets it ready for a page.
struct PicturePick<Label: View>: View {
    let onPick: (Data, CGSize) -> Void
    @ViewBuilder let label: Label
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var failed = false
    /// A photo that is only in iCloud can take a while.
    @State private var isReading = false

    init(onPick: @escaping (Data, CGSize) -> Void, @ViewBuilder label: () -> Label) { self.onPick = onPick; self.label = label() }
    var body: some View {
        Menu {
            Button("Photos", systemImage: "photo") { showsPhotos = true }
            Button("Files", systemImage: "folder") { showsFiles = true }
        } label: { label.opacity(isReading ? 0.4 : 1).overlay { if isReading { ProgressView() } } }
            .disabled(isReading).accessibilityValue(isReading ? "Loading" : "")
            .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { result in
                guard case let .success(url) = result else { return }
                read {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }
            }
            .onChange(of: photo) {
                guard let item = photo else { return }
                photo = nil
                read { try? await item.loadTransferable(type: Data.self) }
            }
            .alert("This picture couldn't be opened", isPresented: $failed) { Button("OK") {} } message: { Text("Choose another one.") }
    }
    private func read(_ load: @escaping @Sendable () async -> Data?) {
        isReading = true
        Task {
            let ready = await Task.detached(priority: .userInitiated) { () -> (data: Data, size: CGSize)? in
                guard let data = await load() else { return nil }
                return PictureData.prepared(data)
            }.value
            isReading = false
            if let ready { onPick(ready.data, ready.size) } else { failed = true }
        }
    }
}

// MARK: Edit what is there

struct ContentPanel: View {
    let model: EditorModel
    private var items: [PageItem]? { model.items[model.page] }
    var body: some View {
        VStack(spacing: 8) {
            if let item = model.itemInHand {
                let page = model.page
                HStack(spacing: 8) {
                    PicturePick { data, _ in model.replacePicture(item, page: page, with: data) } label: { ChipLabel(title: "Replace picture", icon: "photo") }.accessibilityIdentifier("replace-picture")
                    ShellChip(title: "Delete picture", icon: "trash") { model.replacePicture(item, page: page, with: nil) }.accessibilityIdentifier("delete-picture")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.gutter)
            }
            if let problem = model.itemProblem { NoteBox(text: problem).padding(.horizontal, Theme.gutter) } else if let items, items.isEmpty, model.document != nil {
                Text("This page has no text or pictures that can be changed. If it's a scan, use Make searchable first.").font(.caption100).foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter)
            } else if items == nil {
                HStack(spacing: 10) { ProgressView(); Text("Reading this page").font(.caption100).foregroundStyle(Theme.inkSoft) }.frame(minHeight: 32)
            }
        }
    }
}

// MARK: Redact

struct RedactPanel: View {
    let model: EditorModel
    @State private var isFinding = false
    @State private var words = ""
    @State private var result: String?
    @State private var isBusy = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ShellChip(title: "Draw a box", isOn: !isFinding) { withAnimation(Motion.settle) { isFinding = false }; isTyping = false }.accessibilityIdentifier("draw-box")
                ShellChip(title: "Find text", icon: "magnifyingglass", isOn: isFinding) { withAnimation(Motion.settle) { isFinding = true }; isTyping = true }.accessibilityIdentifier("find-text")
                Spacer(minLength: 0)
            }
            if isFinding {
                HStack(spacing: 8) {
                    TextField("A name, number or word", text: $words).focused($isTyping).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onSubmit { find() }.accessibilityIdentifier("find-field")
                    if isBusy { ProgressView() } else if !query.isEmpty {
                        Button("Mark all") { find() }.font(.button100).foregroundStyle(Theme.crimson).frame(minHeight: 44).accessibilityIdentifier("mark-all")
                    }
                }
                .modifier(FieldBox(isActive: isTyping)).transition(.opacity)
                if let result { FieldNote(text: result).accessibilityIdentifier("find-result") }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .onChange(of: words) { result = nil }
    }
    private var query: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func find() {
        guard !query.isEmpty, !isBusy else { return }
        isBusy = true; isTyping = false
        let q = query
        Task {
            let hits = await model.markAll(q)
            isBusy = false
            var text = EditorWords.found(hits.found, new: hits.new)
            // A scan looks like text but can't be searched. Saying so prevents a false sense of safety.
            if hits.hasPictures { text += " Pages that are pictures can't be searched, so check those by eye." }
            withAnimation(Motion.settle) { result = text }
            if hits.new > 0 { Haptics.thud() } else { Haptics.warning() }
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}

// MARK: Crop

struct CropPanel: View {
    let model: EditorModel
    @Binding var pages: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropMath.presets(page: model.size(model.page))) { p in
                        ShellChip(title: p.title, isOn: model.cropRatio == p.id) { withAnimation(Motion.quick) { model.setCropShape(p) } }.accessibilityIdentifier("shape-\(p.id)")
                    }
                }
                .padding(.horizontal, Theme.gutter)
            }
            if model.pageCount > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Pages to crop")
                    PagesField(title: "Pages to crop", text: $pages, pageCount: model.pageCount)
                    FieldNote(text: EditorWords.layers(model.layered, of: model.pageCount))
                }
                .padding(.horizontal, Theme.gutter)
            }
        }
    }
}
