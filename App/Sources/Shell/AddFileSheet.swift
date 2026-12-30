import SwiftUI
import ToolModel

/// Asks where the file is. Present it in a sheet. It closes itself, then calls `onPick` with copies kept in the app.
struct AddFileSheet: View {
    let kinds: [FileKind]
    let allowsMany: Bool
    let onPick: ([InputFile]) -> Void
    @State private var source: FileSource?
    @State private var height: CGFloat = 420
    @Environment(\.dismiss) private var dismiss

    init(kinds: [FileKind], allowsMany: Bool, onPick: @escaping ([InputFile]) -> Void) {
        self.kinds = kinds; self.allowsMany = allowsMany; self.onPick = onPick
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(allowsMany ? "Add files" : "Add a file").font(.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Card {
                    ForEach(Array(offers.enumerated()), id: \.element.source) { i, offer in
                        if i > 0 { RowDivider() }
                        Button { Haptics.tap(); source = offer.source } label: {
                            Row(icon: offer.icon, title: offer.title, detail: offer.detail, highlighted: true)
                        }
                        .buttonStyle(PressStyle(scale: 0.99))
                        .accessibilityIdentifier("source-\(offer.source.rawValue)")
                    }
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.top, 28).padding(.bottom, 16)
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { _, h in height = h } } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.paper)
        .presentationDetents([.height(height), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .fileSource($source, kinds: kinds, allowsMany: allowsMany) { files in dismiss(); onPick(files) }
        .onAppear { Haptics.tap() }
    }

    private struct Offer { let source: FileSource, icon: String, title: String, detail: String }
    private var offers: [Offer] {
        let any = kinds.isEmpty, pictures = any || kinds.contains { [FileKind.jpg, .png, .heic].contains($0) }
        var list = [Offer(source: .files, icon: "folder", title: "Choose from Files", detail: "iCloud Drive, On My iPhone and other apps")]
        if pictures { list.append(Offer(source: .photos, icon: "photo", title: "Choose from Photos", detail: "Pictures and screenshots")) }
        if any || kinds.contains(.pdf) { list.append(Offer(source: .camera, icon: "doc.viewfinder", title: "Scan with camera", detail: "Paper documents, receipts, IDs")) }
        list.append(Offer(source: .paste, icon: "doc.on.clipboard", title: "Paste", detail: "Use what you copied"))
        if any || kinds.contains(.pdf) || pictures { list.append(Offer(source: .web, icon: "link", title: "Web address", detail: "Download a file from a link")) }
        return list
    }
}
