import Observation
import SwiftUI
import UIKit

/// The saved signatures as screens see them.
@MainActor @Observable final class SignatureShelf {
    static let shared = SignatureShelf(vault: .app)
    private let vault: SignatureVault
    private(set) var items: [SavedSignature] = []
    private(set) var problem: String?
    private var isLoaded = false

    init(vault: SignatureVault) { self.vault = vault }

    func load() {
        guard !isLoaded else { return }
        do { items = try vault.all(); isLoaded = true; problem = nil } catch { problem = "Your signatures can't be opened right now. Unlock your iPhone and try again." }
    }
    func signatures(_ kind: SavedSignature.Kind) -> [SavedSignature] { items.filter { $0.kind == kind } }
    /// Keeps a signature for next time. If that fails it can still be used now, and the person is told.
    func add(_ s: SavedSignature) {
        do { try vault.save(s); problem = nil } catch { problem = "This signature can be used now, but it couldn't be kept for next time. Free up some space, then draw it again." }
        withAnimation(Motion.settle) { items.insert(s, at: 0) }
    }
    /// Returns whether it is really gone.
    @discardableResult func delete(_ s: SavedSignature) -> Bool {
        do { try vault.delete(s.id) } catch { problem = "This signature couldn't be deleted. Try again."; return false }
        withAnimation(Motion.settle) { items.removeAll { $0.id == s.id } }
        return true
    }
}

/// A saved signature on white, because ink is drawn for paper.
struct SignaturePicture: View {
    let signature: SavedSignature
    var body: some View {
        if let image = UIImage(data: signature.picture) {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
        } else { Image(systemName: "signature").foregroundStyle(Theme.inkSoft) }
    }
}

/// Every saved signature with a way to delete it. Opens from the Sign screen, and can be pushed from Settings.
struct SavedSignaturesView: View {
    @State private var shelf = SignatureShelf.shared
    @State private var asking: SavedSignature?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let problem = shelf.problem { NoteBox(text: problem) }
                if shelf.items.isEmpty {
                    EmptyState(title: "No saved signatures", text: "Signatures you make while signing are kept here, on this iPhone only.") {
                        Image(systemName: "signature").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.crimson)
                            .frame(width: 84, height: 84).background(Theme.tint, in: .circle).accessibilityHidden(true)
                    }
                    .padding(.top, 60)
                } else {
                    ForEach(shelf.items) { row($0) }
                    Text("Saved on this iPhone only.").font(.small).foregroundStyle(Theme.inkSoft).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Theme.gutter).padding(.vertical, 14)
        }
        .screen()
        .navigationTitle("Your signatures").navigationBarTitleDisplayMode(.inline)
        .onAppear { shelf.load() }
        .confirmationDialog("Delete this signature?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { s in
            Button("Delete", role: .destructive) { if shelf.delete(s) { Haptics.thud() } }
            Button("Keep it", role: .cancel) {}
        } message: { _ in Text("Files you already signed don't change.") }
    }
    private func row(_ s: SavedSignature) -> some View {
        let name = s.kind == .initials ? "Initials" : "Signature"
        return HStack(spacing: 14) {
            SignaturePicture(signature: s).padding(8).frame(width: 130, height: 64)
                .background(Color.white, in: .rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1.5) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.rowTitle).foregroundStyle(Theme.ink)
                Text(s.created.formatted(date: .abbreviated, time: .omitted)).font(.caption100).foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 8)
            Button { asking = s } label: {
                Image(systemName: "trash").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(PressStyle()).accessibilityLabel("Delete \(name.lowercased())")
        }
        .accessibilityElement(children: .combine)
    }
}
