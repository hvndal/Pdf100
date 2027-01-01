import Observation
import PDFKit
import PDFTools
import SwiftUI
import ToolModel

/// What a finger does on the page.
enum CanvasTool: Equatable {
    /// Picks up and moves what was placed.
    case move
    case highlight, underline, strikethrough, pen, eraser, note
    case shape(PageMark.Shape)
    case redactBox
    case crop
    /// Taps on lines and pictures that are already there.
    case edit
}

/// Something chosen in the panel that lands where the page is tapped next.
enum Placeable: Equatable {
    case picture(Data, size: CGSize, isSignature: Bool)
    case stamp(StampDesign)
    case text(String)
    /// An empty text box that opens the keyboard.
    case typing
    case check, cross

    var hint: String {
        switch self {
        case let .picture(_, _, isSignature): isSignature ? "Tap the page to place your signature" : "Tap the page to place the picture"
        case .stamp: "Tap the page to place the stamp"
        case .text: "Tap the page to place it"
        case .typing: "Tap where the text should start"
        case .check, .cross: "Tap each box you want to mark"
        }
    }
}

/// Everything the page editor knows. The canvas draws it, the panels change it, and every change can be undone.
@MainActor @Observable final class EditorModel {
    /// Sizes are as on a page of normal size. On a huge page they are multiplied by its `unit`.
    struct TextStyle: Equatable { var size = 14.0; var isBold = false; var font = "sans"; var color = "#1B1A1C" }

    let tool: Tool
    let mode: MarkMode
    let file: InputFile
    let worker: PageWorker
    let painter = MarkPainter()
    @ObservationIgnored private(set) var document: PDFDocument?

    private(set) var history = UndoStack(EditorState())
    private(set) var pageCount = 0
    private(set) var problem: ToolError?
    /// Goes up with every visible change, so the canvas knows when to draw.
    private(set) var revision = 0

    /// Hands over what is being typed on the page. Set by the canvas.
    @ObservationIgnored var commitTyping: () -> Void = {}

    private(set) var page = 0
    func show(_ n: Int) {
        guard n != page, n >= 0, n < max(1, pageCount) else { return }
        commitTyping()
        page = n; selected = nil; itemInHand = nil
        touch()
    }
    var selected: UUID? { didSet { if selected != oldValue { touch() } } }
    private(set) var canvasTool: CanvasTool
    func use(_ t: CanvasTool) {
        guard t != canvasTool else { return }
        commitTyping()
        canvasTool = t; selected = nil; itemInHand = nil
        touch()
    }
    var armed: Placeable? { didSet { if armed != oldValue { touch() } } }
    /// The mark whose words are being typed on the page.
    var typing: UUID? { didSet { if typing != oldValue { touch() } } }
    /// The note whose words are open in a sheet.
    var openNote: UUID?
    /// The picture on the page that was tapped, waiting to be replaced or deleted.
    var itemInHand: PageItem? { didSet { if itemInHand != oldValue { touch() } } }

    var style = TextStyle()
    var penColor = "#1F4FBF"
    var penWidth = 2.5
    var markColor = "#FFD60A"
    var fillsShapes = false
    var cropRatio = "free"

    /// Lines and pictures found on each page, for editing and for VoiceOver.
    private(set) var items: [Int: [PageItem]] = [:]
    private(set) var itemProblem: String?
    private(set) var looks: [UUID: LineLook] = [:]
    private(set) var lines: [Int: [RuledLine]] = [:]
    @ObservationIgnored private var loadingItems: Set<Int> = []

    init(tool: Tool, file: InputFile) {
        self.tool = tool; self.file = file
        let mode = tool.markMode ?? .annotate
        self.mode = mode
        worker = PageWorker(file: file)
        canvasTool = switch mode { case .annotate: .highlight; case .redact: .redactBox; case .crop: .crop; case .editContent: .edit; case .sign, .stamp, .place: .move }
    }

    func load() {
        guard document == nil, problem == nil else { return }
        do {
            let doc = try PDFSource.document(file)
            document = doc; pageCount = doc.pageCount
            touch()
        } catch let e as ToolError { problem = e } catch { problem = .damaged }
    }

    // MARK: Reading

    var state: EditorState { history.value }
    var marks: [PageMark] { state.on(page) }
    var selection: PageMark? { state[selected] }
    var hasMarks: Bool { !state.marks.isEmpty }
    /// The same work can be saved again, and a job can be stopped or fail, so it counts as unsaved until the person leaves.
    var hasUnsaved: Bool { hasMarks }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    func pdfPage(_ n: Int) -> PDFPage? { document?.page(at: n) }
    func frame(_ n: Int) -> PageFrame { pdfPage(n)?.editorFrame ?? PageFrame(box: CGRect(x: 0, y: 0, width: 595, height: 842), rotation: 0) }
    func size(_ n: Int) -> CGSize { frame(n).size }
    /// How much larger things are made on the page that is shown.
    var unit: Double { MarkGeometry.unit(size(page)) }
    /// Whether this page has text that can be selected. Scans don't, so there the highlighter draws boxes.
    func hasText(_ n: Int) -> Bool { (pdfPage(n)?.numberOfCharacters ?? 0) > 0 }

    // MARK: Changing

    func touch() { revision &+= 1 }
    @discardableResult func change(_ edit: (inout EditorState) -> Void) -> Bool {
        // Works on a copy, because `edit` may look at this model while it runs.
        var next = history
        let done = next.change(edit)
        if done { history = next; touch() }
        return done
    }
    /// For sliders and color pickers, where every step in between shouldn't need its own undo.
    func amend(_ edit: (inout EditorState) -> Void) {
        var next = history
        next.amend(edit)
        history = next
        touch()
    }
    func undo() { commitTyping(); if history.undo() { afterStep() } }
    func redo() { commitTyping(); if history.redo() { afterStep() } }
    private func afterStep() {
        typing = nil
        if state[selected] == nil { selected = nil }
        Haptics.tap(); touch()
    }

    func add(_ m: PageMark, stamp: StampDesign? = nil, selects: Bool = true) {
        change { $0.put(m); if let stamp { $0.stamps[m.id] = stamp } }
        if selects { selected = m.id }
    }
    func delete(_ id: UUID) {
        if typing == id { typing = nil }
        if selected == id { selected = nil }
        change { $0.remove([id]) }
        Haptics.thud()
    }
    /// Brings one deleted thing back as a step of its own, whatever was done since.
    func restore(_ d: EditorState.Deleted) {
        commitTyping()
        if change({ $0.restore(d) }) { Haptics.tap() }
    }
    /// Takes several things away as one step.
    func take(_ ids: Set<UUID>) {
        commitTyping()
        if let s = selected, ids.contains(s) { selected = nil }
        if change({ $0.remove(ids) }) { Haptics.tap() }
    }
    func duplicate(_ id: UUID) {
        guard let m = state[id] else { return }
        let far = Double(size(m.page).width) * 0.03
        let c = MarkGeometry.kept(MarkGeometry.moved(PageMark(page: m.page, rect: m.rect, kind: m.kind, color: m.color, opacity: m.opacity, rotation: m.rotation), far, far), on: size(m.page))
        add(c, stamp: state.stamps[id])
        Haptics.tap()
    }
    func turn(_ id: UUID, by degrees: Double) {
        change { s in if var m = s[id] { m.rotation = MarkGeometry.tidy(m.rotation + degrees, within: 1); s.put(m) } }
        Haptics.tick()
    }
    func resize(_ id: UUID, by factor: Double) {
        change { s in if let m = s[id] { s.put(self.reflowed(MarkGeometry.scaled(m, by: factor))) } }
    }
    func move(_ id: UUID, _ dx: Double, _ dy: Double) {
        change { s in if let m = s[id] { s.put(MarkGeometry.kept(MarkGeometry.moved(m, dx, dy), on: self.size(m.page))) } }
    }
    /// Copies a mark to other pages and says how many got one.
    func spread(_ id: UUID, to pages: [Int]) -> Int {
        var added = 0
        change { s in added = s.spread(id, to: pages) { self.size($0) } }
        return added
    }

    // MARK: Placing

    /// Puts something on the page. `center` is where the finger was.
    func place(_ what: Placeable, at center: PageMark.Point) {
        let page = self.page, size = self.size(page), w = Double(size.width), unit = self.unit
        var mark: PageMark, design: StampDesign?
        switch what {
        case let .picture(data, picture, isSignature):
            let ratio = picture.height > 0 ? Double(picture.width / picture.height) : 2
            var width = min(w * 0.6, isSignature ? min(170 * unit, w * 0.3) : 220 * unit)
            // A tall picture shouldn't cover the page.
            if width / ratio > Double(size.height) * 0.35 { width = Double(size.height) * 0.35 * ratio }
            mark = PageMark(page: page, rect: PageMark.Rect(center: center, width: width, height: width / ratio), kind: .image(data))
        case let .stamp(d):
            design = d
            let height = 34 * unit, ratio = StampArt.aspect(d), width = min(w * 0.8, height * ratio)
            // The picture is drawn when the file is saved. Until then the mark carries none.
            mark = PageMark(page: page, rect: PageMark.Rect(center: center, width: width, height: width / ratio), kind: .image(Data()))
        case let .text(t):
            mark = text(t, at: center, page: page, room: w - 16)
            mark = MarkGeometry.moved(mark, -mark.rect.width / 2, -mark.rect.height / 2)
            // Tapped near the edge, a date moves in and stays on one line.
            mark.rect.x = min(max(8, mark.rect.x), w - 8 - mark.rect.width)
        case .typing:
            mark = text("", at: PageMark.Point(center.x, center.y - style.size * unit * TextBox.lineHeight / 2), page: page, room: w - center.x - 8)
        case .check, .cross:
            mark = PageMark(page: page, rect: PageMark.Rect(center: center, width: 14 * unit, height: 14 * unit), kind: what == .check ? .check : .cross, color: style.color)
        }
        mark = MarkGeometry.kept(mark, on: size)
        add(mark, stamp: design)
        switch what {
        case .typing: armed = nil; typing = mark.id
        // Boxes often come in rows, so these stay in hand.
        case .check, .cross: selected = nil
        default: armed = nil
        }
        Haptics.tap()
    }
    private func text(_ t: String, at p: PageMark.Point, page: Int, room: Double) -> PageMark {
        let s = style, size = s.size * unit
        let rect = TextBox.rect(t, size: size, bold: s.isBold, name: s.font, at: p, room: room)
        return PageMark(page: page, rect: rect, kind: .text(t, size: size, bold: s.isBold, font: s.font), color: s.color)
    }
    /// Gives a text box the height its words need at its width.
    func reflowed(_ m: PageMark) -> PageMark {
        guard case let .text(t, size, bold, font) = m.kind else { return m }
        var n = m
        let count = TextBox.lines(t.isEmpty ? " " : t, size: size, bold: bold, name: font, width: m.rect.width).count
        n.rect.height = Double(max(1, count)) * size * TextBox.lineHeight
        return n
    }
    /// New words or a new look for a text box, with the size in points of its page. The box grows with the words, but keeps a width that was set by hand.
    func retexted(_ m: PageMark, _ words: String? = nil, style new: TextStyle? = nil) -> PageMark {
        guard case let .text(old, size, bold, font) = m.kind else { return m }
        let s = new ?? TextStyle(size: size, isBold: bold, font: font, color: m.color), t = words ?? old
        let natural = old.components(separatedBy: "\n").map { TextBox.width($0, size: size, bold: bold, name: font) }.max() ?? 0
        let isAuto = m.rect.width >= min(natural, Double(self.size(m.page).width) - m.rect.x - 8) - 1
        var n = m
        n.color = s.color
        n.kind = .text(t, size: s.size, bold: s.isBold, font: s.font)
        if isAuto {
            n.rect = TextBox.rect(t, size: s.size, bold: s.isBold, name: s.font, at: PageMark.Point(m.rect.x, m.rect.y), room: Double(self.size(m.page).width) - m.rect.x - 8)
            return n
        }
        return reflowed(n)
    }
    /// How the selected text looks, or the next one if none is selected.
    var shownStyle: TextStyle {
        guard let m = selection, case let .text(_, size, bold, font) = m.kind else { return style }
        return TextStyle(size: size / MarkGeometry.unit(self.size(m.page)), isBold: bold, font: font, color: m.color)
    }
    /// The panel changed how text looks. Applies to the selected box and to the next one.
    func setStyle(_ new: TextStyle, isStep: Bool = true) {
        style = new
        guard let m = selection else { return }
        var inPoints = new
        inPoints.size *= MarkGeometry.unit(size(m.page))
        let look = inPoints
        let edit: (inout EditorState) -> Void = { s in
            if case .text = m.kind { s.put(self.retexted(m, style: look)) } else if m.kind == .check || m.kind == .cross { var n = m; n.color = new.color; s.put(n) }
        }
        // While words are being typed, the look belongs to the same step.
        if isStep, typing == nil { change(edit) } else { amend(edit) }
    }

    /// The words typed into a box on the page. An empty box disappears.
    func finishTyping(_ id: UUID, _ words: String) {
        if typing == id { typing = nil }
        guard let m = state[id] else { return }
        let isEmpty = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if case let .text(old, _, _, _) = m.kind {
            if isEmpty { if selected == id { selected = nil }; if old.isEmpty { amend { $0.remove([id]) } } else { change { $0.remove([id]) } }; return }
            // Placing the box and filling it is one step.
            if old.isEmpty { amend { $0.put(self.retexted(m, words)) } } else { change { $0.put(self.retexted(m, words)) } }
        } else if case let .replaceText(old, before) = m.kind {
            if words == old { if before == old { amend { $0.remove([id]) } } else { change { $0.remove([id]) } }; return }
            guard words != before else { return }
            var n = m; n.kind = .replaceText(original: old, with: words)
            let done = n
            // Tapping a line and changing it is one step, like placing a box and filling it.
            if before == old { amend { $0.put(done) } } else { change { $0.put(done) } }
        }
    }
    func setNote(_ id: UUID, _ words: String) {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var m = state[id], case let .note(old) = m.kind else { return }
        if t.isEmpty { if selected == id { selected = nil }; if old.isEmpty { amend { $0.remove([id]) } } else { change { $0.remove([id]) } }; return }
        m.kind = .note(t)
        let n = m
        if old.isEmpty { amend { $0.put(n) } } else { change { $0.put(n) } }
    }
    /// The sheet of the open note is gone, by its button or by a swipe. What was typed stays either way.
    /// A note without any words leaves the page, unless it had some before. Deleting those takes the Delete button.
    func closeNote(_ typed: String?) {
        guard let id = openNote else { return }
        openNote = nil
        guard let m = state[id], case let .note(old) = m.kind else { return }
        let words = typed ?? old
        if old.isEmpty || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { setNote(id, words) }
    }

    // MARK: Content that is already on the page

    /// Loads what the page's tool needs to know. Safe to call often.
    func prepare(_ n: Int) {
        guard document != nil, n < pageCount, !loadingItems.contains(n) else { return }
        let needsLines = (mode == .sign || mode == .stamp || mode == .place) && lines[n] == nil
        let needsItems = (mode == .editContent || ((mode == .annotate || mode == .redact) && UIAccessibility.isVoiceOverRunning)) && items[n] == nil
        guard needsLines || needsItems else { return }
        loadingItems.insert(n)
        let file = self.file, worker = self.worker, isEditing = mode == .editContent
        Task {
            if needsLines { lines[n] = await worker.ruledLines(page: n) }
            if needsItems {
                if isEditing {
                    let found = await Task.detached(priority: .userInitiated) { () -> Result<[PageItem], Error> in Result { try ContentBridge.items(file, page: n) } }.value
                    switch found {
                    case let .success(list): items[n] = list; itemProblem = nil
                    case let .failure(error): items[n] = []; itemProblem = (error as? ToolError)?.message ?? "This page couldn't be read. Repairing the file first usually fixes this."
                    }
                } else { items[n] = await worker.textLines(page: n) }
            }
            loadingItems.remove(n)
            touch()
        }
    }
    /// The change made to an item, if there is one.
    func change(of item: PageItem, page n: Int) -> PageMark? {
        state.on(n).first { m in
            switch m.kind { case .replaceText, .replaceImage: return m.rect == item.rect; default: return false }
        }
    }
    /// Opens a line for typing, or takes a picture in hand.
    func edit(_ item: PageItem) {
        guard item.text != nil else { itemInHand = item; selected = nil; Haptics.tick(); return }
        if let m = change(of: item, page: page) { selected = m.id; typing = m.id; return }
        let n = page
        Task {
            // The colors are read first, so the line doesn't flash in the wrong ones.
            let c = await worker.colors(page: n, rect: item.rect)
            guard n == page, change(of: item, page: n) == nil, let text = item.text else { return }
            let m = PageMark(page: n, rect: item.rect, kind: .replaceText(original: text, with: text), color: c?.ink ?? "#1B1A1C")
            looks[m.id] = LineLook(paper: c?.paper ?? "#FFFFFF", size: item.size, isBold: item.isBold)
            add(m)
            typing = m.id
            Haptics.tick()
        }
    }
    func deleteLine(_ id: UUID) {
        guard var m = state[id], case let .replaceText(old, _) = m.kind else { return }
        typing = nil
        m.kind = .replaceText(original: old, with: "")
        let n = m
        change { $0.put(n) }
        Haptics.thud()
    }
    /// Nil deletes the picture. The page is passed along, because another one may be on screen by the time a new picture has loaded.
    func replacePicture(_ item: PageItem, page n: Int, with data: Data?) {
        Task {
            let paper: String
            if data == nil { paper = await worker.colors(page: n, rect: item.rect.grown(3))?.paper ?? "#FFFFFF" } else { paper = "#FFFFFF" }
            let id = change(of: item, page: n)?.id ?? UUID()
            looks[id] = LineLook(paper: paper)
            if page == n, itemInHand == item { itemInHand = nil }
            change { $0.put(PageMark(page: n, rect: item.rect, kind: .replaceImage(data), id: id)) }
            if data == nil { Haptics.thud() } else { Haptics.tap() }
        }
    }

    // MARK: Redacting

    /// Marks every place where the words appear, on all pages. Returns how many were found, how many of those are new,
    /// and whether there are pages without text, where nothing can be found.
    func markAll(_ words: String) async -> (found: Int, new: Int, hasPictures: Bool) {
        let (hits, hasPictures) = await worker.find(words)
        var fresh: [PageMark] = []
        for (n, rects) in hits.sorted(by: { $0.key < $1.key }) {
            let covered = state.on(n).filter { $0.kind == .redact }.map(\.rect)
            for r in TextPick.fresh(rects, notIn: covered) {
                // A little wider than the letters, so nothing of them shows at the edges.
                guard let box = r.grown(1).clipped(to: size(n)) else { continue }
                fresh.append(PageMark(page: n, rect: box, kind: .redact, color: "#000000"))
            }
        }
        if !fresh.isEmpty {
            change { s in s.marks += fresh }
            if !fresh.contains(where: { $0.page == page }), let first = fresh.first { show(first.page) }
        }
        return (hits.values.reduce(0) { $0 + $1.count }, fresh.count, hasPictures)
    }

    // MARK: Cropping

    /// How many pages the crop preview shows on top of each other so far. Set by the canvas.
    var layered = 1
    var cropMark: PageMark? { state.marks.first { $0.kind == .crop } }
    var cropRect: PageMark.Rect {
        let s = size(page), full = PageMark.Rect(x: 0, y: 0, width: Double(s.width), height: Double(s.height))
        return cropMark?.rect.clipped(to: s) ?? full
    }
    func setCrop(_ r: PageMark.Rect) {
        change { s in
            if var m = self.cropMark { m.rect = r; m.page = self.page; s.put(m) } else { s.put(PageMark(page: self.page, rect: r, kind: .crop)) }
        }
    }
    var cropPreset: CropMath.Preset? { CropMath.presets(page: size(page)).first { $0.id == cropRatio } }
    func setCropShape(_ p: CropMath.Preset) {
        cropRatio = p.id
        if let ratio = p.ratio { setCrop(CropMath.shaped(cropRect, ratio: ratio, page: size(page))) }
        touch()
    }
    var isCropping: Bool { cropMark.map { CropMath.cuts($0.rect, page: size($0.page)) } ?? false }

    // MARK: Saving

    /// Whether the main button has something to do.
    var canRun: Bool { mode == .crop ? isCropping : state.marks.contains { !Self.isBlank($0) } }
    private static func isBlank(_ m: PageMark) -> Bool {
        switch m.kind {
        case let .text(t, _, _, _), let .note(t): t.isEmpty
        case let .replaceText(old, new): old == new
        default: false
        }
    }
    /// The marks as the tool needs them: stamps drawn, and text broken into the lines seen on screen.
    func finished() -> [PageMark] {
        commitTyping()
        return state.marks.compactMap { m -> PageMark? in
            guard !Self.isBlank(m) else { return nil }
            var n = m
            if let stamp = state.stamps[m.id] {
                guard let data = StampArt.png(stamp, size: CGSize(width: m.rect.width, height: m.rect.height)) else { return nil }
                n.kind = .image(data)
            } else if case let .text(t, size, bold, font) = m.kind {
                n.kind = .text(TextBox.lines(t, size: size, bold: bold, name: font, width: m.rect.width).joined(separator: "\n"), size: size, bold: bold, font: font)
                // Room to spare, so the same line never breaks a second time.
                if m.rotation == 0 { n.rect.width += 2 }
            }
            return n
        }
    }
}

/// The one place that talks to the content reader in PDFTools.
enum ContentBridge {
    static func items(_ file: InputFile, page: Int) throws -> [PageItem] {
        try EditableContent.items(file, page: page).enumerated().map { i, item -> PageItem in
            if case let .text(t) = item.kind { return PageItem(id: "text-\(i)", text: t, rect: item.rect, size: Double(item.fontSize), isBold: item.isBold) }
            return PageItem(id: "picture-\(i)", text: nil, rect: item.rect)
        }
    }
}
