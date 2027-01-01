import SwiftUI

/// Shrinks slightly while pressed. Used by everything tappable.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// The one main button on a screen.
struct PrimaryButton: View {
    let title: String
    var icon: String?
    var isBusy = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    init(_ title: String, icon: String? = nil, isBusy: Bool = false, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.isBusy = isBusy; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy { ProgressView().tint(.white) } else if let icon { Image(systemName: icon) }
                Text(title).contentTransition(.numericText())
            }
            .font(.button100).foregroundStyle(isEnabled ? Theme.onCrimson : Theme.inkSoft)
            .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight)
            .background(isEnabled ? Theme.crimsonFill : Theme.soft, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
        }
        .buttonStyle(PressStyle()).disabled(isBusy).animation(Motion.quick, value: isEnabled)
    }
}

struct SecondaryButton: View {
    let title: String
    var icon: String?
    let action: () -> Void
    init(_ title: String, icon: String? = nil, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { if let icon { Image(systemName: icon) }; Text(title) }
                .font(.button100).foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight)
                .background(Theme.soft, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
        }.buttonStyle(PressStyle())
    }
}

/// A white card that groups rows.
struct Card<Content: View>: View {
    var padding: CGFloat = 0
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(padding).frame(maxWidth: .infinity)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
    }
}

/// Icon, title, one line of detail and something on the right. The standard row for tools and settings.
struct Row<Trailing: View>: View {
    let icon: String
    let title: String
    var detail: String?
    var highlighted = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(highlighted ? Theme.crimson : Theme.ink)
                .frame(width: 40, height: 40).background(highlighted ? Theme.tint : Theme.soft, in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rowTitle).foregroundStyle(Theme.ink)
                if let detail { Text(detail).font(.caption100).foregroundStyle(Theme.inkSoft).roomy(2) }
            }
            // Takes all the room there is, so words don't wrap while there is still space beside them.
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 11).frame(minHeight: 62).contentShape(.rect)
    }
}
extension Row where Trailing == RowChevron {
    /// A row that opens something.
    init(icon: String, title: String, detail: String? = nil, highlighted: Bool = false) {
        self.init(icon: icon, title: title, detail: detail, highlighted: highlighted) { RowChevron() }
    }
}
/// The small arrow at the end of a row that opens something.
struct RowChevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.small).foregroundStyle(Theme.inkSoft).accessibilityHidden(true) }
}
struct RowDivider: View { var body: some View { Theme.line.frame(height: 1).padding(.leading, 68) } }

/// A grey placeholder with a slow band of light. Shown only when loading takes longer than 150 ms.
struct Skeleton: View {
    var radius: CGFloat = 8
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.soft)
            .overlay { GeometryReader { g in
                LinearGradient(colors: [.clear, Theme.card.opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.7).offset(x: phase * g.size.width * 1.4)
            } }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .onAppear { guard !still else { return }; withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.2 } }
            .accessibilityHidden(true)
    }
}

/// An amber note. For honest limits and partial results.
struct NoteBox: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.caption100).foregroundStyle(Theme.amber).padding(14)
        .background(Theme.amberSoft, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// Something good to know, with nothing to worry about.
struct TipBox: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "lightbulb").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.caption100).foregroundStyle(Theme.inkSoft).padding(14)
        .background(Theme.soft, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// Fades and lifts content in once, staggered down a list.
struct Appear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown || still ? 0 : 10)
            .onAppear { withAnimation(Motion.settle.delay(Motion.stagger(index))) { shown = true } }
    }
}
/// Lets a file's thumbnail grow into the screen it opens, and shrink back on return.
/// Each tab gives its screens one shared space through the environment.
private struct ZoomSpaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues { var zoomSpace: Namespace.ID? { get { self[ZoomSpaceKey.self] } set { self[ZoomSpaceKey.self] = newValue } } }
struct ZoomSpace<Content: View>: View {
    @ViewBuilder let content: Content
    @Namespace private var space
    var body: some View { content.environment(\.zoomSpace, space) }
}
private struct ZoomSource: ViewModifier {
    let id: String
    @Environment(\.zoomSpace) private var space
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let space { content.matchedTransitionSource(id: id, in: space) } else { content }
    }
}
private struct ZoomTarget: ViewModifier {
    let id: String
    @Environment(\.zoomSpace) private var space
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let space { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
    }
}
extension View {
    /// Marks what a screen grows out of. Before iOS 18 the standard push is used.
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }
    func zoomTarget(_ id: String) -> some View { modifier(ZoomTarget(id: id)) }
}

extension View {
    func appear(_ index: Int = 0) -> some View { modifier(Appear(index: index)) }
    /// The standard screen background.
    func screen() -> some View { frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper.ignoresSafeArea()) }
    /// Pins the main button above the home indicator, and "Done" above the keyboard while a number is typed.
    /// A bar with number fields of its own must stay, or typing in them would end at once. It brings its own "Done".
    func bottomBar<V: View>(holdsNumbers: Bool = false, @ViewBuilder _ content: () -> V) -> some View { modifier(BottomBar(holdsNumbers: holdsNumbers, bar: content())) }
}

extension FocusedValues {
    /// True while a number is typed.
    @Entry var numberEntry: Bool?
}

/// Closes a number keyboard, which has no key for it. As tall as the main button it stands in for, so nothing moves.
struct NumberDone: View {
    var body: some View { SecondaryButton("Done") { Keyboard.hide() }.accessibilityIdentifier("number-done") }
}

private struct BottomBar<Bar: View>: ViewModifier {
    let holdsNumbers: Bool
    let bar: Bar
    @FocusedValue(\.numberEntry) private var numberEntry
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) { if numberEntry == true, !holdsNumbers { NumberDone() } else { bar } }
                .padding(.horizontal, Theme.gutter).padding(.top, 12).padding(.bottom, 8)
                // Solid, because words scrolling by behind the buttons would show through and mix with the note above them.
                .background(Theme.paper)
        }
    }
}

/// A limit on lines that lets go when someone uses very large text, so nothing they need to read is cut off.
private struct Roomy: ViewModifier {
    let lines: Int
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View { content.lineLimit(type.isAccessibilitySize ? nil : lines) }
}
extension View {
    func roomy(_ lines: Int) -> some View { modifier(Roomy(lines: lines)) }
}
