import SwiftUI
import ToolModel
import UIKit

/// The cross at the top left of the screens that cover a tool while it works and after.
struct CloseBar<Trailing: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack {
            Button(action: action) { Image(systemName: "xmark").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(label).accessibilityIdentifier("close")
            Spacer()
            trailing
        }.padding(.leading, -12).frame(minHeight: 44)
    }
}
extension CloseBar where Trailing == EmptyView {
    init(label: String, action: @escaping () -> Void) { self.init(label: label, action: action) { EmptyView() } }
}

/// Shown while a job runs. Always names the step and shows real progress.
struct RunningView: View {
    let run: ToolRun
    @State private var asksToStop = false

    private var working: String { run.tool?.working ?? "Working" }
    private var pdf: InputFile? { run.inputs.first }

    var body: some View {
        VStack(spacing: 0) {
            CloseBar(label: "Stop") { asksToStop = true }
            Spacer(minLength: 12)
            SweepingPage(file: pdf).padding(.bottom, 30)
            Text("\(working)…").font(.sectionTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.center).accessibilityIdentifier("working")
            Text(run.step.isEmpty ? "Getting ready" : run.step).font(.bodyText).monospacedDigit().foregroundStyle(Theme.inkSoft)
                .contentTransition(.numericText()).animation(Motion.quick, value: run.step).padding(.top, 4)
            ProgressLine(fraction: run.tracker.fraction).padding(.top, 22)
            TimelineView(.periodic(from: .now, by: 1)) { time in
                ZStack(alignment: .top) {
                    Color.clear.frame(height: 90)
                    if let note = run.tracker.note(now: time.date) { LongJobNote(text: note).transition(.opacity.combined(with: .offset(y: 8))) }
                }.animation(.easeOut(duration: 0.25), value: run.tracker.note(now: time.date) == nil)
            }.padding(.top, 26)
            Spacer(minLength: 12)
            Button("Cancel") { asksToStop = true }.font(.button100).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect)
        }
        .padding(.horizontal, Theme.gutter).screen()
        .sheet(isPresented: $asksToStop) { StopSheet(working: working) { asksToStop = false; run.cancel() } keepGoing: { asksToStop = false } }
        .onAppear { Haptics.thud(); UIAccessibility.post(notification: .screenChanged, argument: "\(working)") }
    }
}

private struct LongJobNote: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "clock").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).monospacedDigit()
            Spacer(minLength: 0)
        }.font(.caption100).foregroundStyle(Theme.inkSoft).padding(.horizontal, 16).padding(.vertical, 14)
            .background(Theme.soft, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// The first page with a soft band of light moving over it.
private struct SweepingPage: View {
    let file: InputFile?
    @State private var phase: CGFloat = -0.7
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.card)
            if let file { PageThumb(file: file, width: 170, height: 226, radius: 6) } else { Image(systemName: "doc").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.inkSoft) }
        }
        .frame(width: 170, height: 226)
        .overlay {
            Rectangle().fill(Theme.crimson.opacity(0.09)).frame(width: 48, height: 320).rotationEffect(.degrees(18)).offset(x: phase * 170)
        }
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
        .onAppear { guard !still else { phase = 0; return }; withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: false)) { phase = 1 } }
        .accessibilityHidden(true)
    }
}

/// A thin bar. If the tool can't say how far it is, a short piece slides along instead of pretending.
struct ProgressLine: View {
    let fraction: Double?
    @State private var slide = false
    @Environment(\.accessibilityReduceMotion) private var still
    private let width: CGFloat = 240
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.line)
            if let fraction { Capsule().fill(Theme.crimson).frame(width: max(6, width * fraction)).animation(.linear(duration: 0.25), value: fraction) } else {
                Capsule().fill(Theme.crimson).frame(width: 70).offset(x: slide ? width : -70)
                    .onAppear { guard !still else { return }; withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: false)) { slide = true } }
            }
        }
        .frame(width: width, height: 6).clipShape(.capsule)
        .accessibilityElement(children: .ignore).accessibilityLabel("Progress").accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "Working")
        .accessibilityIdentifier("progress")
    }
}

/// The safe choice is the big button. Stopping is possible but quiet.
private struct StopSheet: View {
    let working: String
    let stop: () -> Void
    let keepGoing: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Stop \(working.prefix(1).lowercased() + working.dropFirst())?").font(.sectionTitle).foregroundStyle(Theme.ink)
            Text("Nothing will be saved.").font(.bodyText).foregroundStyle(Theme.inkSoft).padding(.top, 6)
            PrimaryButton("Keep going", action: keepGoing).padding(.top, 18)
            Button("Stop", action: stop).font(.button100).foregroundStyle(Theme.crimson).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect).padding(.top, 6).accessibilityIdentifier("stop")
        }
        .padding(.horizontal, Theme.gutter).padding(.top, 28).frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.card.ignoresSafeArea())
        .presentationDetents([.height(250), .medium]).presentationDragIndicator(.visible)
    }
}

/// Says what happened and makes the fix the main button.
struct ErrorView: View {
    let error: ToolError
    let details: String
    let onFix: (Tool) -> Void
    let onChooseFile: () -> Void
    let onBack: () -> Void
    @State private var nod = 0
    @State private var showsDetails = false

    private var fix: Tool? { error.fix.flatMap(Catalog.tool) }
    private var fixTitle: String {
        guard let fix else { return "Back" }
        return fix.id == "repair" ? "Repair this file" : fix.name
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CloseBar(label: "Back to options", action: onBack).padding(.bottom, 10)
                Image(systemName: "exclamationmark.triangle").font(.system(size: 28, weight: .medium)).foregroundStyle(Theme.amber)
                    .symbolEffect(.bounce, value: nod)
                    .frame(width: 64, height: 64).background(Theme.amberSoft, in: .circle).accessibilityHidden(true)
                Text(error.title).font(.screenTitle).foregroundStyle(Theme.ink).padding(.top, 18).accessibilityAddTraits(.isHeader).accessibilityIdentifier("errorTitle")
                Text(error.message).font(.bodyText).foregroundStyle(Theme.inkSoft).padding(.top, 8)
                if showsDetails, !details.isEmpty {
                    Text(details).font(.small.monospaced()).foregroundStyle(Theme.inkSoft).textSelection(.enabled).padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading).background(Theme.soft, in: .rect(cornerRadius: 14, style: .continuous)).padding(.top, 20).transition(.opacity)
                }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.gutter).padding(.vertical, 12)
        }
        .screen()
        .bottomBar {
            if let fix { PrimaryButton(fixTitle) { onFix(fix) } } else { PrimaryButton("Change options", action: onBack) }
            SecondaryButton("Choose another file", action: onChooseFile)
            if !details.isEmpty {
                Button(showsDetails ? "Hide details" : "Show details") { withAnimation(Motion.settle) { showsDetails.toggle() } }
                    .font(.button100).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
        }
        .onAppear { Haptics.error(); nod += 1; UIAccessibility.post(notification: .screenChanged, argument: error.title) }
    }
}
