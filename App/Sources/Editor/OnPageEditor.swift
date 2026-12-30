import PDFTools
import SwiftUI
import ToolModel
import UIKit

/// The page with something to do on it: sign, stamp, highlight, write, redact, edit or crop.
/// One screen for all of them. Only the panel under the page and what a finger does are different.
struct OnPageEditor: View {
    let tool: Tool
    let file: InputFile
    @Binding var options: OptionValues
    let onRun: ([PageMark]) -> Void
    @State private var model: EditorModel
    @State private var asksToLeave = false
    @State private var asksToRedact = false
    @State private var spreading: PageMark?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still

    init(tool: Tool, file: InputFile, options: Binding<OptionValues>, onRun: @escaping ([PageMark]) -> Void) {
        self.tool = tool; self.file = file; self.onRun = onRun
        _options = options
        _model = State(initialValue: EditorModel(tool: tool, file: file))
    }

    private var isTyping: Bool { model.typing != nil }
    private var count: Int { model.state.marks.count }

    var body: some View {
        Group {
            if let problem = model.problem {
                EmptyState(title: problem.title, text: problem.message) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.amber)
                        .frame(width: 84, height: 84).background(Theme.amberSoft, in: .circle).accessibilityHidden(true)
                }
                .frame(maxHeight: .infinity)
            } else { workspace }
        }
        .screen()
        .toolbar { bar }
        .navigationBarBackButtonHidden(model.hasUnsaved)
        .sheet(isPresented: $asksToLeave) {
            LeaveSheet(title: "Leave without saving?", text: "What you placed on the page will be lost.", stay: "Keep working", leave: "Leave without saving") { asksToLeave = false; dismiss() }
        }
        .sheet(isPresented: $asksToRedact) { RedactSheet(count: count, caution: tool.caution ?? "") { asksToRedact = false; onRun(model.finished()) } }
        .sheet(item: $spreading) { mark in SpreadSheet(model: model, mark: mark) }
        .sheet(item: note) { mark in NoteSheet(words: Self.words(mark)) { model.setNote(mark.id, $0) } }
        .onAppear { model.load() }
    }

    // MARK: Around the page

    private var workspace: some View {
        VStack(spacing: 0) {
            if model.mode == .redact { RedactPanel(model: model).padding(.bottom, 10) }
            PageCanvas(model: model, revision: model.revision)
                .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(alignment: .bottom) { hint }
                // Floats over the page, so selecting something never makes the page jump.
                .overlay(alignment: barIsLow ? .bottom : .top) { selectionBar }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
            if !isTyping, model.pageCount > 1 { EditorPageStrip(file: file, model: model).transition(.opacity) }
            panel.padding(.top, 10)
        }
        .padding(.top, 6)
        .animation(still ? nil : Motion.settle, value: isTyping)
        .bottomBar { if !isTyping { bottom } }
    }
    /// On the side of the page away from what is selected.
    private var barIsLow: Bool { model.selection.map { $0.rect.midY < Double(model.size(model.page).height) / 2 } ?? false }
    @ViewBuilder private var selectionBar: some View {
        if let mark = model.selection, !isTyping, mark.kind != .crop { SelectionBar(model: model, mark: mark, onSpread: { spreading = mark }).padding(.vertical, 6) }
    }
    @ViewBuilder private var hint: some View {
        if let text = hintText, !isTyping, model.selection == nil || model.selection?.kind == .crop {
            Text(text).font(.small.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 7).background(Color.black.opacity(0.65), in: .capsule)
                .padding(12).allowsHitTesting(false).transition(.opacity).accessibilityHidden(true)
                .id(text)
        }
    }
    private var hintText: String? {
        if let armed = model.armed { return armed.hint }
        switch model.canvasTool {
        case .note: return "Tap the page to add a note"
        case .edit: return model.items[model.page]?.isEmpty ?? true || model.itemInHand != nil || model.hasMarks ? nil : "Tap a line or a picture to change it"
        case .highlight, .underline, .strikethrough:
            if model.hasMarks || model.document == nil { return nil }
            return model.hasText(model.page) ? "Drag over the words" : "This page is a picture. Drag to mark an area."
        case .redactBox: return model.hasMarks ? nil : "Drag over what should disappear"
        default: return nil
        }
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 10) {
            switch model.mode {
            case .sign: if !isTyping { SignPanel(model: model) }
            case .stamp: StampPanel(model: model)
            case .annotate: AnnotatePanel(model: model)
            case .place: PlacePanel(model: model)
            case .editContent: ContentPanel(model: model)
            case .crop: CropPanel(model: model, pages: Binding(get: { options.string("pages") }, set: { options["pages"] = .string($0) }))
            case .redact: EmptyView()
            }
        }
    }
    @ViewBuilder private var bottom: some View {
        if model.mode == .redact || model.mode == .editContent, let caution = tool.caution { NoteBox(text: caution) }
        PrimaryButton(EditorWords.button(model.mode, action: tool.action, count: count)) { run() }
            .disabled(!canRun).accessibilityIdentifier("run")
    }
    private var canRun: Bool {
        guard model.canRun else { return false }
        guard model.mode == .crop else { return true }
        return ((try? PageSelection.parse(options.string("pages"), pageCount: max(1, model.pageCount)))?.isEmpty ?? true) == false
    }
    private func run() {
        model.commitTyping()
        guard model.canRun else { return }
        if model.mode == .redact { asksToRedact = true } else { onRun(model.finished()) }
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        if model.hasUnsaved {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.commitTyping(); asksToLeave = true } label: { Image(systemName: "chevron.left").fontWeight(.semibold) }.accessibilityLabel("Back").accessibilityIdentifier("leave")
            }
        }
        if model.canUndo || model.canRedo {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!model.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("undo-mark")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!model.canRedo).accessibilityLabel("Redo").accessibilityIdentifier("redo-mark")
            }
        }
    }

    // MARK: Notes

    private var note: Binding<PageMark?> {
        Binding(get: { model.state[model.openNote] }, set: { if $0 == nil { closeNote() } })
    }
    private func closeNote() {
        guard let id = model.openNote else { return }
        model.openNote = nil
        // Swiping the sheet away without writing anything takes the empty note off the page.
        if let m = model.state[id], case .note("") = m.kind { model.setNote(id, "") }
    }
    private static func words(_ m: PageMark) -> String { if case let .note(t) = m.kind { return t }; return "" }
}

/// All pages in a row. A dot shows where something was placed.
private struct EditorPageStrip: View {
    let file: InputFile
    let model: EditorModel
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) { ForEach(0..<model.pageCount, id: \.self) { cell($0).id($0) } }.padding(.horizontal, Theme.gutter)
            }
            .frame(height: 74)
            .onChange(of: model.page) { withAnimation(Motion.settle) { reader.scrollTo(model.page, anchor: .center) } }
        }
        .sensoryFeedback(.selection, trigger: model.page)
    }
    private func cell(_ n: Int) -> some View {
        let on = n == model.page, marked = model.state.pages.contains(n)
        return Button { model.show(n) } label: {
            VStack(spacing: 2) {
                PageThumb(file: file, page: n, width: 36, height: 48)
                    .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.crimson, lineWidth: 2).opacity(on ? 1 : 0) }
                    .overlay(alignment: .topTrailing) { Circle().fill(Theme.crimson).frame(width: 8, height: 8).offset(x: 3, y: -3).opacity(marked && model.mode != .crop ? 1 : 0) }
                Text("\(n + 1)").font(.system(size: 11, weight: on ? .semibold : .regular)).monospacedDigit().foregroundStyle(on ? Theme.crimson : Theme.inkSoft)
            }
            .frame(minWidth: 44, minHeight: 66).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).animation(Motion.quick, value: on)
        .accessibilityLabel("Page \(n + 1)").accessibilityValue(marked ? "Has marks" : "").accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("strip.\(n + 1)")
    }
}

// MARK: Sheets

/// The safe choice is the big button. Leaving is possible but quiet.
struct LeaveSheet: View {
    let title: String
    let text: String
    let stay: String
    let leave: String
    let onLeave: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        EditorSheet(title: title, text: text) {
            PrimaryButton(stay) { dismiss() }
            Button(leave, action: onLeave).font(.button100).foregroundStyle(Theme.crimson).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect).accessibilityIdentifier("leave-now")
        }
    }
}

/// The second step before something is removed for good.
private struct RedactSheet: View {
    let count: Int
    let caution: String
    let onRedact: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        EditorSheet(title: EditorWords.confirm(count), text: caution) {
            PrimaryButton(EditorWords.button(.redact, action: "", count: count), action: onRedact).accessibilityIdentifier("redact-now")
            Button("Not yet") { dismiss() }.font(.button100).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect)
        }
    }
}

/// A title, a sentence and some buttons, as tall as they need to be.
struct EditorSheet<Content: View>: View {
    let title: String
    let text: String
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 260
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                if !text.isEmpty { Text(text).font(.bodyText).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10) }
                content
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 28).padding(.bottom, 12)
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { _, h in height = h } } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.card.ignoresSafeArea())
        .presentationDetents([.height(height), .large]).presentationDragIndicator(.visible).presentationCornerRadius(28)
    }
}

/// Copies a mark to other pages.
private struct SpreadSheet: View {
    let model: EditorModel
    let mark: PageMark
    @State private var pages = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app

    private var chosen: [Int] { ((try? PageSelection.parse(pages, pageCount: model.pageCount)) ?? []).filter { $0 != mark.page } }
    private var button: String { chosen.count == 1 ? "Place on 1 more page" : "Place on \(chosen.count) more pages" }
    var body: some View {
        EditorSheet(title: "Place on more pages", text: "It lands in the same spot on each page.") {
            PagesField(title: "Pages", text: $pages, pageCount: model.pageCount)
            PrimaryButton(button) {
                Keyboard.hide()
                let before = Set(model.state.marks.map(\.id)), added = model.spread(mark.id, to: chosen)
                let new = Set(model.state.marks.map(\.id)).subtracting(before)
                dismiss()
                if added == 0 { app.say("It's already on those pages") } else { app.say(added == 1 ? "Placed on 1 more page" : "Placed on \(added) more pages", undo: { model.take(new) }) }
            }
            .disabled(chosen.isEmpty).padding(.top, 10).accessibilityIdentifier("spread-now")
        }
    }
}

/// The words of a note.
private struct NoteSheet: View {
    @State var words: String
    let onSave: (String) -> Void
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        EditorSheet(title: "Note", text: "") {
            TextField("Write something", text: $words, axis: .vertical).lineLimit(3...8).focused($isTyping).padding(.vertical, 12).modifier(FieldBox(isActive: isTyping))
                .accessibilityIdentifier("note-text")
            PrimaryButton("Save note") { onSave(words); dismiss() }
                .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).padding(.top, 10).accessibilityIdentifier("save-note")
        }
        .onAppear { isTyping = true }
    }
}
