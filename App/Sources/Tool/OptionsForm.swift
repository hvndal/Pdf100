import SwiftUI
import ToolModel

/// Draws every option a tool has, in the order of the catalog. Options that don't apply slide away.
struct OptionsForm: View {
    let tool: Tool
    @Binding var state: ToolFormState
    var pageCount: Int?
    /// Problems found when the button was pressed, by option id.
    var problems: [String: String] = [:]
    /// Changes when a password was wrong, to shake the field.
    var shake = 0
    /// Extra text on option cards, by option id and choice id.
    var trailing: [String: [String: String?]] = [:]
    let picks: URL
    /// Options with nothing to choose for these files.
    var hidden: Set<String> = []

    private var specs: [OptionSpec] { FormLogic.visible(tool, state.values).filter { !hidden.contains($0.id) } }

    var body: some View {
        VStack(spacing: 20) {
            ForEach(FormLogic.blocks(specs)) { block in
                blockView(block).transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Motion.settle, value: specs.map(\.id))
    }

    @ViewBuilder private func blockView(_ block: FormLogic.Block) -> some View {
        if block.isCard {
            VStack(spacing: 8) {
                Card {
                    ForEach(block.specs) { spec in
                        if spec.id != block.specs.first?.id { Theme.line.frame(height: 1).padding(.leading, 16) }
                        row(spec)
                    }
                }
                ForEach(block.specs) { spec in
                    if let text = problemText(spec) { FieldNote(text: text, isProblem: true) }
                }
            }
        } else if let spec = block.specs.first { control(spec) }
    }

    // MARK: Rows inside a card

    @ViewBuilder private func row(_ spec: OptionSpec) -> some View {
        switch spec.kind {
        case .toggle:
            Toggle(isOn: bool(spec)) { rowText(spec) }.tint(Theme.crimson).padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 60)
                .sensoryFeedback(.selection, trigger: state.values.bool(spec.id)).accessibilityIdentifier("option.\(spec.id)")
        case let .menu(choices): MenuRow(spec: spec, choices: choices, value: string(spec))
        case let .number(range, unit):
            HStack(spacing: 8) { rowText(spec); Spacer(minLength: 4); NumberStepper(title: spec.title, range: limits(spec, range), unit: unit, value: number(spec)) }
                .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 8).frame(minHeight: 60)
        case .image:
            FilePickRow(title: spec.title, kinds: FileKind.images, allowsPhotos: true, folder: picks, current: state.values.file(spec.id)) { state.values[spec.id] = .file($0) }
        case let .file(kinds):
            FilePickRow(title: spec.title, kinds: kinds, allowsPhotos: false, folder: picks, current: state.values.file(spec.id)) { state.values[spec.id] = .file($0) }
        default: EmptyView()
        }
    }
    /// A page number ends at the last page.
    private func limits(_ spec: OptionSpec, _ range: ClosedRange<Double>) -> ClosedRange<Double> {
        guard spec.id == "page", let pageCount else { return range }
        return range.clamped(to: 1...Double(max(1, pageCount)))
    }
    private func rowText(_ spec: OptionSpec) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(spec.title).font(.rowTitle).foregroundStyle(Theme.ink)
            if let help = spec.help { Text(help).font(.caption100).foregroundStyle(Theme.inkSoft) }
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Controls that stand alone

    private func control(_ spec: OptionSpec) -> some View {
        VStack(spacing: 8) {
            if !hasOwnTitle(spec) { SectionLabel(spec.title) }
            bare(spec)
            if let help = spec.help { FieldNote(text: help) }
            if let text = problemText(spec), !isPages(spec) { FieldNote(text: text, isProblem: true) }
        }
    }
    private func hasOwnTitle(_ spec: OptionSpec) -> Bool { if case .slider = spec.kind { true } else { false } }
    private func isPages(_ spec: OptionSpec) -> Bool { if case .pages = spec.kind { true } else { false } }

    @ViewBuilder private func bare(_ spec: OptionSpec) -> some View {
        switch spec.kind {
        case let .cards(choices): ChoiceCards(choices: choices, value: string(spec), trailing: trailing[spec.id] ?? [:])
        case let .segments(choices): Segments(choices: choices, value: string(spec))
        case let .slider(range, step, unit): ValueSlider(title: spec.title, range: range, step: step, unit: unit, value: number(spec))
        case let .text(placeholder, multiline): PlainField(spec: spec, placeholder: placeholder, multiline: multiline, text: string(spec), isProblem: problemText(spec) != nil)
        case let .password(confirm): passwords(spec, confirm: confirm)
        case .pages: PagesField(title: spec.title, text: string(spec), pageCount: pageCount)
        case .color: ColorSwatches(title: spec.title, hex: string(spec))
        case let .words(placeholder): WordChips(title: spec.title, placeholder: placeholder, words: words(spec))
        case .toggle, .menu, .number, .image, .file: Card { row(spec) }
        }
    }
    @ViewBuilder private func passwords(_ spec: OptionSpec, confirm: Bool) -> some View {
        let first = state.values.string(spec.id), second = state.confirmations[spec.id] ?? ""
        PasswordField(title: spec.title, text: string(spec), isProblem: problems[spec.id] != nil).modifier(Shake(trigger: shake))
        if confirm {
            if !first.isEmpty { StrengthBars(password: first).transition(.opacity) }
            PasswordField(title: "Type it again", text: confirmation(spec), isProblem: problemText(spec) != nil, isMatched: !first.isEmpty && first == second)
        }
    }

    // MARK: Values

    /// Only problems worth pointing out while someone is still typing.
    private func problemText(_ spec: OptionSpec) -> String? {
        if let p = problems[spec.id] { return p }
        guard let p = FormLogic.problem(spec, state, tool: tool.id, pageCount: pageCount), !p.isQuiet else { return nil }
        return p.text
    }
    private func string(_ spec: OptionSpec) -> Binding<String> { Binding(get: { state.values.string(spec.id) }, set: { state.values[spec.id] = .string($0) }) }
    private func bool(_ spec: OptionSpec) -> Binding<Bool> { Binding(get: { state.values.bool(spec.id) }, set: { state.values[spec.id] = .bool($0) }) }
    private func number(_ spec: OptionSpec) -> Binding<Double> { Binding(get: { state.values.double(spec.id) }, set: { state.values[spec.id] = .number($0) }) }
    private func words(_ spec: OptionSpec) -> Binding<[String]> { Binding(get: { state.values.strings(spec.id) }, set: { state.values[spec.id] = .strings($0) }) }
    private func confirmation(_ spec: OptionSpec) -> Binding<String> { Binding(get: { state.confirmations[spec.id] ?? "" }, set: { state.confirmations[spec.id] = $0 }) }
}

/// A row that shows the chosen value and opens a menu.
private struct MenuRow: View {
    let spec: OptionSpec
    let choices: [Choice]
    @Binding var value: String
    private var current: String { choices.first { $0.id == value }?.title ?? "" }
    var body: some View {
        Menu {
            Picker(spec.title, selection: $value) { ForEach(choices) { Text($0.title).tag($0.id) } }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec.title).font(.rowTitle).foregroundStyle(Theme.ink)
                    if let help = spec.help { Text(help).font(.caption100).foregroundStyle(Theme.inkSoft) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(current).font(.bodyText).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.inkSoft)
            }.padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 60).contentShape(.rect)
        }
        .sensoryFeedback(.selection, trigger: value).accessibilityLabel(spec.title).accessibilityValue(current).accessibilityIdentifier("option.\(spec.id)")
    }
}

/// One line or several lines of text.
private struct PlainField: View {
    let spec: OptionSpec
    let placeholder: String
    let multiline: Bool
    @Binding var text: String
    let isProblem: Bool
    @FocusState private var typing: Bool
    private var isAddress: Bool { spec.id == "url" }
    var body: some View {
        TextField(placeholder, text: $text, axis: multiline ? .vertical : .horizontal)
            .lineLimit(multiline ? 3...8 : 1...1).padding(.vertical, multiline ? 14 : 0)
            .keyboardType(isAddress ? .URL : .default).textInputAutocapitalization(isAddress ? .never : .sentences).autocorrectionDisabled(isAddress)
            .submitLabel(.done).focused($typing).modifier(FieldBox(isActive: typing, isProblem: isProblem))
            .accessibilityLabel(spec.title).accessibilityIdentifier("option.\(spec.id)")
    }
}
