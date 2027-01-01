import CoreText
import PDFKit
import SwiftUI
import ToolModel
import UIKit

/// The page being worked on. One finger uses the chosen tool, two fingers zoom and move the page.
struct PageCanvas: UIViewRepresentable {
    let model: EditorModel
    /// Changes whenever the canvas has something new to draw.
    let revision: Int

    func makeUIView(context: Context) -> PageCanvasView { PageCanvasView(model: model) }
    func updateUIView(_ view: PageCanvasView, context: Context) { view.refresh() }
    static func dismantleUIView(_ view: PageCanvasView, coordinator: ()) { view.stop() }
}

@MainActor final class PageCanvasView: UIView, UIGestureRecognizerDelegate, UITextViewDelegate {
    private let model: EditorModel
    private var space = PageSpace(page: .zero, view: .zero)
    private var shownPage = -1

    private let paper = UIImageView()
    /// The visible part of the page at full sharpness, on top of the softer whole page.
    private let sharp = UIImageView()
    private var sharpRect: PageMark.Rect?
    private let marks = MarksView()
    private var pageTask: Task<Void, Never>?
    private var sharpTask: Task<Void, Never>?

    private let stroke = StrokeGesture()
    private let pinch = UIPinchGestureRecognizer()
    private let turn = UIRotationGestureRecognizer()
    private let slide = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    /// What the finger is doing right now.
    private enum Action {
        case none, pan(CGPoint), move(PageMark, PageMark.Point), resize(PageMark, MarkGeometry.Corner), end(PageMark, isStart: Bool)
        case text(from: PageMark.Point), pen, shape(PageMark.Shape, PageMark.Point), box(PageMark.Point), erase(EditorState)
        case crop(CropMath.Handle?, PageMark.Rect, PageMark.Point)
    }
    private var action = Action.none
    /// A mark while it is being drawn, moved or resized. It only becomes part of the document when the finger lifts.
    private var draft: PageMark?
    private var draftCrop: PageMark.Rect?
    private var draftState: EditorState?
    private var guides: [Snapper.Guide] = []
    /// The mark two fingers are resizing and turning.
    private var held: PageMark?
    private var heldAtPinch = false
    /// Kept here, because a recognizer that ends early forgets its values while the other finger movement goes on.
    private var heldScale = 1.0
    private var heldTurn = 0.0

    private var editor: UITextView?
    private var editing: UUID?
    private var pop: (id: UUID, start: CFTimeInterval)?
    private var popLink: CADisplayLink?
    private var known: Set<UUID> = []

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        clipsToBounds = true
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(Theme.soft)
        paper.backgroundColor = .white
        paper.layer.borderWidth = 1
        paper.layer.minificationFilter = .trilinear
        sharp.isHidden = true
        marks.backgroundColor = .clear
        marks.isOpaque = false
        marks.isUserInteractionEnabled = false
        marks.contentMode = .redraw
        marks.paint = { [weak self] context in self?.paint(context) }
        for v in [paper, sharp, marks] { addSubview(v) }

        stroke.addTarget(self, action: #selector(strokeChanged))
        pinch.addTarget(self, action: #selector(pinchChanged))
        turn.addTarget(self, action: #selector(turnChanged))
        slide.addTarget(self, action: #selector(slideChanged))
        tap.addTarget(self, action: #selector(tapped))
        slide.minimumNumberOfTouches = 2
        slide.maximumNumberOfTouches = 2
        for g in [stroke, pinch, turn, slide, tap] as [UIGestureRecognizer] { g.delegate = self; addGestureRecognizer(g) }
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PageCanvasView, _: UITraitCollection) in view.colorBorder() }
        colorBorder()
        model.commitTyping = { [weak self] in self?.finishEditor() }
        NotificationCenter.default.addObserver(self, selector: #selector(voiceOverChanged), name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func stop() { pageTask?.cancel(); sharpTask?.cancel(); popLink?.invalidate(); popLink = nil }
    private func colorBorder() { paper.layer.borderColor = UIColor(Theme.line).resolvedColor(with: traitCollection).cgColor }
    @objc private func voiceOverChanged() { model.prepare(model.page) }

    // MARK: Showing the page

    /// Brings the canvas in line with the model.
    func refresh() {
        guard model.document != nil else { return }
        if shownPage != model.page { showPage() }
        let selected = model.selected
        stroke.slop = drawsFreely ? 2 : 5
        let now = Set(model.marks.map(\.id))
        // Something new that was placed, not drawn, drops in with a small bounce.
        if let selected, now.contains(selected), !known.contains(selected), let m = model.selection, bounces(m) { startPop(selected) }
        known = now
        updateEditor()
        marks.setNeedsDisplay()
        updateAccessibility()
    }
    private var drawsFreely: Bool { switch model.canvasTool { case .pen, .eraser: true; default: false } }
    private func bounces(_ m: PageMark) -> Bool { switch m.kind { case .image, .text, .check, .cross, .note: true; default: false } }

    private func showPage() {
        finishEditor()
        shownPage = model.page
        let n = shownPage, size = model.size(n)
        space = PageSpace(page: size, view: bounds.size)
        paper.image = nil
        dropSharp()
        draft = nil; draftCrop = nil; guides = []; action = .none
        known = Set(model.marks.map(\.id))
        place()
        model.prepare(n)
        pageTask?.cancel()
        let worker = model.worker, isCrop = model.mode == .crop, scale = traitCollection.displayScale
        pageTask = Task { [weak self] in
            guard let fit = self?.space.fit else { return }
            let full = PageMark.Rect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
            let first = await worker.tile(page: n, rect: full, scale: max(0.2, fit * max(2, scale)))
            guard !Task.isCancelled, let self, let first else { return }
            self.show(first)
            let count = self.model.pageCount
            guard isCrop, count > 1 else { return }
            self.model.layered = 1
            // A long file shows some of its pages soon, and the others once they are all drawn.
            for most in count > 40 ? [40, count] : [count] {
                let pages = await worker.ghost(size: size, scale: max(0.2, fit * 2), most: most)
                guard !Task.isCancelled, let pages else { return }
                self.show(pages)
                self.model.layered = most
            }
        }
    }
    private func show(_ image: CGImage) {
        let new = UIImage(cgImage: image)
        guard paper.image != nil else { paper.image = new; return }
        UIView.transition(with: paper, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.paper.image = new }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        marks.frame = bounds
        guard bounds.size != space.view, bounds.width > 1, bounds.height > 1 else { return }
        let isFirst = space.view.width < 1
        if isFirst { space = PageSpace(page: space.page, view: bounds.size) } else { space.resize(to: bounds.size) }
        place()
        if let id = editing, let m = model.state[id] { space.reveal(m.rect); place() }
        if isFirst, shownPage >= 0 { shownPage = -1; refresh() }
    }
    /// Moves everything to where the current zoom puts it.
    private func place() {
        paper.frame = space.frame
        if let sharpRect { sharp.frame = space.toView(sharpRect) }
        placeEditor()
        marks.setNeedsDisplay()
        sharpen()
    }
    private func dropSharp() { sharpTask?.cancel(); sharp.isHidden = true; sharp.image = nil; sharpRect = nil }
    /// Draws the visible part again once the fingers rest, so text and lines are crisp at any zoom.
    private func sharpen() {
        sharpTask?.cancel()
        // The ghosted pages are a picture of their own.
        guard space.zoom > 1.05, model.mode != .crop, shownPage >= 0, let part = space.visible else {
            if space.zoom <= 1.05 { sharp.isHidden = true; sharpRect = nil; sharp.image = nil }
            return
        }
        let n = shownPage, scale = space.scale * traitCollection.displayScale, worker = model.worker
        sharpTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let image = await worker.tile(page: n, rect: part, scale: scale)
            guard !Task.isCancelled, let self, let image, self.shownPage == n else { return }
            self.sharp.image = UIImage(cgImage: image)
            self.sharpRect = part
            self.sharp.frame = self.space.toView(part)
            self.sharp.isHidden = false
        }
    }

    // MARK: Drawing

    private func paint(_ c: CGContext) {
        guard shownPage >= 0 else { return }
        let f = space.frame
        c.saveGState()
        c.clip(to: f)
        c.saveGState()
        c.translateBy(x: f.minX, y: f.minY)
        c.scaleBy(x: space.scale, y: space.scale)
        let state = draftState ?? model.state
        var shown = state.on(shownPage)
        if let draft { if let i = shown.firstIndex(where: { $0.id == draft.id }) { shown[i] = draft } else { shown.append(draft) } }
        for m in shown where m.id != editing {
            if case .box = action, m.id == draft?.id { outline(m.rect, c); continue }
            c.saveGState()
            if let pop, pop.id == m.id { bounce(m, since: pop.start, c) }
            model.painter.draw(m, stamp: state.stamps[m.id], look: model.looks[m.id], in: c)
            c.restoreGState()
        }
        c.restoreGState()
        if model.mode == .crop { paintCrop(c) }
        if model.mode == .editContent { paintItems(c) }
        c.restoreGState()
        paintGuides(c)
        if model.mode != .crop, let m = draft ?? model.selection, m.page == shownPage, state[m.id] != nil { paintSelection(m, c) }
    }
    /// A box to redact while it is being drawn. It fills black when the finger lifts.
    private func outline(_ r: PageMark.Rect, _ c: CGContext) {
        c.setFillColor(gray: 0, alpha: 0.25); c.fill(r.cg)
        c.setStrokeColor(UIColor(Theme.crimsonFill).cgColor); c.setLineWidth(1.5 / space.scale); c.stroke(r.cg)
    }
    private func paintSelection(_ m: PageMark, _ c: CGContext) {
        let crimson = UIColor(Theme.crimsonFill)
        if MarkGeometry.isLine(m) { let h = handles(m); knob(h.start, c); knob(h.end, c); return }
        // While typing, the frame goes around the words on screen, which lie level. The mark itself only grows when typing ends.
        let typed = editing == m.id ? editor?.frame : nil
        let box = (typed ?? space.toView(m.rect)).insetBy(dx: -4, dy: -4), middle = CGPoint(x: box.midX, y: box.midY)
        c.saveGState()
        if typed == nil { c.translateBy(x: middle.x, y: middle.y); c.rotate(by: CGFloat(m.rotation) * .pi / 180); c.translateBy(x: -middle.x, y: -middle.y) }
        let path = UIBezierPath(roundedRect: box, cornerRadius: min(8, box.height / 3))
        // Multiplied, so the ink inside stays as dark as it will be in the file.
        if m.kind != .redact, editing != m.id { UIColor(red: 0xFC / 255, green: 0xED / 255, blue: 0xF0 / 255, alpha: 0.35).setFill(); path.fill(with: .multiply, alpha: 1) }
        crimson.setStroke()
        path.lineWidth = 1.5
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
        if editing != m.id, isResizable(m) { knob(CGPoint(x: box.minX, y: box.minY), c); knob(CGPoint(x: box.maxX, y: box.maxY), c) }
        c.restoreGState()
    }
    /// Where the two handles of a line are. The one of an arrow's tip sits a little further out, so the tip stays in sight.
    private func handles(_ m: PageMark) -> (start: CGPoint, end: CGPoint) {
        let e = MarkGeometry.ends(m), a = space.toView(e.start)
        var b = space.toView(e.end)
        if case .shape(.arrow, _, _) = m.kind { let t = CGFloat(m.rotation) * .pi / 180; b.x += 14 * cos(t); b.y += 14 * sin(t) }
        return (a, b)
    }
    private func knob(_ p: CGPoint, _ c: CGContext) {
        let r = CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)
        c.setFillColor(gray: 1, alpha: 1); c.fillEllipse(in: r)
        c.setStrokeColor(UIColor(Theme.crimsonFill).cgColor); c.setLineWidth(2); c.strokeEllipse(in: r)
    }
    private func isResizable(_ m: PageMark) -> Bool {
        switch m.kind { case .highlight, .underline, .strikethrough, .note, .replaceText, .replaceImage, .crop: false; default: true }
    }
    private func paintGuides(_ c: CGContext) {
        guard !guides.isEmpty else { return }
        c.saveGState()
        c.setStrokeColor(UIColor(Theme.crimsonFill).cgColor)
        for g in guides {
            c.setLineWidth(g.kind == .ruled ? 2 : 1)
            c.setLineDash(phase: 0, lengths: g.kind == .ruled ? [] : [5, 4])
            let a: CGPoint, b: CGPoint
            if g.kind == .vertical { a = space.toView(PageMark.Point(g.at, g.from)); b = space.toView(PageMark.Point(g.at, g.to)) } else { a = space.toView(PageMark.Point(g.from, g.at)); b = space.toView(PageMark.Point(g.to, g.at)) }
            c.beginPath(); c.move(to: a); c.addLine(to: b); c.strokePath()
        }
        c.restoreGState()
    }
    private func paintItems(_ c: CGContext) {
        guard let items = model.items[shownPage] else { return }
        c.saveGState()
        for item in items where model.change(of: item, page: shownPage) == nil {
            let isHeld = item == model.itemInHand
            c.setStrokeColor(isHeld ? UIColor(Theme.crimsonFill).cgColor : UIColor(white: 0.45, alpha: 0.45).cgColor)
            c.setLineWidth(isHeld ? 2 : 0.75)
            c.setLineDash(phase: 0, lengths: isHeld ? [] : [2, 2])
            c.stroke(space.toView(item.rect).insetBy(dx: -1.5, dy: -1.5))
        }
        c.restoreGState()
    }
    private func paintCrop(_ c: CGContext) {
        let r = space.toView(draftCrop ?? model.cropRect)
        c.saveGState()
        c.setFillColor(UIColor(red: 0x1B / 255, green: 0x1A / 255, blue: 0x1C / 255, alpha: 0.5).cgColor)
        c.addRect(space.frame); c.addRect(r)
        c.fillPath(using: .evenOdd)
        if draftCrop != nil {
            // Thirds help to center what matters.
            c.setStrokeColor(gray: 0.4, alpha: 0.5); c.setLineWidth(0.5)
            for t in [CGFloat(1) / 3, CGFloat(2) / 3] {
                c.beginPath()
                c.move(to: CGPoint(x: r.minX + r.width * t, y: r.minY)); c.addLine(to: CGPoint(x: r.minX + r.width * t, y: r.maxY))
                c.move(to: CGPoint(x: r.minX, y: r.minY + r.height * t)); c.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * t))
                c.strokePath()
            }
        }
        let crimson = UIColor(Theme.crimsonFill).cgColor
        c.setStrokeColor(crimson); c.setLineWidth(1.5); c.stroke(r)
        // Thick marks at the corners and sides show where to pull.
        c.setLineWidth(4); c.setLineCap(.round); c.setLineJoin(.round)
        let l = min(22, r.width / 4, r.height / 4)
        for (x, sx) in [(r.minX, CGFloat(1)), (r.maxX, CGFloat(-1))] { for (y, sy) in [(r.minY, CGFloat(1)), (r.maxY, CGFloat(-1))] {
            let ix = x + sx * 2, iy = y + sy * 2
            c.beginPath(); c.move(to: CGPoint(x: ix + sx * l, y: iy)); c.addLine(to: CGPoint(x: ix, y: iy)); c.addLine(to: CGPoint(x: ix, y: iy + sy * l)); c.strokePath()
        } }
        for y in [r.minY + 2, r.maxY - 2] { c.beginPath(); c.move(to: CGPoint(x: r.midX - l / 2, y: y)); c.addLine(to: CGPoint(x: r.midX + l / 2, y: y)); c.strokePath() }
        for x in [r.minX + 2, r.maxX - 2] { c.beginPath(); c.move(to: CGPoint(x: x, y: r.midY - l / 2)); c.addLine(to: CGPoint(x: x, y: r.midY + l / 2)); c.strokePath() }
        c.restoreGState()
    }

    // MARK: The small bounce

    private func startPop(_ id: UUID) {
        guard !UIAccessibility.isReduceMotionEnabled, window != nil else { return }
        pop = (id, CACurrentMediaTime())
        popLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(popTick))
        link.add(to: .main, forMode: .common)
        popLink = link
    }
    @objc private func popTick() {
        if let pop, CACurrentMediaTime() - pop.start < 0.45 { marks.setNeedsDisplay(); return }
        pop = nil; popLink?.invalidate(); popLink = nil
        marks.setNeedsDisplay()
    }
    private func bounce(_ m: PageMark, since start: CFTimeInterval, _ c: CGContext) {
        let t = CACurrentMediaTime() - start
        // Lands from slightly above its size and settles.
        let s = CGFloat(1 + 0.22 * exp(-t * 9) * cos(t * 16)), p = m.rect.center.cg
        c.translateBy(x: p.x, y: p.y); c.scaleBy(x: s, y: s); c.translateBy(x: -p.x, y: -p.y)
    }

    // MARK: One finger

    private var reach: Double { space.toPage(length: 16) }

    @objc private func strokeChanged() {
        switch stroke.state {
        case .began: begin(); follow()
        case .changed: follow()
        case .ended: follow(); finish()
        case .cancelled, .failed: abandon()
        default: break
        }
    }
    private func begin() {
        finishEditor()
        let start = stroke.start, p = space.toPage(start)
        if model.mode == .crop {
            let r = model.cropRect, h = CropMath.handle(at: p, of: r, reach: space.toPage(length: 28))
            action = h != nil || r.contains(p) ? .crop(h, r, p) : .pan(.zero)
            if h != nil { Haptics.tap() }
            return
        }
        // A pen always writes, also right next to a line that is selected.
        if model.canvasTool != .pen, let m = model.selection, let grabbed = grab(m, at: start) { action = grabbed; return }
        switch model.canvasTool {
        case .highlight, .underline, .strikethrough: action = .text(from: p)
        case .pen: action = .pen
        case let .shape(s): action = .shape(s, p)
        case .redactBox: action = .box(p)
        case .eraser: action = .erase(model.state)
        case .move, .note, .edit, .crop:
            if model.canvasTool != .edit, let m = topMark(at: p) {
                action = .move(m, p)
                Haptics.tap()
            } else { action = .pan(.zero) }
        }
    }
    private func grab(_ m: PageMark, at v: CGPoint) -> Action? {
        guard m.page == shownPage else { return nil }
        func close(_ p: CGPoint) -> Bool { hypot(p.x - v.x, p.y - v.y) <= 26 }
        if MarkGeometry.isLine(m) {
            let h = handles(m)
            if close(h.end) { return .end(m, isStart: false) }
            if close(h.start) { return .end(m, isStart: true) }
        } else if isResizable(m) {
            let box = PageMark.Rect(center: m.rect.center, width: m.rect.width + space.toPage(length: 8), height: m.rect.height + space.toPage(length: 8))
            // The far corner first: on a tiny mark both are under the finger, and pulling outward is what people expect.
            if close(space.toView(MarkGeometry.corner(.bottomRight, of: box, rotation: m.rotation))) { return .resize(m, .bottomRight) }
            if close(space.toView(MarkGeometry.corner(.topLeft, of: box, rotation: m.rotation))) { return .resize(m, .topLeft) }
        }
        let p = space.toPage(v)
        guard canMove(m), MarkGeometry.hits(m, p, reach: reach) || MarkGeometry.bounds(m).contains(p) else { return nil }
        return .move(m, p)
    }
    private func canMove(_ m: PageMark) -> Bool { switch m.kind { case .highlight, .underline, .strikethrough, .replaceText, .replaceImage, .crop: false; default: true } }
    private func topMark(at p: PageMark.Point) -> PageMark? { model.marks.last { $0.kind != .crop && MarkGeometry.hits($0, p, reach: reach) } }

    private func follow() {
        let v = stroke.latest, p = space.toPage(v)
        switch action {
        case .none: return
        case let .pan(last):
            let total = CGPoint(x: v.x - stroke.start.x, y: v.y - stroke.start.y)
            space.pan(by: CGPoint(x: total.x - last.x, y: total.y - last.y))
            action = .pan(total)
            place()
            return
        case let .move(m, from):
            let moved = MarkGeometry.moved(m, p.x - from.x, p.y - from.y)
            let others = model.marks.filter { $0.id != m.id && canMove($0) }.map { MarkGeometry.bounds($0) }
            let s = Snapper(page: space.page, others: others, lines: model.lines[shownPage] ?? []).snap(MarkGeometry.bounds(moved), reach: space.toPage(length: 7))
            if !s.guides.isEmpty, s.guides != guides { Haptics.tick() }
            guides = s.guides
            draft = MarkGeometry.kept(MarkGeometry.moved(moved, s.dx, s.dy), on: space.page)
        case let .resize(m, corner):
            if case .text = m.kind {
                // Pulling a text box makes it wider or narrower. The words flow again.
                let r = MarkGeometry.resized(m.rect, rotation: m.rotation, corner: corner, to: p, keepsShape: false, minimum: 24)
                var n = m
                n.rect = PageMark.Rect(x: r.x, y: m.rect.y, width: r.width, height: m.rect.height)
                draft = model.reflowed(n)
            } else {
                let keeps: Bool = switch m.kind { case .shape, .redact, .ink: false; default: true }
                draft = MarkGeometry.fitted(m, to: MarkGeometry.resized(m.rect, rotation: m.rotation, corner: corner, to: p, keepsShape: keeps, minimum: 8))
            }
        case let .end(m, isStart):
            // The end moves as far as the finger does. It doesn't jump to it, because the handle can be picked up beside its middle.
            let from = space.toPage(stroke.start), e = MarkGeometry.ends(m), old = isStart ? e.start : e.end
            let to = PageMark.Point(old.x + p.x - from.x, old.y + p.y - from.y)
            let l = isStart ? straight(from: e.end, to: to, flips: true) : straight(from: e.start, to: to, flips: false)
            var n = m; n.rect = l.rect; n.rotation = l.rotation; draft = n
        case let .text(from): draft = textMark(from: from, to: p)
        case .pen:
            let points = InkBrush.smooth(stroke.samples.map { space.toPage($0.point) }, step: max(0.4, space.toPage(length: 1.5)))
            draft = inkMark(points)
        case let .shape(s, from): draft = shapeMark(s, from: from, to: p)
        case let .box(from):
            guard let r = PageMark.Rect(from, p).clipped(to: space.page) else { draft = nil; break }
            draft = PageMark(page: shownPage, rect: r, kind: .redact, color: "#000000", id: draft?.id ?? UUID())
        case .erase:
            var s = draftState ?? model.state
            let before = s.marks.count
            s.erase(at: p, page: shownPage, reach: space.toPage(length: 10))
            if s.marks.count != before { Haptics.tick() }
            draftState = s
        case let .crop(handle, r, from):
            let d = PageMark.Point(p.x - from.x, p.y - from.y)
            draftCrop = handle.map { CropMath.dragged(r, $0, by: d, page: space.page, ratio: model.cropPreset?.ratio) } ?? CropMath.moved(r, by: d, page: space.page)
        }
        marks.setNeedsDisplay()
    }
    private func finish() {
        let done = action, m = draft
        clearDraft()
        switch done {
        case .none, .pan: break
        case .move, .resize, .end:
            if let m { model.change { $0.put(m) }; if canMove(m) { model.selected = m.id } }
        case .text, .pen: if let m { model.add(m, selects: false) }
        case .shape:
            if let m, MarkGeometry.isLine(m) ? m.rect.width > 4 : m.rect.width > 4 && m.rect.height > 4 { model.add(m); Haptics.tap() }
        case .box:
            // A box this small was a slip of the finger.
            if let m, m.rect.width > 3, m.rect.height > 3 { model.add(m); Haptics.thud() }
        case .erase: if let s = lastErased { model.change { $0 = s } }
        case .crop: if let r = lastCrop { model.setCrop(r); Haptics.tick() }
        }
        lastErased = nil; lastCrop = nil
        marks.setNeedsDisplay()
        updateAccessibility()
    }
    private var lastErased: EditorState?
    private var lastCrop: PageMark.Rect?
    private func clearDraft() { lastErased = draftState; lastCrop = draftCrop; draft = nil; draftState = nil; draftCrop = nil; guides = []; action = .none }
    private func abandon() { clearDraft(); lastErased = nil; lastCrop = nil; marks.setNeedsDisplay() }

    /// A line that snaps to level, upright and 45 degrees when it is close.
    private func straight(from a: PageMark.Point, to b: PageMark.Point, flips: Bool) -> (rect: PageMark.Rect, rotation: Double) {
        let angle = atan2(b.y - a.y, b.x - a.x), step = Double.pi / 4, near = (angle / step).rounded() * step, length = hypot(b.x - a.x, b.y - a.y)
        let end = abs(angle - near) < 0.06 ? PageMark.Point(a.x + cos(near) * length, a.y + sin(near) * length) : b
        return flips ? MarkGeometry.line(from: end, to: a) : MarkGeometry.line(from: a, to: end)
    }
    private func shapeMark(_ s: PageMark.Shape, from a: PageMark.Point, to b: PageMark.Point) -> PageMark? {
        let id = draft?.id ?? UUID(), kind = PageMark.Kind.shape(s, lineWidth: model.penWidth * model.unit, filled: model.fillsShapes && (s == .rectangle || s == .ellipse))
        if s == .line || s == .arrow { let l = straight(from: a, to: b, flips: false); return PageMark(page: shownPage, rect: l.rect, kind: kind, color: model.penColor, rotation: l.rotation, id: id) }
        guard let r = PageMark.Rect(a, b).clipped(to: space.page) else { return nil }
        return PageMark(page: shownPage, rect: r, kind: kind, color: model.penColor, id: id)
    }
    private func inkMark(_ points: [PageMark.Point]) -> PageMark? {
        guard let box = PageMark.Rect(around: points) else { return nil }
        return PageMark(page: shownPage, rect: box, kind: .ink([PageMark.Stroke(points: points, width: model.penWidth * model.unit)]), color: model.penColor, id: draft?.id ?? UUID())
    }
    private func textMark(from a: PageMark.Point, to b: PageMark.Point) -> PageMark? {
        guard model.hasText(shownPage) else {
            // A scan has no text to hold on to, so the marker covers what the finger covers.
            guard let r = PageMark.Rect(a, b).clipped(to: space.page), r.width > 2 else { return nil }
            return markup([r.height < 10 * model.unit ? PageMark.Rect(center: r.center, width: r.width, height: 12 * model.unit) : r])
        }
        guard let page = model.pdfPage(shownPage) else { return nil }
        let frame = page.editorFrame
        guard let selection = page.selection(from: frame.user(a), to: frame.user(b)) else { return draft }
        return markup(selection.selectionsByLine().map { frame.display($0.bounds(for: page)) }) ?? draft
    }
    private func markup(_ rects: [PageMark.Rect]) -> PageMark? {
        let lines = TextPick.lines(rects)
        guard let first = lines.first else { return nil }
        let box = lines.dropFirst().reduce(first) { $0.joined($1) }
        let kind: PageMark.Kind, color: String, opacity: Double
        switch model.canvasTool {
        case .underline: kind = .underline(lines); color = model.penColor; opacity = 1
        case .strikethrough: kind = .strikethrough(lines); color = model.penColor; opacity = 1
        default: kind = .highlight(lines); color = model.markColor; opacity = 0.45
        }
        return PageMark(page: shownPage, rect: box, kind: kind, color: color, opacity: opacity, id: draft?.id ?? UUID())
    }

    // MARK: Taps

    @objc private func tapped() {
        let v = tap.location(in: self), p = space.toPage(v)
        if editing != nil { finishEditor(); return }
        guard model.mode != .crop else { return }
        let onPage = p.x >= 0 && p.y >= 0 && p.x <= Double(space.page.width) && p.y <= Double(space.page.height)
        if model.canvasTool == .eraser {
            model.change { $0.erase(at: p, page: self.shownPage, reach: self.space.toPage(length: 12)) }
            return
        }
        if model.canvasTool == .edit { tapContent(p); return }
        // A tap with the pen is a dot, as on the letter i. It must not pick up the stem instead.
        if model.canvasTool == .pen, model.armed == nil {
            model.selected = nil
            if onPage, let dot = inkMark([p]) { model.add(dot, selects: false) }
            return
        }
        // Check marks are placed one after another, so close ones must not get in the way.
        let places = model.armed.map { $0 == .check || $0 == .cross } ?? false
        if !places, let m = topMark(at: p) { tapMark(m); return }
        guard onPage else { model.selected = nil; return }
        if let what = model.armed { model.place(what, at: p); return }
        switch model.canvasTool {
        case .note: addNote(at: p)
        case .highlight, .underline, .strikethrough: if model.selected != nil { model.selected = nil } else { markWord(at: p) }
        default: model.selected = nil
        }
    }
    private func tapMark(_ m: PageMark) {
        if case .note = m.kind { model.selected = m.id; model.openNote = m.id; return }
        if model.selected == m.id, case .text = m.kind { model.typing = m.id; return }
        model.selected = m.id
        Haptics.tick()
    }
    private func tapContent(_ p: PageMark.Point) {
        let hits = (model.items[shownPage] ?? []).filter { $0.rect.grown(reach / 2).contains(p) }
        // Text lies on top of background pictures, and a small thing on top of a big one.
        let best = hits.min { a, b in
            if (a.text == nil) != (b.text == nil) { return a.text != nil }
            return a.rect.width * a.rect.height < b.rect.width * b.rect.height
        }
        if let best { model.edit(best) } else { model.selected = nil; model.itemInHand = nil }
    }
    private func addNote(at p: PageMark.Point) {
        let m = PageMark(page: shownPage, rect: PageMark.Rect(center: p, width: 24 * model.unit, height: 24 * model.unit), kind: .note(""), color: "#FFD60A")
        model.add(MarkGeometry.kept(m, on: space.page, inset: 24 * model.unit))
        model.openNote = m.id
        Haptics.tap()
    }
    private func markWord(at p: PageMark.Point) {
        guard let page = model.pdfPage(shownPage) else { return }
        let frame = page.editorFrame
        guard let word = page.selectionForWord(at: frame.user(p)), let m = markup([frame.display(word.bounds(for: page))]), m.rect.grown(reach).contains(p) else { return }
        model.add(m, selects: false)
        Haptics.tick()
    }

    // MARK: Two fingers

    private func canHold(_ m: PageMark) -> Bool { isResizable(m) && m.kind != .redact && m.page == shownPage }
    /// Two fingers on the selected mark change the mark. Anywhere else they zoom the page.
    private func takeHold(_ g: UIGestureRecognizer) {
        guard held == nil, !heldAtPinch else { return }
        heldAtPinch = true
        heldScale = 1; heldTurn = 0
        abandon()
        guard model.mode != .crop, editing == nil, let m = model.selection, canHold(m) else { return }
        if MarkGeometry.bounds(m).grown(space.toPage(length: 40)).contains(space.toPage(g.location(in: self))) { held = m; draft = m }
    }
    private func letGo() {
        // Three recognizers follow the same fingers. The last one to end finishes the job.
        let busy = [pinch, turn, slide].contains { $0.state == .began || $0.state == .changed }
        guard !busy else { return }
        if held != nil, let m = draft { let done = model.reflowed(m); draft = nil; model.change { $0.put(done) } }
        held = nil; heldAtPinch = false; draft = nil
        marks.setNeedsDisplay()
    }
    private func twist() {
        guard let held else { return }
        var m = MarkGeometry.scaled(held, by: heldScale)
        let rotation = MarkGeometry.tidy(held.rotation + heldTurn * 180 / .pi)
        if rotation.truncatingRemainder(dividingBy: 90) == 0, let old = draft?.rotation, old != rotation { Haptics.tick() }
        m.rotation = rotation
        draft = m
        marks.setNeedsDisplay()
    }
    @objc private func pinchChanged() {
        switch pinch.state {
        case .began: takeHold(pinch)
        case .changed:
            if held != nil { heldScale = Double(pinch.scale); twist() } else { space.magnify(by: pinch.scale, around: pinch.location(in: self)); pinch.scale = 1; place() }
        case .ended, .cancelled, .failed: letGo()
        default: break
        }
    }
    @objc private func turnChanged() {
        switch turn.state {
        case .began: takeHold(turn)
        case .changed: heldTurn = Double(turn.rotation); twist()
        case .ended, .cancelled, .failed: letGo()
        default: break
        }
    }
    @objc private func slideChanged() {
        switch slide.state {
        case .began: takeHold(slide)
        case .changed:
            if held == nil { space.pan(by: slide.translation(in: self)); slide.setTranslation(.zero, in: self); place() }
        case .ended, .cancelled, .failed: letGo()
        default: break
        }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let two: [UIGestureRecognizer] = [pinch, turn, slide]
        return two.contains(g) && two.contains(other)
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Touches inside the text being typed belong to the text.
        if let editor, let view = touch.view, view.isDescendant(of: editor) { return false }
        return true
    }

    // MARK: Typing on the page

    private func updateEditor() {
        guard let id = model.typing, let m = model.state[id], m.page == shownPage else { if editing != nil { finishEditor() }; return }
        if editing == id { styleEditor(m); placeEditor(); return }
        finishEditor()
        let words: String
        switch m.kind {
        case let .text(t, _, _, _): words = t
        case let .replaceText(_, new): words = new
        default: model.typing = nil; return
        }
        let v = UITextView()
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.isScrollEnabled = false
        v.clipsToBounds = false
        v.tintColor = UIColor(Theme.crimsonFill)
        v.keyboardAppearance = .default
        v.text = words
        v.delegate = self
        v.accessibilityLabel = "Text on the page"
        v.accessibilityIdentifier = "page-text"
        editing = id
        editor = v
        styleEditor(m)
        addSubview(v)
        placeEditor()
        v.becomeFirstResponder()
        if case .replaceText = m.kind { v.selectedRange = NSRange(location: (words as NSString).length, length: 0) }
        space.reveal(m.rect); place()
    }
    private func styleEditor(_ m: PageMark) {
        guard let v = editor else { return }
        let size: Double, bold: Bool, name: String
        switch m.kind {
        case let .text(_, s, b, f): size = s; bold = b; name = f
        default:
            let look = model.looks[m.id]
            size = look?.size ?? m.rect.height / 1.15; bold = look?.isBold ?? false; name = "sans"
            v.backgroundColor = UIColor(cgColor: CGColor.hex(look?.paper ?? "#FFFFFF"))
            v.returnKeyType = .done
        }
        if case .text = m.kind { v.backgroundColor = .clear }
        let shown = CGFloat(size) * space.scale, core = TextBox.font(size, bold: bold, name: name)
        let font = UIFont(name: CTFontCopyPostScriptName(core) as String, size: shown) ?? UIFont.systemFont(ofSize: shown, weight: bold ? .bold : .regular)
        if v.font != font { v.font = font }
        v.textColor = UIColor(cgColor: CGColor.hex(m.color))
    }
    private func placeEditor() {
        guard let v = editor, let id = editing, let m = model.state[id] else { return }
        styleEditor(m)
        let box = space.toView(m.rect)
        if case .text = m.kind {
            let room = max(40, space.frame.maxX - box.minX - 8 * space.scale)
            let natural = v.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude))
            let isNew: Bool = if case let .text(t, _, _, _) = m.kind { t.isEmpty } else { false }
            let width = isNew ? min(room, max(natural.width + 6, 40)) : max(box.width, min(room, natural.width + 6))
            v.frame = CGRect(x: box.minX, y: box.minY, width: width, height: max(box.height, v.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
        } else {
            let natural = v.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: box.height))
            v.frame = CGRect(x: box.minX, y: box.midY - natural.height / 2, width: max(box.width, natural.width + 8), height: natural.height)
        }
    }
    private func finishEditor() {
        guard let v = editor, let id = editing else { return }
        editor = nil; editing = nil
        v.delegate = nil
        let words = v.text ?? ""
        v.resignFirstResponder()
        v.removeFromSuperview()
        model.finishTyping(id, words)
        marks.setNeedsDisplay()
    }
    func textViewDidChange(_ textView: UITextView) { placeEditor(); marks.setNeedsDisplay() }
    func textViewDidEndEditing(_ textView: UITextView) { if textView === editor { finishEditor() } }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard let id = editing, let m = model.state[id], case .replaceText = m.kind, text.contains("\n") else { return true }
        // One line stays one line. Return means done.
        finishEditor()
        return false
    }

    // MARK: VoiceOver

    private var spots: [PageSpot] = []
    private var pageSpot: PageSpot?
    override var accessibilityElements: [Any]? {
        get {
            var list: [Any] = []
            if let editor { list.append(editor) }
            if let pageSpot { list.append(pageSpot) }
            for s in spots { list.append(s) }
            return list
        }
        set {}
    }
    private func spot(_ rect: PageMark.Rect, _ label: String, id: String) -> PageSpot {
        let s = PageSpot(accessibilityContainer: self)
        s.box = { [weak self] in
            guard let self else { return .zero }
            return UIAccessibility.convertToScreenCoordinates(self.space.toView(rect), in: self)
        }
        s.accessibilityLabel = label
        s.accessibilityIdentifier = id
        s.accessibilityTraits = .button
        return s
    }
    private func act(_ name: String, _ body: @escaping () -> Void) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: name) { _ in body(); return true }
    }
    private func updateAccessibility() {
        guard shownPage >= 0 else { return }
        let size = space.page, full = PageMark.Rect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        let page = spot(full, "Page \(shownPage + 1) of \(max(1, model.pageCount))", id: "page-canvas")
        page.accessibilityTraits = .none
        page.accessibilityValue = EditorWords.pageHasMarks(model.marks.count)
        page.accessibilityHint = model.armed?.hint
        var actions: [UIAccessibilityCustomAction] = []
        if let what = model.armed {
            actions.append(act("Place in the middle") { [weak self] in self?.placeAtRest(what) })
            if let line = model.lines[shownPage]?.last, case .picture(_, _, true) = what { actions.append(act("Place on the last line") { [weak self] in self?.model.place(what, at: PageMark.Point(line.x + line.length / 2, line.y - 20)) }) }
        }
        if model.canvasTool == .redactBox { actions.append(act("Add a box in the middle") { [weak self] in self?.addBox() }) }
        if model.canvasTool == .note { actions.append(act("Add a note in the middle") { [weak self] in self?.addNote(at: full.center) }) }
        actions.append(act("Zoom in") { [weak self] in self?.zoom(1.6) })
        actions.append(act("Zoom out") { [weak self] in self?.zoom(1 / 1.6) })
        page.accessibilityCustomActions = actions
        page.onActivate = { [weak self] in
            guard let self, let what = self.model.armed else { return false }
            self.placeAtRest(what); return true
        }
        pageSpot = page
        spots = model.mode == .crop ? [cropSpot()] : lineSpots() + model.marks.map { markSpot($0) }
    }
    private func placeAtRest(_ what: Placeable) { model.place(what, at: space.visible?.center ?? PageMark.Point(Double(space.page.width) / 2, Double(space.page.height) / 2)) }
    private func addBox() {
        let r = PageMark.Rect(center: PageMark.Point(Double(space.page.width) / 2, Double(space.page.height) / 2), width: Double(space.page.width) * 0.4, height: 24 * model.unit)
        model.add(PageMark(page: shownPage, rect: r, kind: .redact, color: "#000000"))
    }
    private func zoom(_ f: CGFloat) { space.magnify(by: f, around: CGPoint(x: bounds.midX, y: bounds.midY)); place(); UIAccessibility.post(notification: .layoutChanged, argument: nil) }

    private func markSpot(_ m: PageMark) -> PageSpot {
        // A dot or a straight line has no size of its own, and VoiceOver skips what has none.
        let id = m.id, s = spot(MarkGeometry.bounds(m).grown(2 * model.unit), EditorWords.name(m, stamp: model.state.stamps[id]), id: "mark")
        if model.selected == id { s.accessibilityTraits = [.button, .selected] }
        s.onActivate = { [weak self] in self?.tapMark(m); return true }
        var actions = [act("Delete") { [weak self] in self?.model.delete(id) }]
        if canMove(m) {
            let step = Double(space.page.width) / 20
            for (name, dx, dy) in [("Move up", 0.0, -step), ("Move down", 0.0, step), ("Move left", -step, 0.0), ("Move right", step, 0.0)] {
                actions.append(act(name) { [weak self] in self?.model.move(id, dx, dy) })
            }
        }
        if isResizable(m) {
            s.accessibilityTraits.insert(.adjustable)
            s.onAdjust = { [weak self] up in self?.model.resize(id, by: up ? 1.15 : 1 / 1.15) }
            actions.append(act("Bigger") { [weak self] in self?.model.resize(id, by: 1.15) })
            actions.append(act("Smaller") { [weak self] in self?.model.resize(id, by: 1 / 1.15) })
        }
        s.accessibilityCustomActions = actions
        return s
    }
    /// Lines of text as elements of their own, so marking text works without dragging.
    private func lineSpots() -> [PageSpot] {
        guard let items = model.items[shownPage] else { return [] }
        switch model.canvasTool {
        case .edit:
            return items.filter { model.change(of: $0, page: shownPage) == nil }.map { item in
                let s = spot(item.rect, item.text ?? "Picture", id: "content")
                s.accessibilityHint = item.text == nil ? "Replaces or deletes this picture" : "Changes this line"
                s.onActivate = { [weak self] in self?.model.edit(item); return true }
                return s
            }
        case .highlight, .underline, .strikethrough, .redactBox:
            let isRedacting = model.canvasTool == .redactBox
            return items.map { item in
                let s = spot(item.rect, item.text ?? "", id: "text-line")
                s.accessibilityHint = isRedacting ? "Marks this line to be redacted" : "Marks this line"
                s.onActivate = { [weak self] in
                    guard let self else { return false }
                    if isRedacting { self.model.add(PageMark(page: self.shownPage, rect: item.rect.grown(1), kind: .redact, color: "#000000"), selects: false) } else if let m = self.markup([item.rect]) { self.model.add(m, selects: false) }
                    UIAccessibility.post(notification: .announcement, argument: "Marked")
                    return true
                }
                return s
            }
        default: return []
        }
    }
    private func cropSpot() -> PageSpot {
        let r = model.cropRect, size = space.page, step = 10 * model.unit
        let s = spot(r, "Crop frame", id: "crop-frame")
        s.accessibilityValue = "\(Int((r.width / Double(max(1, size.width)) * 100).rounded())) percent of the width, \(Int((r.height / Double(max(1, size.height)) * 100).rounded())) percent of the height"
        s.accessibilityTraits = .adjustable
        s.onAdjust = { [weak self] up in guard let self else { return }; self.model.setCrop(CropMath.inset(self.model.cropRect, by: up ? -step : step, page: self.space.page)) }
        func pull(_ name: String, _ h: CropMath.Handle, _ d: PageMark.Point) -> UIAccessibilityCustomAction {
            act(name) { [weak self] in guard let self else { return }; self.model.setCrop(CropMath.dragged(self.model.cropRect, h, by: d, page: self.space.page, ratio: self.model.cropPreset?.ratio)) }
        }
        s.accessibilityCustomActions = [pull("Cut more from the top", .top, PageMark.Point(0, step)), pull("Cut more from the bottom", .bottom, PageMark.Point(0, -step)), pull("Cut more from the left", .left, PageMark.Point(step, 0)), pull("Cut more from the right", .right, PageMark.Point(-step, 0))]
        return s
    }
}

/// Draws whatever the canvas asks for.
@MainActor final class MarksView: UIView {
    var paint: ((CGContext) -> Void)?
    override func draw(_ rect: CGRect) { if let c = UIGraphicsGetCurrentContext() { paint?(c) } }
}

/// A place on the page that VoiceOver can stop at.
final class PageSpot: UIAccessibilityElement {
    /// Asked for every time, because the page can be zoomed and moved.
    var box: (() -> CGRect)?
    var onActivate: (() -> Bool)?
    var onAdjust: ((Bool) -> Void)?
    override var accessibilityFrame: CGRect { get { box?() ?? .zero } set {} }
    override func accessibilityActivate() -> Bool { onActivate?() ?? false }
    override func accessibilityIncrement() { onAdjust?(true) }
    override func accessibilityDecrement() { onAdjust?(false) }
}
