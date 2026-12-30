import SwiftUI
import ToolModel

/// Cuts a file into parts. The strip shows where each part starts; the list gives exact pages.
struct PartsView: View {
    @Bindable var session: ToolSession
    let file: InputFile
    let onRun: (ToolPayload) -> Void
    @State private var plan: PartsPlan
    @State private var editing: PartsPlan.Part?

    init(session: ToolSession, file: InputFile, pageCount: Int, onRun: @escaping (ToolPayload) -> Void) {
        self.session = session; self.file = file; self.onRun = onRun
        _plan = State(initialValue: PartsPlan(pageCount: pageCount))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                FileChip(file: file, facts: session.facts[file.url])
                if plan.pageCount > 1 {
                    SectionLabel("Tap between two pages to cut there").padding(.top, 18).padding(.bottom, 8)
                    PartsStrip(file: file, plan: plan) { page in
                        withAnimation(Motion.settle) { plan.toggleCut(after: page) }
                        Haptics.tap()
                    }.padding(.horizontal, -Theme.gutter)
                }
                SectionLabel("Parts").padding(.top, 22).padding(.bottom, 8)
                Card {
                    ForEach(Array(plan.parts.enumerated()), id: \.element.id) { i, part in
                        partRow(i, part).transition(.opacity)
                        if i < plan.parts.count - 1 || plan.canAdd { Theme.line.frame(height: 1).padding(.leading, 16) }
                    }
                    if plan.canAdd { addRow }
                }
                if !session.tool.options.isEmpty { OptionsForm(tool: session.tool, state: $session.form, pageCount: plan.pageCount, picks: session.picks.url).padding(.top, 20) }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 8).padding(.bottom, 24)
        }
        .screen()
        .bottomBar {
            Text(plan.note ?? "Your original file is kept.").font(.caption100).foregroundStyle(plan.note == nil ? Theme.inkSoft : Theme.amber).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .animation(Motion.quick, value: plan.note)
            PrimaryButton(plan.buttonTitle) { onRun(.parts(plan.ranges)) }.accessibilityIdentifier("run")
        }
        .sheet(item: $editing) { part in
            RangeSheet(title: "Part \((plan.parts.firstIndex { $0.id == part.id } ?? 0) + 1)", pageCount: plan.pageCount, range: part.range, canRemove: plan.parts.count > 1) { first, last in
                withAnimation(Motion.settle) { plan.setRange(part.id, first: first, last: last) }
            } onRemove: {
                withAnimation(Motion.settle) { plan.remove(part.id) }
            }
        }
        .asksBeforeLeaving(plan.ranges != PartsPlan(pageCount: plan.pageCount).ranges, text: "The parts you set will be lost.")
    }
    private func partRow(_ i: Int, _ part: PartsPlan.Part) -> some View {
        Button { Haptics.tap(); editing = part } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Part \(i + 1)").font(.rowTitle).foregroundStyle(Theme.ink)
                    Text(PartsPlan.label(part.range)).font(.caption100).foregroundStyle(Theme.inkSoft).contentTransition(.numericText())
                }
                Spacer()
                Image(systemName: "pencil").foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
            }.padding(.horizontal, 16).frame(minHeight: 62).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.99)).accessibilityHint("Changes its pages").accessibilityIdentifier("part.\(i + 1)")
        .contextMenu { if plan.parts.count > 1 { Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(Motion.settle) { plan.remove(part.id) } } } }
    }
    private var addRow: some View {
        Button { Haptics.tap(); withAnimation(Motion.settle) { _ = plan.add() } } label: {
            HStack { Text("Add a part").font(.button100); Spacer(); Image(systemName: "plus").accessibilityHidden(true) }
                .foregroundStyle(Theme.crimson).padding(.horizontal, 16).frame(minHeight: 58).contentShape(.rect)
        }.buttonStyle(PressStyle(scale: 0.99)).accessibilityIdentifier("addPart")
    }
}

/// The file being worked on: first page, name and size.
struct FileChip: View {
    let file: InputFile
    let facts: FileFacts?
    var body: some View {
        HStack(spacing: 12) {
            PageThumb(file: file, width: 40, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(facts?.detail ?? " ").font(.caption100).foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}

/// Pages side by side, tinted by part. The space between two pages is a button that cuts or joins.
private struct PartsStrip: View {
    let file: InputFile
    let plan: PartsPlan
    let onCut: (Int) -> Void
    private let thumb: CGFloat = 52

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(0..<plan.pageCount, id: \.self) { page in cell(page) }
            }.padding(.horizontal, Theme.gutter).frame(height: 128)
        }.scrollIndicators(.hidden)
    }
    private func cell(_ page: Int) -> some View {
        let part = plan.partIndex(ofPage: page)
        let starts = page == 0 || plan.partIndex(ofPage: page - 1) != part
        let ends = page == plan.pageCount - 1 || plan.isCut(after: page)
        return HStack(spacing: 0) {
            VStack(spacing: 6) {
                PageThumb(file: file, page: page, width: thumb, height: 68).opacity(part == nil ? 0.4 : 1)
                Text("\(page + 1)").font(.caption2).monospacedDigit().foregroundStyle(Theme.inkSoft)
                Text(starts ? part.map { "Part \($0 + 1)" } ?? "Left out" : " ").font(.caption2.weight(.semibold)).foregroundStyle(part == nil ? Theme.inkSoft : Theme.crimson).lineLimit(1).fixedSize()
                    .frame(width: thumb, alignment: .leading)
            }
            .padding(.top, 8).padding(.leading, starts ? 10 : 0).padding(.trailing, ends ? 10 : 0).frame(height: 128, alignment: .top)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: starts ? 14 : 0, bottomLeadingRadius: starts ? 14 : 0, bottomTrailingRadius: ends ? 14 : 0, topTrailingRadius: ends ? 14 : 0, style: .continuous)
                    .fill(part == nil ? Theme.soft : Theme.tint)
            }
            if page < plan.pageCount - 1 { gap(page, isCut: ends, joined: part != nil) }
        }
        .accessibilityElement(children: .contain)
    }
    private func gap(_ page: Int, isCut: Bool, joined: Bool) -> some View {
        Button { onCut(page) } label: {
            ZStack {
                if !isCut { Rectangle().fill(joined ? Theme.tint : Theme.soft) }
                Image(systemName: "scissors").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(-90))
                    .foregroundStyle(isCut ? Theme.onCrimson : Theme.crimson.opacity(0.55)).frame(width: 20, height: 20)
                    .background { if isCut { Circle().fill(Theme.crimsonFill) } }.offset(y: -22)
            }.frame(width: 28, height: 128).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(isCut ? "Join pages \(page + 1) and \(page + 2)" : "Cut after page \(page + 1)").accessibilityIdentifier("cut.\(page + 1)")
    }
}

/// Two wheels for the first and last page of a part.
private struct RangeSheet: View {
    let title: String
    let pageCount: Int
    let canRemove: Bool
    let onSave: (Int, Int) -> Void
    let onRemove: () -> Void
    @State private var first: Int
    @State private var last: Int
    @Environment(\.dismiss) private var dismiss

    init(title: String, pageCount: Int, range: ClosedRange<Int>, canRemove: Bool, onSave: @escaping (Int, Int) -> Void, onRemove: @escaping () -> Void) {
        self.title = title; self.pageCount = pageCount; self.canRemove = canRemove; self.onSave = onSave; self.onRemove = onRemove
        _first = State(initialValue: range.lowerBound); _last = State(initialValue: range.upperBound)
    }
    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.sectionTitle).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) { wheel("From page", $first); wheel("To page", $last) }
            PrimaryButton("Use \(PartsPlan.label(first...max(first, last)).lowercased())") { onSave(first, last); dismiss() }
            if canRemove { Button("Remove this part") { onRemove(); dismiss() }.font(.button100).foregroundStyle(Theme.crimson).frame(minHeight: 44) }
        }
        .padding(.horizontal, Theme.gutter).padding(.top, 28).padding(.bottom, 8).frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.card.ignoresSafeArea())
        .onChange(of: first) { if last < first { last = first } }
        .onChange(of: last) { if first > last { first = last } }
        .presentationDetents([.height(400), .large]).presentationDragIndicator(.visible)
    }
    private func wheel(_ label: String, _ value: Binding<Int>) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
            Picker(label, selection: value) { ForEach(0..<pageCount, id: \.self) { Text("\($0 + 1)").tag($0) } }.pickerStyle(.wheel).frame(height: 160).clipped()
        }.frame(maxWidth: .infinity)
    }
}
