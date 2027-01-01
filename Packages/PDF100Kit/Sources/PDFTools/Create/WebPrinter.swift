import CoreGraphics
import FormatKit
import Foundation
import ToolModel
import WebKit
#if canImport(UIKit)
import UIKit
#endif

/// Lays out web pages, documents and mails on paper with the system's web engine.
///
/// Files are laid out without the internet: their scripts don't run and every remote address is blocked.
/// Only `pdf(webAddress:)` goes online. Use one printer per document.
@MainActor
public final class WebPrinter: NSObject, WKNavigationDelegate {
    /// White space around the text, in points.
    public struct Margins: Sendable, Equatable {
        public var top, left, bottom, right: CGFloat
        public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) { self.top = top; self.left = left; self.bottom = bottom; self.right = right }
        public static let normal = Margins(top: 50, left: 50, bottom: 50, right: 50)
        public static let narrow = Margins(top: 34, left: 30, bottom: 34, right: 30)
    }

    /// The title of the page that was printed.
    public private(set) var title = ""
    /// How far the widest table was shrunk to fit the paper. 1 means not at all.
    public private(set) var smallestScale = 1.0
    /// Called for each page with its number and the total.
    public var onPage: (@Sendable (Int, Int) -> Void)?

    private enum Mode { case file, web }
    private struct Facts: Decodable { var smallest: Double; var characters: Int; var pictures: Int; var title: String }
    private struct Sheet: Decodable { var width, top: Double }

    private var webView: WKWebView?
    private var waiting: CheckedContinuation<Void, Error>?
    private var timer: Task<Void, Never>?
    private var mode = Mode.file
    private var hasLoaded = false
    /// True once the first part of the page has arrived.
    private var hasContent = false
    /// Set when a web address turns out to be a PDF already.
    private var downloadedPDF: URL?

    override public init() { super.init() }
    public convenience init(onPage: @escaping @Sendable (Int, Int) -> Void) { self.init(); self.onPage = onPage }

    // MARK: Entry points

    /// Prints a page and its files. A bundle with a fixed page size becomes one PDF page per slide.
    public func pdf(_ bundle: HTMLBundle, paper: CGSize, margins: Margins = .normal) async throws -> Data {
        try await pdf(bundle, paper: paper, margins: margins, textPoints: nil, repeatsFirstRow: false)
    }

    /// `textPoints` sets the size of the main text. `repeatsFirstRow` treats the first row of a long table as its header.
    func pdf(_ bundle: HTMLBundle, paper: CGSize, margins: Margins, textPoints: Double?, repeatsFirstRow: Bool) async throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("print-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = PageSource.document(bundle.html, flow: bundle.pageSize == nil)
        let page = try PageSource.write(html, bundle.resources, to: folder)
        defer { close() }
        if let size = bundle.pageSize, size.width > 0, size.height > 0 {
            try await open(size: CGSize(width: size.width * 4 / 3 + 40, height: size.height * 4 / 3), mode: .file)
            try await load(seconds: 120) { $0.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent()) }
            await settle(seconds: 8)
            return try await slides(size: CGSize(width: size.width, height: size.height))
        }
        try await open(size: Self.viewSize(paper, margins), mode: .file)
        try await load(seconds: 120) { $0.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent()) }
        await settle(seconds: 8)
        return try await flow(paper: paper, margins: margins, textPoints: textPoints, repeatsFirstRow: repeatsFirstRow, opensScrollAreas: true)
    }

    /// Prints a file the system can show by itself, such as an old Word document or a Pages file. iPhone and iPad only.
    public func pdf(fileAt url: URL, paper: CGSize, margins: Margins = .normal) async throws -> Data {
        try await pdf(fileAt: url, paper: paper, margins: margins, asSlides: false).data
    }

    /// With `asSlides`, each slide becomes a page if the slides can be told apart. `foundSlides` says whether they could.
    func pdf(fileAt url: URL, paper: CGSize, margins: Margins, asSlides: Bool) async throws -> (data: Data, foundSlides: Bool) {
        #if canImport(UIKit)
        defer { close() }
        try await open(size: asSlides ? CGSize(width: 1024, height: 768) : Self.viewSize(paper, margins), mode: .file)
        try await load(seconds: 120) { $0.loadFileURL(url, allowingReadAccessTo: url) }
        await settle(seconds: 8)
        if asSlides {
            let boxes = try await slideBoxes(shape: nil)
            if let first = boxes.first {
                let scale = 720 / first.width
                return (try await slices(boxes, size: CGSize(width: 720, height: first.height * scale)), true)
            }
        }
        // Word files come as sheets that have their margins already, so they fill the paper from side to side.
        let whole = Self.viewSize(paper, Margins(top: margins.top, left: 0, bottom: margins.bottom, right: 0)).width
        let sheet = try JSONDecoder().decode(Sheet.self, from: Data(try await run(PrintScript.fillPaper(width: Double(whole))).utf8))
        guard sheet.width > 0 else { return (try await flow(paper: paper, margins: margins, textPoints: nil, repeatsFirstRow: false, opensScrollAreas: false, dropsEmptyEnd: true), false) }
        let top = min(max(CGFloat(sheet.top) * paper.width, 36), 110)
        let own = Margins(top: top, left: 0, bottom: min(top, 72), right: 0)
        return (try await flow(paper: paper, margins: own, width: whole, textPoints: nil, repeatsFirstRow: false, opensScrollAreas: false, dropsEmptyEnd: true), false)
        #else
        throw FormatError(.unsupported, "This format can only be opened on iPhone and iPad.")
        #endif
    }

    /// Prints a page from the internet. This is the only thing in the app that goes online.
    public func pdf(webAddress url: URL, paper: CGSize, margins: Margins = .normal) async throws -> Data {
        defer { close() }
        try await open(size: Self.viewSize(paper, margins), mode: .web)
        do {
            try await load(seconds: 45) { $0.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 40)) }
        } catch {
            if let file = downloadedPDF { return try await download(file) }
            throw Self.explain(error, host: url.host ?? url.absoluteString)
        }
        _ = try? await run(PrintScript.loadEverything)
        // Many pages fill in their content just after loading.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await settle(seconds: 12)
        return try await flow(paper: paper, margins: margins, textPoints: nil, repeatsFirstRow: false, opensScrollAreas: true)
    }

    /// Prints a drawing on a page of exactly its size. `width` and `height` are in pixels, 96 to the inch.
    func pdf(drawing: Data, width: Double, height: Double) async throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("print-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // As a picture, a drawing can't run scripts or load anything.
        let html = "<!DOCTYPE html><html><head></head><body><img src=\"drawing.svg\" style=\"display:block;width:\(width)px;height:\(height)px\"></body></html>"
        let page = try PageSource.write(PageSource.document(html, flow: false), ["drawing.svg": drawing], to: folder)
        defer { close() }
        try await open(size: CGSize(width: width.rounded(.up), height: height.rounded(.up)), mode: .file)
        try await load(seconds: 60) { $0.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent()) }
        await settle(seconds: 8)
        let shown = try await run("String(document.images.length>0&&document.images[0].naturalWidth>0)")
        guard shown == "true" else { throw FormatError(.damaged, "The drawing has an error in it.") }
        let scale = min(0.75, 14_400 / max(width, height))
        return try await slices([CGRect(x: 0, y: 0, width: width, height: height)], size: CGSize(width: max(3, width * scale), height: max(3, height * scale)))
    }

    // MARK: Web view

    private static func viewSize(_ paper: CGSize, _ margins: Margins) -> CGSize {
        // The system prints 1.25 to 1.33 pixels per point, depending on its version. Measuring at the narrower
        // width makes sure that what fits here fits on paper too.
        #if canImport(UIKit)
        let density: CGFloat = 1.25
        #else
        let density: CGFloat = 4.0 / 3.0
        #endif
        return CGSize(width: ((paper.width - margins.left - margins.right) * density).rounded(.down), height: ((paper.height - margins.top - margins.bottom) * density).rounded(.down))
    }

    private func open(size: CGSize, mode: Mode) async throws {
        self.mode = mode
        hasLoaded = false
        hasContent = false
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = mode == .web
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.suppressesIncrementalRendering = true
        if mode == .file { configuration.userContentController.add(try await Self.offlineRules()) }
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        view.navigationDelegate = self
        view.mediaType = "print"
        #if canImport(UIKit)
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        // Out of a window, the system slows web pages down. Behind everything else, nobody sees it.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first { window.insertSubview(view, at: 0) }
        #endif
        webView = view
    }

    /// Blocks everything that would leave the phone. If the rules can't be made, nothing is printed.
    private static func offlineRules() async throws -> WKContentRuleList {
        let rules = ["^https?:", "^wss?:", "^ftp:"].map { "{\"trigger\":{\"url-filter\":\"\($0)\"},\"action\":{\"type\":\"block\"}}" }.joined(separator: ",")
        guard let store = WKContentRuleListStore.default(), let list = try await store.compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: "[\(rules)]") else {
            throw ToolError("The document couldn't be laid out", "Free up some space and try again.")
        }
        return list
    }

    private func close() {
        timer?.cancel()
        finish(.failure(CancellationError()))
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        #if canImport(UIKit)
        webView?.removeFromSuperview()
        #endif
        webView = nil
    }

    private func load(seconds: Double, _ start: (WKWebView) -> WKNavigation?) async throws {
        try Task.checkCancellation()
        guard let view = webView else { throw CancellationError() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                waiting = continuation
                timer = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    // Some websites never finish loading. What has arrived by now is the page.
                    self.finish(self.mode == .web && self.hasContent ? .success(()) : .failure(URLError(.timedOut)))
                }
                if start(view) == nil { finish(.failure(URLError(.cannotOpenFile))) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
        try Task.checkCancellation()
    }

    /// Ends the wait for the page. Only the first call counts.
    private func finish(_ result: Result<Void, Error>) {
        guard let continuation = waiting else { return }
        waiting = nil
        timer?.cancel()
        if case .success = result { hasLoaded = true }
        continuation.resume(with: result)
    }

    /// Waits for pictures and fonts, but not forever.
    private func settle(seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled {
            guard let answer = try? await run(PrintScript.isSettled) else { return }
            if answer == "yes" { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Runs one of the app's own scripts, out of reach of the page's. They all return text.
    private func run(_ script: String) async throws -> String {
        try Task.checkCancellation()
        guard let view = webView else { throw CancellationError() }
        let value: Any? = try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        guard let text = value as? String else { throw FormatError(.damaged, "The document couldn't be laid out.") }
        return text
    }

    // MARK: Pages

    /// `width` is the room for the page in pixels, if it isn't that of the view.
    private func flow(paper: CGSize, margins: Margins, width: CGFloat? = nil, textPoints: Double?, repeatsFirstRow: Bool, opensScrollAreas: Bool, dropsEmptyEnd: Bool = false) async throws -> Data {
        guard let view = webView else { throw CancellationError() }
        let script = PrintScript.prepare(width: Double(width ?? view.frame.width), textPoints: textPoints, opensScrollAreas: opensScrollAreas, repeatsFirstRow: repeatsFirstRow)
        let facts = try JSONDecoder().decode(Facts.self, from: Data(try await run(script).utf8))
        title = facts.title.trimmingCharacters(in: .whitespacesAndNewlines)
        smallestScale = facts.smallest
        guard facts.characters > 0 || facts.pictures > 0 else { throw FormatError(.damaged, "There is nothing in it to print.") }
        #if canImport(UIKit)
        return try await printed(view, paper: paper, margins: margins, dropsEmptyEnd: dropsEmptyEnd)
        #else
        return try await composed(view, paper: paper, margins: margins)
        #endif
    }

    #if canImport(UIKit)
    /// The system's own printing breaks the pages. Drawn into a PDF, text stays text.
    private func printed(_ view: WKWebView, paper: CGSize, margins: Margins, dropsEmptyEnd: Bool) async throws -> Data {
        let sheet = CGRect(origin: .zero, size: paper)
        let area = CGRect(x: margins.left, y: margins.top, width: paper.width - margins.left - margins.right, height: paper.height - margins.top - margins.bottom)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: sheet), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: area), forKey: "printableRect")
        var count = renderer.numberOfPages
        guard count > 0 else { throw FormatError(.damaged, "There is nothing in it to print.") }
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
        if dropsEmptyEnd { while count > 1, Self.isEmpty(renderer, page: count - 1, in: sheet) { count -= 1 } }
        let canvas = try PDFCanvas()
        for index in 0..<count {
            try Task.checkCancellation()
            autoreleasepool {
                canvas.page(paper) { context in
                    // Printing draws from the top left.
                    context.translateBy(x: 0, y: paper.height)
                    context.scaleBy(x: 1, y: -1)
                    UIGraphicsPushContext(context)
                    renderer.drawPage(at: index, in: sheet)
                    UIGraphicsPopContext()
                }
            }
            onPage?(index + 1, count)
            // Lets the app respond to touches between pages.
            await Task.yield()
        }
        return canvas.finish()
    }
    /// True if a page shows nothing at all.
    private static func isEmpty(_ renderer: UIPrintPageRenderer, page index: Int, in sheet: CGRect) -> Bool {
        let width = Int(sheet.width), height = Int(sheet.height)
        guard let context = PageImage.bitmap(width: width, height: height, gray: true), let data = context.data else { return false }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        renderer.drawPage(at: index, in: sheet)
        UIGraphicsPopContext()
        // Rows can be longer than the picture is wide.
        return (0..<height).allSatisfy { row in
            UnsafeRawBufferPointer(start: data + row * context.bytesPerRow, count: width).allSatisfy { $0 > 250 }
        }
    }
    #else
    /// The Mac has no page renderer for web views, so the page is cut into sheets by script.
    private func composed(_ view: WKWebView, paper: CGSize, margins: Margins) async throws -> Data {
        let width = view.frame.width
        let scale = (paper.width - margins.left - margins.right) / width
        let height = ((paper.height - margins.top - margins.bottom) / scale).rounded(.down)
        let plan = try JSONDecoder().decode([[[Double]]].self, from: Data(try await run(PrintScript.plan(height: Double(height))).utf8))
        guard !plan.isEmpty else { throw FormatError(.damaged, "There is nothing in it to print.") }
        let canvas = try PDFCanvas()
        for (index, strips) in plan.enumerated() {
            try Task.checkCancellation()
            var parts: [(page: CGPDFPage, height: CGFloat)] = []
            for strip in strips where strip.count == 2 {
                let rect = CGRect(x: 0, y: CGFloat(strip[0]), width: width, height: CGFloat(strip[1]))
                parts.append((try await slice(rect), rect.height))
            }
            canvas.page(paper) { context in
                var top = paper.height - margins.top
                for part in parts {
                    top -= part.height * scale
                    Self.draw(part.page, in: context, at: CGPoint(x: margins.left, y: top), size: CGSize(width: width, height: part.height), scale: scale)
                }
            }
            onPage?(index + 1, plan.count)
        }
        return canvas.finish()
    }
    #endif

    private func slideBoxes(shape: Double?) async throws -> [CGRect] {
        let list = try JSONDecoder().decode([[Double]].self, from: Data(try await run(PrintScript.slides(shape: shape)).utf8))
        return list.filter { $0.count == 4 && $0[2] > 0 && $0[3] > 0 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
    }

    private func slides(size: CGSize) async throws -> Data {
        let boxes = try await slideBoxes(shape: Double(size.width / size.height))
        guard !boxes.isEmpty else { throw FormatError(.damaged, "There are no slides in it.") }
        return try await slices(boxes, size: size)
    }

    /// One page of `size` for each box.
    private func slices(_ boxes: [CGRect], size: CGSize) async throws -> Data {
        let canvas = try PDFCanvas()
        for (index, box) in boxes.enumerated() {
            try Task.checkCancellation()
            // The system cuts at whole pixels, so take a little more and shift it.
            let rect = CGRect(x: box.minX.rounded(.down), y: box.minY.rounded(.down), width: (box.width + 1).rounded(.up), height: (box.height + 1).rounded(.up))
            let page = try await slice(rect)
            let scale = size.width / box.width
            canvas.page(size) { context in
                let origin = CGPoint(x: (rect.minX - box.minX) * scale, y: size.height - (rect.maxY - box.minY) * scale)
                Self.draw(page, in: context, at: origin, size: rect.size, scale: scale)
            }
            onPage?(index + 1, boxes.count)
        }
        return canvas.finish()
    }

    /// Part of the page as a PDF page, one point per pixel.
    private func slice(_ rect: CGRect) async throws -> CGPDFPage {
        guard let view = webView else { throw CancellationError() }
        let configuration = WKPDFConfiguration()
        configuration.rect = rect
        let data = try await view.pdf(configuration: configuration)
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), let page = document.page(at: 1) else {
            throw FormatError(.damaged, "The document couldn't be laid out.")
        }
        return page
    }

    private static func draw(_ page: CGPDFPage, in context: CGContext, at origin: CGPoint, size: CGSize, scale: CGFloat) {
        let box = page.getBoxRect(.mediaBox)
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        context.clip(to: CGRect(origin: .zero, size: size))
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        context.restoreGState()
    }

    // MARK: Internet

    private func download(_ url: URL) async throws -> Data {
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (data, _) = try await session.data(from: url)
            guard Data(data.prefix(1024)).range(of: Data("%PDF-".utf8)) != nil else { throw ToolError("This page couldn't be saved", "The address points to a file that isn't a web page.") }
            title = url.deletingPathExtension().lastPathComponent
            return data
        } catch { throw Self.explain(error, host: url.host ?? url.absoluteString) }
    }

    /// Puts a failed connection into words.
    static func explain(_ error: Error, host: String) -> Error {
        if error is CancellationError || error is ToolError || error is FormatError { return error }
        let problem = error as NSError
        guard problem.domain == NSURLErrorDomain else { return ToolError("The web page couldn't be opened", "Check the address and try again.") }
        switch problem.code {
        case NSURLErrorCancelled: return CancellationError()
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorNetworkConnectionLost:
            return ToolError("You're offline", "Web pages need an internet connection. Connect and try again, or pick a saved HTML file.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return ToolError("\(host) wasn't found", "Check the address for typing mistakes.")
        case NSURLErrorTimedOut:
            return ToolError("\(host) took too long to answer", "Try again in a moment.")
        case NSURLErrorAppTransportSecurityRequiresSecureConnection, NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired:
            return ToolError("There's no secure connection to \(host)", "The page can't be opened safely, so it wasn't loaded.")
        default:
            return ToolError("\(host) couldn't be opened", "Check the address and your connection, then try again.")
        }
    }

    // MARK: Navigation

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if isMain && hasLoaded { return .cancel }
        switch mode {
        case .file: return ["http", "https", "ws", "wss", "ftp"].contains(scheme) ? .cancel : .allow
        case .web: return ["http", "https", "about", "data", "blob"].contains(scheme) ? .allow : .cancel
        }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard mode == .web, navigationResponse.isForMainFrame else { return .allow }
        let response = navigationResponse.response
        let host = response.url?.host ?? "The website"
        if let answer = response as? HTTPURLResponse, answer.statusCode >= 400 {
            let missing = answer.statusCode == 404 || answer.statusCode == 410
            finish(.failure(missing ? ToolError("This page doesn't exist", "\(host) has nothing at this address. Check it for typing mistakes.")
                : ToolError("\(host) didn't show the page", "It answered with error \(answer.statusCode). The page may need you to sign in, or may be down.")))
            return .cancel
        }
        if response.mimeType?.lowercased() == "application/pdf", let url = response.url {
            downloadedPDF = url
            finish(.failure(URLError(.cancelled)))
            return .cancel
        }
        if !navigationResponse.canShowMIMEType {
            finish(.failure(ToolError("This page couldn't be saved", "The address points to a file that isn't a web page.")))
            return .cancel
        }
        return .allow
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { hasContent = true }
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(ToolError("The document is too large to lay out", "Close other apps and try again, or split the document first.")))
    }
}
