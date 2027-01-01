import SwiftUI
import ToolModel
import UIKit

/// A grid of pages to pick, move, turn, copy or delete. One screen for five tools.
struct PageGridView: View {
    @Bindable var session: ToolSession
    let file: InputFile
    let onRun: (ToolPayload) -> Void
    @State private var grid: GridPages
    @State private var history: [GridPages] = []
    @FocusedValue(\.numberEntry) private var numberEntry

    init(session: ToolSession, file: InputFile, pageCount: Int, onRun: @escaping (ToolPayload) -> Void) {
        self.session = session; self.file = file; self.onRun = onRun
        _grid = State(initialValue: GridPages(pageCount: pageCount))
    }
    private var mode: GridMode { GridMode(session.tool.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(grid.selected.isEmpty ? mode.hint : "\(grid.selected.count) selected").font(.caption100.weight(grid.selected.isEmpty ? .regular : .semibold))
                    .foregroundStyle(grid.selected.isEmpty ? Theme.inkSoft : Theme.ink).contentTransition(.numericText()).accessibilityIdentifier("selectedCount")
                Spacer()
                Text(FileFacts.pages(grid.items.count)).font(.caption100).foregroundStyle(Theme.inkSoft).contentTransition(.numericText())
            }
            .animation(Motion.quick, value: grid.selected.count).padding(.horizontal, Theme.gutter).padding(.vertical, 8)
            PageCollection(file: file, grid: $grid, canDrag: mode.canDrag) { remember() }
        }
        .screen()
        .bottomBar(holdsNumbers: true) {
            if !mode.actions.isEmpty { actionBar }
            if !session.tool.options.isEmpty { OptionsForm(tool: session.tool, state: $session.form, pageCount: grid.pageCount, picks: session.picks.url) }
            if let problem = grid.problem(mode) { FieldNote(text: problem, isProblem: true) }
            if numberEntry == true { NumberDone() } else {
                PrimaryButton(grid.buttonTitle(mode, action: verb)) { onRun(grid.payload(mode)) }.disabled(!grid.canRun(mode)).accessibilityIdentifier("run")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(grid.allSelected ? "Select none" : "Select all") { grid.toggleAll(); Haptics.tick() }.foregroundStyle(Theme.crimson).accessibilityIdentifier("selectAll")
            }
            // Always there, so the title doesn't move when the first change is made.
            ToolbarItem(placement: .topBarTrailing) { Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(history.isEmpty).accessibilityLabel("Undo") }
        }
        .asksBeforeLeaving(grid.isChanged, text: "Your changes to the pages will be lost.")
    }
    /// "Delete 2 pages" reads better than the full name of the tool, so only its first word is used.
    private var verb: String { mode.usesSelection ? String(session.tool.action.split(separator: " ").first ?? "Save") : session.tool.action }

    private func remember() { history.append(grid); if history.count > 30 { history.removeFirst() } }
    private func undo() { if let last = history.popLast() { grid = last; Haptics.tap() } }
    private func change(_ edit: (inout GridPages) -> Void) { remember(); edit(&grid); Haptics.tap() }

    private var actionBar: some View {
        HStack(spacing: 0) {
            ForEach(mode.actions, id: \.self) { action in
                switch action {
                case .turnLeft: Button { change { $0.rotate(by: -90) } } label: { label("Turn left", "rotate.left") }
                case .turnRight: Button { change { $0.rotate(by: 90) } } label: { label(mode == .rotate ? "Turn right" : "Rotate", "rotate.right") }
                case .duplicate: Button { change { $0.duplicate() } } label: { label("Duplicate", "plus.square.on.square") }.disabled(grid.selected.isEmpty)
                case .delete: Button { change { $0.delete() } } label: { label("Delete", "trash") }.disabled(!grid.canDelete)
                case .move:
                    Menu {
                        Button("To the start", systemImage: "arrow.up.to.line") { change { $0.move(.start) } }
                        Button("One page earlier", systemImage: "arrow.left") { change { $0.move(.earlier) } }
                        Button("One page later", systemImage: "arrow.right") { change { $0.move(.later) } }
                        Button("To the end", systemImage: "arrow.down.to.line") { change { $0.move(.end) } }
                    } label: { label("Move", "arrow.up.and.down.and.arrow.left.and.right") }.disabled(grid.selected.isEmpty)
                }
            }
        }
        .buttonStyle(PressStyle()).frame(minHeight: 62)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1) }
    }
    private func label(_ title: String, _ icon: String) -> some View { ActionLabel(title: title, icon: icon) }
}

private struct ActionLabel: View {
    let title: String
    let icon: String
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 22)
            Text(title).font(.small).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(isEnabled ? Theme.ink : Theme.inkSoft.opacity(0.5)).frame(maxWidth: .infinity, minHeight: 62).contentShape(.rect)
    }
}

/// One page in the grid.
private struct PageCell: View {
    let file: InputFile
    let item: GridPages.Item
    let isSelected: Bool
    let width: CGFloat
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                PageThumb(file: file, page: item.source, width: width, height: width * 1.33, rotation: item.rotation)
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.crimson, lineWidth: 2).opacity(isSelected ? 1 : 0)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onCrimson).frame(width: 22, height: 22)
                    .background(Theme.crimsonFill, in: .circle).padding(6).scaleEffect(isSelected ? 1 : 0.2).opacity(isSelected ? 1 : 0)
            }
            Text("\(item.source + 1)").font(.small.weight(isSelected ? .semibold : .regular)).monospacedDigit().foregroundStyle(isSelected ? Theme.crimson : Theme.inkSoft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.quick, value: isSelected)
        .accessibilityElement(children: .ignore).accessibilityLabel("Page \(item.source + 1)")
        .accessibilityValue(item.rotation == 0 ? "" : "Turned \(item.rotation) degrees")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("page.\(item.source + 1)")
    }
}

/// A UIKit collection view, because it stays smooth with hundreds of pages and brings dragging with auto scroll
/// and selecting many pages with one swipe.
private struct PageCollection: UIViewRepresentable {
    let file: InputFile
    @Binding var grid: GridPages
    let canDrag: Bool
    /// Called right before a drag changes the order.
    let willChange: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let view = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 16, right: 0)
        view.allowsMultipleSelection = true
        view.allowsMultipleSelectionDuringEditing = true
        view.isEditing = true
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "pageGrid"
        context.coordinator.connect(view)
        return view
    }
    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.show(grid, in: view, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private static func layout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let big = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            let columns = big ? 2 : 3, gap: CGFloat = 12, side: CGFloat = 20
            let room = environment.container.effectiveContentSize.width - side * 2 - gap * CGFloat(columns - 1)
            // Whole pixels, rounded down, so the last page of a row always fits.
            let dots = max(1, environment.traitCollection.displayScale), width = max(40, (room / CGFloat(columns) * dots).rounded(.down) / dots)
            let height = max(60, width * 1.33 + (big ? 52 : 28))
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .fractionalHeight(1)))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                                                         repeatingSubitem: item, count: columns)
            row.interItemSpacing = .fixed(gap)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = gap
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: side, bottom: 0, trailing: side)
            return section
        }
    }

    @MainActor final class Coordinator: NSObject, UICollectionViewDelegate {
        var parent: PageCollection
        private var source: UICollectionViewDiffableDataSource<Int, Int>?
        private var items: [Int: GridPages.Item] = [:]
        private var order: [Int] = []
        private var dragged: Int?
        /// Stays set after the finger lifts, because the new order can arrive a moment later.
        private var lastDragged: Int?
        private var lastTarget: IndexPath?

        init(_ parent: PageCollection) { self.parent = parent }

        func connect(_ view: UICollectionView) {
            let registration = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, id in
                cell.configurationUpdateHandler = { [weak self] cell, state in
                    guard let self, let item = self.items[id] else { return }
                    let file = self.parent.file, width = max(40, cell.bounds.width)
                    cell.contentConfiguration = UIHostingConfiguration {
                        PageCell(file: file, item: item, isSelected: state.isSelected, width: width)
                    }.margins(.all, 0)
                    cell.backgroundConfiguration = UIBackgroundConfiguration.clear()
                }
            }
            let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: view) { view, path, id in
                view.dequeueConfiguredReusableCell(using: registration, for: path, item: id)
            }
            source.reorderingHandlers.canReorderItem = { [weak self] _ in self?.parent.canDrag ?? false }
            source.reorderingHandlers.didReorder = { [weak self] change in self?.reordered(change.finalSnapshot.itemIdentifiers) }
            self.source = source
            let press = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
            press.minimumPressDuration = 0.3
            press.isEnabled = parent.canDrag
            view.addGestureRecognizer(press)
        }

        func show(_ grid: GridPages, in view: UICollectionView, animated: Bool) {
            guard let source, dragged == nil else { return }
            let ids = grid.items.map(\.id)
            let changed = grid.items.filter { items[$0.id] != nil && items[$0.id] != $0 }.map(\.id)
            items = Dictionary(uniqueKeysWithValues: grid.items.map { ($0.id, $0) })
            if ids != order || !changed.isEmpty {
                let first = order.isEmpty
                order = ids
                var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
                snapshot.appendSections([0]); snapshot.appendItems(ids)
                snapshot.reconfigureItems(changed)
                source.apply(snapshot, animatingDifferences: animated && !first) { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.match(self.parent.grid.selected, in: view)
                }
            }
            match(grid.selected, in: view)
        }
        /// Makes the collection's own selection equal to the model's.
        private func match(_ selected: Set<Int>, in view: UICollectionView) {
            guard let source else { return }
            let now = Set((view.indexPathsForSelectedItems ?? []).compactMap { source.itemIdentifier(for: $0) })
            for id in now.subtracting(selected) { if let p = source.indexPath(for: id) { view.deselectItem(at: p, animated: false) } }
            for id in selected.subtracting(now) { if let p = source.indexPath(for: id) { view.selectItem(at: p, animated: false, scrollPosition: []) } }
        }
        private func readSelection(_ view: UICollectionView) {
            guard let source else { return }
            let ids = Set((view.indexPathsForSelectedItems ?? []).compactMap { source.itemIdentifier(for: $0) })
            guard ids != parent.grid.selected else { return }
            parent.grid.setSelected(ids)
            Haptics.tick()
        }
        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) { readSelection(collectionView) }
        func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) { readSelection(collectionView) }
        func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool { true }
        func collectionView(_ collectionView: UICollectionView, targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
                            atCurrentIndexPath currentIndexPath: IndexPath, toProposedIndexPath proposedIndexPath: IndexPath) -> IndexPath {
            if proposedIndexPath != lastTarget { lastTarget = proposedIndexPath; Haptics.tick() }
            return proposedIndexPath
        }

        @objc private func hold(_ press: UILongPressGestureRecognizer) {
            guard let view = press.view as? UICollectionView else { return }
            let point = press.location(in: view)
            switch press.state {
            case .began:
                guard let path = view.indexPathForItem(at: point), let id = source?.itemIdentifier(for: path) else { return }
                dragged = id; lastDragged = id; lastTarget = path
                if view.beginInteractiveMovementForItem(at: path) { Haptics.tap() } else { dragged = nil }
            case .changed: if dragged != nil { view.updateInteractiveMovementTargetPosition(point) }
            case .ended: if dragged != nil { view.endInteractiveMovement(); finish(view) }
            default: if dragged != nil { view.cancelInteractiveMovement(); finish(view) }
            }
        }
        private func finish(_ view: UICollectionView) {
            // The drop settles first; then the grid shows what the model says, which also gathers the other selected pages.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.dragged = nil
                self.show(self.parent.grid, in: view, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
        private func reordered(_ ids: [Int]) {
            guard ids != order else { return }
            parent.willChange()
            order = ids
            parent.grid.reorder(to: ids, dragged: lastDragged)
        }
    }
}
