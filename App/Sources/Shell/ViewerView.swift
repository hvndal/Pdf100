import PDFKit
import PDFTools
import QuickLook
import SwiftUI
import ToolModel
import UIKit

/// Shows a file. PDFs scroll page by page with a counter; other kinds use the system's preview.
struct ViewerView: View {
    let file: InputFile
    @State private var opened: InputFile
    @State private var document: PDFDocument?
    @State private var state = Loading.loading
    @State private var page = 1
    @State private var showsCounter = false
    @State private var counterTimer: Task<Void, Never>?
    @State private var sharing = false
    @State private var holder = PDFViewHolder()
    @Environment(AppModel.self) private var app
    private enum Loading { case loading, ready, locked, damaged, missing }

    init(file: InputFile) { self.file = file; _opened = State(initialValue: file) }

    var body: some View {
        Group {
            switch state {
            case .locked: LockedFileView(file: file, onUnlock: { opened = $0 })
            case .missing: missing
            default: content.bottomBar { bottom }
            }
        }
        .screen()
        .navigationTitle(file.url.lastPathComponent).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .sheet(isPresented: $sharing) { ShellShareSheet(urls: [file.url]).presentationDetents([.medium, .large]) }
        .task(id: opened) { load() }
        .onDisappear { counterTimer?.cancel() }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading, .locked, .missing: Theme.soft
        case .damaged:
            EmptyState(title: "This file couldn't be opened", text: "It looks damaged. Repairing it first usually fixes this.", button: "Repair it", action: { app.open(.tool("repair", [file])) }) {
                MascotView(mood: .sad).frame(width: 210)
            }
            .frame(maxHeight: .infinity)
        case .ready:
            if let document {
                PDFPages(document: document, holder: holder) { n in turned(to: n) }
                    .ignoresSafeArea(edges: .horizontal)
                    .overlay(alignment: .top) { counter(document.pageCount) }
                    .accessibilityIdentifier("pdf-pages")
            } else if QLPreviewController.canPreview(file.url as NSURL) {
                SystemPreview(url: file.url)
            } else {
                EmptyState(title: "No preview for this kind of file", text: "You can still share it or open it in another app.", button: "Share", action: { sharing = true }) {
                    Image(systemName: file.kind?.icon ?? "doc").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.crimson)
                        .frame(width: 84, height: 84).background(Theme.tint, in: .circle).accessibilityHidden(true)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var missing: some View {
        EmptyState(title: "This file isn't here anymore", text: "It was moved, renamed or deleted in another app. Go back to see what is there now.", button: "Go back", action: { app.goBack() }) {
            MascotView(mood: .sad).frame(width: 210)
        }
        .frame(maxHeight: .infinity)
    }

    private func counter(_ count: Int) -> some View {
        Text("\(page) of \(count)").font(.small.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7).background(Color.black.opacity(0.65), in: .capsule)
            .padding(.top, 14)
            .opacity(showsCounter ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityLabel("Page \(page) of \(count)")
    }
    /// Shows the counter, then lets it fade after two quiet seconds.
    private func turned(to n: Int) {
        page = n
        withAnimation(Motion.quick) { showsCounter = true }
        counterTimer?.cancel()
        counterTimer = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { withAnimation(Motion.glide) { showsCounter = false } }
        }
    }

    private var bottom: some View {
        HStack(spacing: 10) {
            PrimaryButton("Tools for this file") { showTools() }.accessibilityIdentifier("tools-for-file")
            Button { Haptics.tap(); sharing = true } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.ink)
                    .frame(width: 58, height: Theme.buttonHeight).background(Theme.soft, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
            }
            .buttonStyle(PressStyle()).accessibilityLabel("Share")
        }
    }
    private func showTools() {
        // The viewer may have been opened from the file's own screen. Going back beats opening it twice.
        if case let .files(before)? = app.path.dropLast().last, before.map(\.url) == [file.url] { app.goBack() } else { app.open(.files([opened])) }
    }

    @ViewBuilder private var menu: some View {
        if state == .ready {
            Menu {
                if document != nil {
                    Button { holder.view?.findInteraction.presentFindNavigator(showingReplace: false) } label: { Label("Find in this file", systemImage: "magnifyingglass") }
                }
                if UIPrintInteractionController.canPrint(file.url), opened.password == nil {
                    Button { printFile() } label: { Label("Print", systemImage: "printer") }
                }
                Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
            } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.ink).frame(width: 44, height: 44) }
                .accessibilityLabel("More")
        }
    }
    private func printFile() {
        let c = UIPrintInteractionController.shared
        c.printingItem = file.url
        c.present(animated: true, completionHandler: nil)
    }

    private func load() {
        // A file that is gone isn't damaged, and repairing it would fail too.
        guard FileManager.default.fileExists(atPath: file.url.path) else { state = .missing; Task { await app.library.refresh() }; return }
        guard file.kind == .pdf else { state = .ready; return }
        do {
            let doc = try PDFSource.document(opened)
            document = doc
            withAnimation(Motion.quick) { state = doc.pageCount > 0 ? .ready : .damaged }
        } catch let e as ToolError where e == .locked { state = .locked } catch { state = .damaged }
    }
}

/// Lets SwiftUI reach the PDF view for its search bar.
@MainActor final class PDFViewHolder { weak var view: PDFView? }

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument
    let holder: PDFViewHolder
    let onPage: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage) }
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.backgroundColor = UIColor(Theme.soft)
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.pageBreakMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        v.document = document
        v.autoScales = true
        v.isFindInteractionEnabled = true
        holder.view = v
        context.coordinator.watch(v)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) { if v.document !== document { v.document = document } }
    static func dismantleUIView(_ v: PDFView, coordinator: Coordinator) { NotificationCenter.default.removeObserver(coordinator) }

    @MainActor final class Coordinator: NSObject {
        private let onPage: (Int) -> Void
        private weak var view: PDFView?
        init(_ onPage: @escaping (Int) -> Void) { self.onPage = onPage }
        func watch(_ v: PDFView) {
            view = v
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: v)
            Task { @MainActor [weak self] in self?.changed() }
        }
        @objc private func changed() {
            guard let view, let page = view.currentPage, let doc = view.document else { return }
            onPage(doc.index(for: page) + 1)
        }
    }
}

/// The system preview, for Word, pictures, text and other kinds it knows.
private struct SystemPreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController()
        c.dataSource = context.coordinator
        return c
    }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}
