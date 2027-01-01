import SwiftUI
import ToolModel
import UIKit

// Small pieces shared by the shell's screens.

/// A rounded chip. Filled when selected.
struct ShellChip: View {
    let title: String
    var icon: String?
    var isOn = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        Button { Haptics.tick(); action() } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .medium)).accessibilityHidden(true) }
                Text(title).roomy(1).fixedSize(horizontal: !type.isAccessibilitySize, vertical: false)
            }
            .font(.caption100.weight(.medium)).foregroundStyle(isOn ? Theme.paper : Theme.ink)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .background(isOn ? Theme.ink : Theme.card, in: .capsule)
            .overlay { Capsule().strokeBorder(isOn ? Color.clear : Theme.line) }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Lays chips out in lines, wrapping like words.
struct ShellFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 0
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(subviews, in: proposal.width ?? .infinity)
        // An endless or missing width means "as wide as you like", so answer with the real one.
        let width = proposal.width.map { $0.isFinite ? $0 : spots.width } ?? spots.width
        return CGSize(width: width, height: spots.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spots = place(subviews, in: bounds.width)
        for (view, p) in zip(subviews, spots.points) {
            view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
    private func place(_ subviews: Subviews, in width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            var size = v.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += line + lineSpacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, widest, y + line)
    }
}

/// The small gray heading above a card.
struct ShellLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.small.weight(.semibold)).foregroundStyle(Theme.inkSoft)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Looks like a search field and opens the search when tapped.
struct SearchButton: View {
    let prompt: String
    let action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                Text(prompt)
                Spacer(minLength: 0)
            }
            .font(.bodyText).foregroundStyle(Theme.inkSoft)
            .padding(.horizontal, 16).frame(minHeight: 48)
            .background(Theme.soft, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityLabel(prompt).accessibilityAddTraits(.isSearchField).accessibilityIdentifier("search")
    }
}

/// A real search field, outlined while in use.
struct ShellSearchField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Theme.inkSoft))
                .focused(isFocused).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .foregroundStyle(Theme.ink).onSubmit(onSubmit).accessibilityIdentifier("search-field")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkSoft).frame(width: 32, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Clear")
            }
        }
        .font(.bodyText).padding(.leading, 16).padding(.trailing, 8).frame(minHeight: 48)
        .background(isFocused.wrappedValue ? Theme.card : Theme.soft, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isFocused.wrappedValue ? Theme.crimson : Color.clear, lineWidth: 1.5) }
        .animation(Motion.quick, value: isFocused.wrappedValue)
    }
}

/// The first page of a file, or an icon for kinds that have no picture.
struct ShellThumb: View {
    let file: InputFile
    var width: CGFloat = 40
    var height: CGFloat = 52
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill().frame(width: width, height: height).transition(.opacity)
            } else {
                Image(systemName: file.kind?.icon ?? "doc").font(.system(size: width * 0.42)).foregroundStyle(Theme.inkSoft)
            }
        }
        .frame(width: width, height: height)
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line) }
        .accessibilityHidden(true)
        .task(id: file) {
            let found = await Thumbnails.shared.image(for: file, page: 0, width: width)
            withAnimation(Motion.quick) { image = found }
        }
    }
}

/// A picture, a title, a line of text and one way forward. For screens with nothing to show.
struct EmptyState<Picture: View>: View {
    let title: String
    let text: String
    var button: String?
    var action: () -> Void = {}
    @ViewBuilder let picture: Picture
    var body: some View {
        VStack(spacing: 8) {
            picture.padding(.bottom, 10)
            Text(title).font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.bodyText).foregroundStyle(Theme.inkSoft)
            if let button { SecondaryButton(button) { Haptics.tap(); action() }.frame(maxWidth: 220).padding(.top, 12) }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 36).frame(maxWidth: .infinity)
    }
}

/// The system's share sheet.
struct ShellShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
