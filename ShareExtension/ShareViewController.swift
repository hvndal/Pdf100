import CoreGraphics
import UIKit
import UniformTypeIdentifiers

/// The share menu's "PDF 100". Copies what was shared into a folder the app reads when it opens.
/// Files are copied on disk and never loaded, because extensions get very little memory.
final class ShareViewController: UIViewController {
    private static let inbox = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.pdf100.app")?.appendingPathComponent("Inbox", isDirectory: true)
    private let badge = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let heading = UILabel()
    private let detail = UILabel()
    /// The name, pages and size of the file, when there is just one.
    private let chip = UILabel()
    private let button = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        layOut()
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task { await take(providers) }
    }

    // MARK: Copying

    private func take(_ providers: [NSItemProvider]) async {
        heading.text = providers.count > 1 ? "Adding \(providers.count) files" : "Adding your file"
        var saved: [URL] = []
        for p in providers {
            if let url = await Self.save(p) { saved.append(url) }
        }
        if saved.count == 1 { chip.text = Self.facts(saved[0]); chip.isHidden = false }
        show(saved: saved.count, of: providers.count)
    }
    /// The richest file the other app offers. PDF wins, then anything that is real data.
    private static func bestType(for p: NSItemProvider) -> String? {
        let ids = p.registeredTypeIdentifiers
        if let pdf = ids.first(where: { UTType($0)?.conforms(to: .pdf) == true }) { return pdf }
        return ids.first { id in
            guard let t = UTType(id) else { return false }
            return t.conforms(to: .data) && !t.conforms(to: .url)
        }
    }
    /// The file's name, and "14 pages, 38 MB" below it. Counting pages reads only the index of a PDF, not its contents.
    private static func facts(_ url: URL) -> String {
        var facts: [String] = []
        if url.pathExtension.lowercased() == "pdf", let document = CGPDFDocument(url as CFURL), document.isUnlocked, document.numberOfPages > 0 {
            facts.append(document.numberOfPages == 1 ? "1 page" : "\(document.numberOfPages) pages")
        }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { facts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        return [url.lastPathComponent, facts.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    /// Returns the copy, or nil if it couldn't be made.
    private static func save(_ p: NSItemProvider) async -> URL? {
        guard let inbox, let id = bestType(for: p) else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<URL?, Never>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: id) { url, _ in
                // The file disappears when this block returns, so the copy happens here.
                guard let url else { done.resume(returning: nil); return }
                done.resume(returning: Self.keep(url, named: p.suggestedName, type: id, to: inbox))
            }
        }
    }
    nonisolated private static func keep(_ url: URL, named suggested: String?, type: String, to inbox: URL) -> URL? {
        let files = FileManager.default
        var name = url.lastPathComponent
        if url.pathExtension.isEmpty, let ext = UTType(type)?.preferredFilenameExtension { name += ".\(ext)" }
        // Some apps hand over a random file name and put the real one here.
        if let suggested, !suggested.isEmpty {
            let base = (suggested as NSString).pathExtension.lowercased() == (name as NSString).pathExtension.lowercased() ? (suggested as NSString).deletingPathExtension : suggested
            name = "\(base.replacingOccurrences(of: "/", with: "-")).\((name as NSString).pathExtension)"
        }
        do {
            try files.createDirectory(at: inbox, withIntermediateDirectories: true)
            // Hidden until complete, so the app never picks up half a file.
            let part = inbox.appendingPathComponent(".\(UUID().uuidString)")
            try files.copyItem(at: url, to: part)
            let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            var to = inbox.appendingPathComponent(name), n = 2
            while files.fileExists(atPath: to.path) { to = inbox.appendingPathComponent("\(base) \(n).\(ext)"); n += 1 }
            do { try files.moveItem(at: part, to: to) } catch { try? files.removeItem(at: part); return nil }
            return to
        } catch { return nil }
    }

    // MARK: Showing

    private func show(saved: Int, of total: Int) {
        spinner.stopAnimating()
        badge.isHidden = false
        let ok = saved > 0
        badge.image = UIImage(systemName: ok ? "checkmark" : "exclamationmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .bold))
        if !ok {
            heading.text = "This couldn't be added"
            detail.text = "Save it to the Files app first, then open it from PDF 100."
        } else {
            heading.text = saved == 1 ? "Your file is waiting" : "Your \(saved) files are waiting"
            detail.text = saved == total ? "Open PDF 100 to choose what to do." : "Open PDF 100 to choose what to do. \(total - saved) couldn't be added."
        }
        UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error)
        UIAccessibility.post(notification: .screenChanged, argument: heading)
        button.isHidden = false
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        badge.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.58, initialSpringVelocity: 0) { self.badge.transform = .identity }
    }
    @objc private func close() { extensionContext?.completeRequest(returningItems: nil) }

    // MARK: Look. The same colors as the app, which this target can't import.

    private static func color(_ light: UInt32, _ dark: UInt32) -> UIColor {
        func c(_ v: UInt32) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) }
    }
    private func layOut() {
        view.backgroundColor = Self.color(0xFBFAF8, 0x111012)
        let crimson = Self.color(0xC2183C, 0xE5486A)

        let name = UILabel()
        name.text = "PDF 100"
        name.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        name.textColor = crimson
        name.adjustsFontForContentSizeCategory = true

        badge.tintColor = crimson
        badge.contentMode = .center
        badge.backgroundColor = Self.color(0xFCEDF0, 0x3A1A22)
        badge.layer.cornerRadius = 42
        badge.isHidden = true
        badge.isAccessibilityElement = false
        spinner.color = crimson
        spinner.startAnimating()

        heading.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 22, weight: .semibold))
        heading.textColor = Self.color(0x1B1A1C, 0xF5F3F1)
        detail.font = .preferredFont(forTextStyle: .body)
        detail.textColor = Self.color(0x6F6C72, 0xA5A1A8)
        chip.font = .preferredFont(forTextStyle: .headline)
        chip.textColor = heading.textColor
        chip.isHidden = true
        for label in [heading, chip, detail] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }

        var look = UIButton.Configuration.filled()
        look.title = "Done"
        look.baseBackgroundColor = UIColor(red: 0xC2 / 255, green: 0x18 / 255, blue: 0x3C / 255, alpha: 1)
        look.baseForegroundColor = .white
        look.background.cornerRadius = 16
        look.cornerStyle = .fixed
        look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { old in
            var new = old
            new.font = UIFont.preferredFont(forTextStyle: .headline)
            return new
        }
        button.configuration = look
        button.isHidden = true
        button.addTarget(self, action: #selector(close), for: .touchUpInside)

        let middle = UIStackView(arrangedSubviews: [spinner, badge, heading, chip, detail])
        middle.axis = .vertical
        middle.alignment = .center
        middle.spacing = 10
        middle.setCustomSpacing(20, after: badge)
        middle.setCustomSpacing(20, after: spinner)

        for v in [name, middle, button] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            name.topAnchor.constraint(equalTo: safe.topAnchor, constant: 20),
            name.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            badge.widthAnchor.constraint(equalToConstant: 84), badge.heightAnchor.constraint(equalToConstant: 84),
            middle.centerYAnchor.constraint(equalTo: safe.centerYAnchor, constant: -30),
            middle.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 32),
            middle.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -32),
            button.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            button.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 54),
            button.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
        ])
    }
}
