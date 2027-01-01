import PDFTools
import SwiftUI
import ToolModel
import UIKit

/// Shows a form with its boxes on the page. Tap one to fill it in, or walk through them with next and previous.
struct FillFormView: View {
    let file: InputFile
    let onRun: ([String: String]) -> Void
    @State private var flow: FormFlow?
    @State private var problem: ToolError?
    @State private var pages: [CGSize] = []
    @State private var current: FormField?
    @State private var text = ""
    @State private var zoom: CGFloat = 1
    @State private var pinching: CGFloat = 1
    @State private var asksToLeave = false
    /// The pages on screen. Only a page that has been there has its boxes, so only then can they be scrolled to.
    @State private var made: Set<Int> = []
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app

    init(file: InputFile, onRun: @escaping ([String: String]) -> Void) { self.file = file; self.onRun = onRun }

    private var changes: [String: String] { flow?.changes ?? [:] }
    private var hasUnsaved: Bool {
        // Words still being typed count too, or going back would lose them without a question.
        if let current, isWords(current), let flow, text != flow.value(current) { return true }
        // A job can be stopped or fail, so the answers count as unsaved until the person leaves.
        return !changes.isEmpty
    }

    var body: some View {
        content
            .screen()
            .toolbar { bar }
            .navigationBarBackButtonHidden(hasUnsaved)
            .sheet(isPresented: $asksToLeave) {
                LeaveSheet(title: "Leave without saving?", text: "What you filled in will be lost.", stay: "Keep filling in", leave: "Leave without saving") { asksToLeave = false; dismiss() }
            }
            .task { await load() }
    }
    @ViewBuilder private var content: some View {
        if let problem {
            EmptyState(title: problem.title, text: problem.message) { badge("exclamationmark.triangle", Theme.amber, Theme.amberSoft) }.frame(maxHeight: .infinity)
        } else if let flow {
            if flow.fields.isEmpty { empty } else { form(flow) }
        } else {
            VStack(spacing: 14) { Skeleton(radius: 8).aspectRatio(0.707, contentMode: .fit); Spacer(minLength: 0) }.padding(Theme.gutter)
        }
    }
    private func badge(_ icon: String, _ color: Color, _ back: Color) -> some View {
        Image(systemName: icon).font(.system(size: 30, weight: .medium)).foregroundStyle(color).frame(width: 84, height: 84).background(back, in: .circle).accessibilityHidden(true)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            EmptyState(title: "No boxes to fill in", text: "This PDF only looks like a form. The app can find the lines and boxes for you, or you can write anywhere on the page.") {
                badge("square.and.pencil", Theme.crimson, Theme.tint)
            }
        }
        .frame(maxHeight: .infinity)
        .bottomBar {
            PrimaryButton("Make it fillable") { app.open(.tool("detect-fields", [file])) }.accessibilityIdentifier("detect-fields")
            SecondaryButton("Write on the page") { Haptics.tap(); app.open(.tool("add-content", [file])) }.accessibilityIdentifier("write-on-page")
        }
    }

    // MARK: The form

    private func form(_ flow: FormFlow) -> some View {
        GeometryReader { g in
            ScrollViewReader { reader in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(spacing: 12) { ForEach(pages.indices, id: \.self) { page($0, flow, width: (g.size.width - 24) * shownZoom) } }
                        .padding(12)
                }
                .background(Theme.soft)
                .simultaneousGesture(magnify)
                .onChange(of: current) { _, now in if let now { show(now, reader) } }
            }
        }
        .safeAreaInset(edge: .bottom) { VStack(spacing: 0) { if let current { entry(current, flow) } else { bottom(flow) } }.animation(Motion.settle, value: current == nil) }
        .onChange(of: isTyping) { if !isTyping { store() } }
    }
    private func show(_ f: FormField, _ reader: ScrollViewProxy) {
        func center() { withAnimation(Motion.settle) { reader.scrollTo(FormFlow.key(f), anchor: .center) } }
        guard !made.contains(f.page) else { center(); return }
        // The page comes first. Its boxes can be found a moment later.
        withAnimation(Motion.settle) { reader.scrollTo(f.page, anchor: .center) }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if current == f { center() }
        }
    }
    private var shownZoom: CGFloat { min(3, max(1, zoom * pinching)) }
    private var magnify: some Gesture {
        MagnifyGesture().onChanged { pinching = $0.magnification }.onEnded { _ in zoom = shownZoom; pinching = 1 }
    }
    private func page(_ n: Int, _ flow: FormFlow, width: CGFloat) -> some View {
        let size = pages[n], scale = size.width > 0 ? width / size.width : 1
        return ZStack(alignment: .topLeading) {
            // Rendered for the resting zoom, and stretched only while the fingers move.
            PageThumb(file: file, page: n, width: max(60, width / shownZoom * zoom), height: max(60, size.height * scale / shownZoom * zoom), radius: 2)
                .scaleEffect(shownZoom / zoom, anchor: .topLeading).frame(width: width, height: size.height * scale, alignment: .topLeading)
            ForEach(flow.fields.filter { $0.page == n }, id: \.self) { f in
                // Padding instead of an offset, so scrolling to a field finds its real place.
                box(f, flow, scale: scale).id(FormFlow.key(f)).padding(.leading, max(0, CGFloat(f.rect.x) * scale)).padding(.top, max(0, CGFloat(f.rect.y) * scale))
            }
        }
        .frame(width: width, height: size.height * scale, alignment: .topLeading)
        .accessibilityElement(children: .contain).accessibilityLabel("Page \(n + 1)")
        .onAppear { made.insert(n) }.onDisappear { made.remove(n) }
    }
    private func box(_ f: FormField, _ flow: FormFlow, scale: CGFloat) -> some View {
        let isCurrent = current.map { FormFlow.key($0) == FormFlow.key(f) } ?? false, canFill = FormFlow.canFill(f)
        let shown = isCurrent && isWords(f) ? text : flow.value(f), changed = flow.changes[f.id] != nil || (isCurrent && isWords(f))
        let w = max(8, CGFloat(f.rect.width) * scale), h = max(8, CGFloat(f.rect.height) * scale)
        return Button { tap(f) } label: {
            ZStack(alignment: .leading) {
                Rectangle().fill(canFill ? Theme.crimson.opacity(isCurrent ? 0.16 : 0.07) : Color.clear)
                // Values that were already there are part of the page's picture. Only new ones are drawn on top.
                if changed { value(f, shown, height: h, scale: scale).frame(width: w, height: h, alignment: isBox(f) ? .center : isTall(f) ? .topLeading : .leading).background(Color.white) }
                Rectangle().strokeBorder(isCurrent ? Theme.crimsonFill : Theme.crimsonFill.opacity(canFill ? 0.35 : 0), lineWidth: isCurrent ? 2 : 1)
            }
            .frame(width: w, height: h).clipped().contentShape(Rectangle().inset(by: min(0, (min(w, h) - 36) / 2)))
        }
        .buttonStyle(.plain).disabled(f.isReadOnly || isButton(f))
        .accessibilityLabel(name(f)).accessibilityValue(spoken(f, shown)).accessibilityIdentifier("field.\(f.id)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
    @ViewBuilder private func value(_ f: FormField, _ v: String, height: CGFloat, scale: CGFloat) -> some View {
        switch f.kind {
        case .checkbox: Image(systemName: "checkmark").font(.system(size: height * 0.7, weight: .bold)).foregroundStyle(Color.black).opacity(FormFlow.isOn(v) ? 1 : 0)
        case .radio where flow?.option(f) != nil:
            ZStack { Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1); Circle().fill(Color.black).padding(height * 0.25).opacity(v == flow?.option(f) ? 1 : 0) }.padding(1)
        case .text(multiline: true): Text(v).font(.system(size: max(5, 11 * scale))).foregroundStyle(Color.black).padding(2)
        default: Text(v.replacingOccurrences(of: "\n", with: ", ")).font(.system(size: max(5, min(height * 0.62, 26)))).lineLimit(1).minimumScaleFactor(0.4).foregroundStyle(Color.black).padding(.horizontal, 3)
        }
    }
    private func name(_ f: FormField) -> String {
        let label = f.label.isEmpty ? "Field" : f.label
        guard let option = flow?.option(f) else { return label }
        return "\(label), \(option)"
    }
    private func isWords(_ f: FormField) -> Bool { if case .text = f.kind { return true }; return false }
    private func isTall(_ f: FormField) -> Bool { if case .text(multiline: true) = f.kind { return true }; return false }
    private func isBox(_ f: FormField) -> Bool { f.kind == .checkbox || flow?.option(f) != nil }
    private func isButton(_ f: FormField) -> Bool { f.kind == .button }
    private func spoken(_ f: FormField, _ v: String) -> String {
        switch f.kind {
        case .checkbox: return FormFlow.isOn(v) ? "Checked" : "Not checked"
        case .signature: return "Signature box"
        case .radio where flow?.option(f) != nil: return v == flow?.option(f) ? "Selected" : "Not selected"
        default: return v.isEmpty || v == "Off" ? "Empty" : v.replacingOccurrences(of: "\n", with: ", ")
        }
    }

    // MARK: The bar at the bottom

    private func bottom(_ flow: FormFlow) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text("\(flow.filledCount) of \(flow.fieldCount) filled in").font(.caption100).foregroundStyle(Theme.inkSoft).contentTransition(.numericText())
                Spacer()
                if let first = flow.next(after: nil) { Button("Start at the top") { go(first) }.font(.caption100.weight(.semibold)).foregroundStyle(Theme.crimson).frame(minHeight: 44).accessibilityIdentifier("first-field") }
            }
            PrimaryButton("Save form") { save() }.disabled(changes.isEmpty).accessibilityIdentifier("run")
        }
        .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 8).background(Theme.paper.opacity(0.96))
    }
    /// The box being filled in, large enough to read, with the way to the next one.
    private func entry(_ f: FormField, _ flow: FormFlow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text(f.label.isEmpty ? "Field" : f.label).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft).lineLimit(2)
                Spacer(minLength: 8)
                arrow("chevron.up", "Previous field", flow.next(after: f, by: -1)); arrow("chevron.down", "Next field", flow.next(after: f))
                Button("Done") { store(); isTyping = false; withAnimation(Motion.settle) { current = nil } }.font(.button100).foregroundStyle(Theme.crimson).frame(minWidth: 56, minHeight: 44).accessibilityIdentifier("field-done")
            }
            control(f, flow)
        }
        .padding(.horizontal, Theme.gutter).padding(.top, 6).padding(.bottom, 10).background(Theme.paper)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
    private func arrow(_ icon: String, _ name: String, _ to: FormField?) -> some View {
        Button { if let to { go(to) } } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(to == nil ? Theme.inkSoft.opacity(0.4) : Theme.ink).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).disabled(to == nil).accessibilityLabel(name).accessibilityIdentifier(name == "Next field" ? "next-field" : "previous-field")
    }
    @ViewBuilder private func control(_ f: FormField, _ flow: FormFlow) -> some View {
        switch f.kind {
        case let .text(multiline):
            TextField(f.label.isEmpty ? "Type here" : f.label, text: $text, axis: multiline ? .vertical : .horizontal).lineLimit(multiline ? 2...5 : 1...1)
                .focused($isTyping).onAppear { isTyping = true }.submitLabel(multiline ? .return : .next).autocorrectionDisabled(!multiline)
                .onSubmit { if !multiline { if let next = flow.next(after: f) { go(next) } else { store(); current = nil } } }
                .padding(.vertical, multiline ? 10 : 0).modifier(FieldBox(isActive: isTyping)).accessibilityIdentifier("field-text")
        case .checkbox:
            Toggle(isOn: Binding(get: { FormFlow.isOn(flow.value(f)) }, set: { if $0 != FormFlow.isOn(flow.value(f)) { self.flow?.toggle(f); Haptics.tick() } })) { Text("Checked").font(.rowTitle).foregroundStyle(Theme.ink) }
                .tint(Theme.crimson).frame(minHeight: 52).accessibilityIdentifier("field-toggle")
        case let .radio(options), let .choice(options):
            if options.count > 6 { longList(f, options, flow) } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(options, id: \.self) { o in ShellChip(title: o, isOn: flow.chosen(f).contains(o)) { pick(f, o) } } }
                }
                .frame(minHeight: 52)
            }
        case .signature:
            Text("Save the form first. Then use Sign to put your signature here.").font(.caption100).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
        case .button: EmptyView()
        }
    }

    /// Countries, years and other lists that are too long for a row of chips.
    private func longList(_ f: FormField, _ options: [String], _ flow: FormFlow) -> some View {
        let chosen = flow.chosen(f), now = chosen.joined(separator: ", ")
        return Menu {
            ForEach(options, id: \.self) { o in Button { pick(f, o) } label: { if chosen.contains(o) { Label(o, systemImage: "checkmark") } else { Text(o) } } }
        } label: {
            HStack {
                Text(now.isEmpty ? "Choose" : now).foregroundStyle(now.isEmpty ? Theme.inkSoft : Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSoft)
            }
            .modifier(FieldBox())
        }
        .accessibilityIdentifier("field-choices")
    }

    // MARK: Changing

    private func tap(_ f: FormField) {
        if isBox(f) {
            store(); isTyping = false
            if let option = flow?.option(f) { flow?.set(f, option) } else { flow?.toggle(f) }
            current = f
            Haptics.tick()
            return
        }
        go(f)
    }
    private func go(_ f: FormField) {
        store()
        current = f
        text = flow?.value(f) ?? ""
        isTyping = isWords(f)
        Haptics.tick()
    }
    /// Keeps what was typed so far.
    private func store() { if let current, isWords(current) { flow?.set(current, text) } }
    private func pick(_ f: FormField, _ option: String) { flow?.pick(f, option); Haptics.tick() }
    private func save() {
        store()
        let new = changes
        guard !new.isEmpty else { return }
        onRun(new)
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        if hasUnsaved {
            ToolbarItem(placement: .topBarLeading) {
                Button { store(); asksToLeave = true } label: { Image(systemName: "chevron.left").fontWeight(.semibold).foregroundStyle(Theme.ink) }.accessibilityLabel("Back").accessibilityIdentifier("leave")
            }
        }
        if let flow, !flow.fields.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button { withAnimation(Motion.settle) { zoom = zoom > 1.05 ? 1 : 2 } } label: { Image(systemName: zoom > 1.05 ? "minus.magnifyingglass" : "plus.magnifyingglass") }
                    .accessibilityLabel(zoom > 1.05 ? "Zoom out" : "Zoom in")
            }
        }
    }

    private func load() async {
        guard flow == nil, problem == nil else { return }
        let file = self.file
        let result = await Task.detached(priority: .userInitiated) { () -> Result<([FormField], [CGSize]), Error> in
            Result {
                let doc = try PDFSource.document(file)
                let sizes = (0..<doc.pageCount).map { doc.page(at: $0)?.displaySize ?? CGSize(width: 595, height: 842) }
                return (try FormReader.fields(file), sizes)
            }
        }.value
        withAnimation(Motion.quick) {
            switch result {
            case let .success((fields, sizes)): pages = sizes; flow = FormFlow(fields)
            case let .failure(error): problem = (error as? ToolError) ?? .damaged
            }
        }
    }
}
