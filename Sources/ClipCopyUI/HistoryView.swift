import AppKit
import Combine
import SwiftUI
import ClipCopyCore

/// Compatibility wrapper; all live and demo windows use the same native view.
public struct HistoryView: NSViewRepresentable {
    let model: ClipModel
    let onSelected: () -> Void
    public init(model: ClipModel, onSelected: @escaping () -> Void = {}) { self.model = model; self.onSelected = onSelected }
    public func makeNSView(context: Context) -> HistoryPanelView { HistoryPanelView(model: model, onSelected: onSelected) }
    public func updateNSView(_ view: HistoryPanelView, context: Context) { view.reload() }
}

@MainActor public final class HistoryPanelView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    public let searchField = NSTextField(frame: NSRect(x: 20, y: 263, width: 560, height: 50))
    public let scrollView = NSScrollView(frame: NSRect(x: 20, y: 10, width: 560, height: 250))
    public let table = NSTableView()
    private let model: ClipModel
    private let onSelected: () -> Void
    private var dayChange: AnyCancellable?
    private var observation: AnyCancellable?
    private enum Section: Hashable {
        case favorites, folder(FavoriteFolder), day(Date)
        var title: String {
            switch self {
            case .favorites: return "Favorites"
            case .folder(let folder): return "▣  " + folder.name
            case .day(let date):
                let label = date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).year())
                if Calendar.current.isDateInToday(date) { return "Today · " + label }
                if Calendar.current.isDateInYesterday(date) { return "Yesterday · " + label }
                return label
            }
        }
    }
    private enum Row {
        case header(Section, Int)
        case clip(Int)
    }
    private var beforeSearch: (selection: UUID?, origin: NSPoint)?
    package var scope: ShortcutAction = .search {
        didSet { beforeSearch = nil }
    }
    package var favoritesOnly: Bool { scope != .search }
    private var collapsed = Set<Section>()
    private var rows: [Row] = []
    private var entries: [ClipEntry] = []
    private var clipRows: [Int] = []
    private func appendClip(_ entry: ClipEntry) {
        clipRows.append(rows.count)
        rows.append(.clip(entries.count))
        entries.append(entry)
    }
    private func rebuildRows() {
        entries.removeAll()
        rows.removeAll()
        clipRows.removeAll()
        searchField.placeholderString = favoritesOnly ? "Search favorites" : "Search all clippings"
        guard !model.locked else { collapsed.removeAll(); beforeSearch = nil; return }
        if case .folder(let id) = scope {
            guard let folder = model.history.folders.first(where: { $0.id == id }) else { return }
            searchField.placeholderString = "Search " + folder.name
            let source = model.query.isEmpty ? model.history.entries : model.visible
            for entry in source where entry.isFavorite && entry.folderID == id { appendClip(entry) }
            if entries.isEmpty && model.query.isEmpty { searchField.placeholderString = folder.name + " is empty" }
            return
        }
        if !model.query.isEmpty {
            for entry in model.visible where !favoritesOnly || entry.isFavorite { appendClip(entry) }
            return
        }
        let calendar = Calendar.current
        let folders = model.history.folders
        let byID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let candidates = favoritesOnly ? model.history.entries.filter { $0.isFavorite } : model.history.entries
        let groups = Dictionary(grouping: candidates) { entry -> Section in
            if !entry.isFavorite { return .day(calendar.startOfDay(for: entry.lastCapturedAt)) }
            if let id = entry.folderID, let folder = byID[id] { return .folder(folder) }
            return .favorites
        }
        if !favoritesOnly { collapsed.formIntersection(groups.keys) }
        let days = groups.keys.compactMap { key -> Date? in
            if case let .day(day) = key { return day }
            return nil
        }.sorted(by: >)
        for group in [Section.favorites] + folders.map(Section.folder) + days.map(Section.day) {
            guard let items = groups[group] else { continue }
            rows.append(.header(group, items.count))
            if !collapsed.contains(group) { for entry in items { appendClip(entry) } }
        }
    }
    private var loading = false
    public init(model: ClipModel, onSelected: @escaping () -> Void = {}) {
        self.model = model; self.onSelected = onSelected
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 325))
        wantsLayer = true; layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        searchField.autoresizingMask = [.width, .minYMargin]
        scrollView.autoresizingMask = [.width, .height]
        searchField.font = .systemFont(ofSize: 32)
        searchField.placeholderString = "Search all clippings"
        searchField.delegate = self
        searchField.setAccessibilityLabel("Search clippings")
        addSubview(searchField)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clipping"))
        column.width = 545; table.addTableColumn(column)
        table.headerView = nil; table.rowHeight = 50; table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self; table.delegate = self
        table.target = self; table.action = #selector(clicked)
        table.setAccessibilityLabel("Clippings list")
        scrollView.borderType = .bezelBorder; scrollView.hasVerticalScroller = true
        scrollView.documentView = table; addSubview(scrollView)
        dayChange = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
        observation = model.$history.combineLatest(model.$locked).sink { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.model.locked || self.window?.isVisible == true else { return }
                self.reload()
            }
        }
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
    public func reload() { reload(selectFirst: false) }
    private func reload(selectFirst: Bool) {
        loading = true
        rebuildRows()
        if selectFirst { model.selectedID = entries.first?.id }
        if searchField.stringValue != model.query { searchField.stringValue = model.query }
        table.reloadData()
        if let id = model.selectedID, let index = entries.firstIndex(where: { $0.id == id }) {
            table.selectRowIndexes(IndexSet(integer: clipRows[index]), byExtendingSelection: false)
            table.scrollRowToVisible(clipRows[index])
        } else { table.deselectAll(nil); if model.selectedID != nil { model.selectedID = nil } }
        loading = false
    }
    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if rows.indices.contains(row), case .header = rows[row] { return 30 }
        return 50
    }
    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if rows.indices.contains(row), case .clip = rows[row] { return true }
        return false
    }
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case let .header(section, count):
            let button = HistoryButton(frame: NSRect(x: 0, y: 0, width: 545, height: 30))
            let closed = collapsed.contains(section)
            button.title = (closed ? "▸  " : "▾  ") + section.title + "  (\(count))"
            button.alignment = .left
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.setAccessibilityLabel((closed ? "Expand " : "Collapse ") + section.title)
            button.perform = { [weak self] in
                guard let self, !self.model.locked else { return }
                if !self.collapsed.insert(section).inserted { self.collapsed.remove(section) }
                self.reload()
                self.window?.makeFirstResponder(self.searchField)
            }
            return button
        case let .clip(index):
            let entry = entries[index]
            let id = entry.id
            let cell = ClipRowView(entry: entry, index: index)
            cell.star.perform = { [weak self] in
                guard let self, !self.model.locked else { return }
                guard self.model.toggleFavorite(id: id) else { NSSound.beep(); return }
                self.reload()
                self.window?.makeFirstResponder(self.searchField)
            }
            return cell
        }
    }
    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard !loading, rows.indices.contains(table.selectedRow),
              case let .clip(index) = rows[table.selectedRow] else { return }
        model.selectedID = entries[index].id
    }
    public func controlTextDidChange(_ obj: Notification) {
        if model.query.isEmpty {
            beforeSearch = (model.selectedID, scrollView.contentView.bounds.origin)
        }
        model.query = searchField.stringValue
        if model.query.isEmpty, let previous = beforeSearch {
            beforeSearch = nil
            model.selectedID = previous.selection
            reload()
            scrollView.contentView.scroll(to: previous.origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            reload(selectFirst: true)
        }
    }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)): model.moveSelection(by: 1, in: entries); reload(); return true
        case #selector(NSResponder.moveUp(_:)): model.moveSelection(by: -1, in: entries); reload(); return true
        case #selector(NSResponder.insertNewline(_:)): activateSelection(); return true
        case #selector(NSResponder.cancelOperation(_:)): window?.close(); return true
        default: return false
        }
    }
    @objc private func clicked() {
        guard rows.indices.contains(table.clickedRow), case let .clip(index) = rows[table.clickedRow] else { return }
        _ = activateRow(index)
    }
    package func activateRow(_ row: Int) -> Bool {
        guard entries.indices.contains(row), !model.locked else { return false }
        model.selectedID = entries[row].id
        activateSelection()
        return true
    }
    public func activateSelection() {
        guard !model.locked, !entries.isEmpty else { return }
        if model.selectedID == nil { model.selectedID = entries.first?.id }
        guard let id = model.selectedID, entries.contains(where: { $0.id == id }) else { return }
        if model.copyPanelEntry(id: id) { onSelected() }
    }
    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 { activateSelection() }
        else if event.keyCode == 53 { window?.close() }
        else { super.keyDown(with: event) }
    }
}

@MainActor private final class HistoryButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Handle the release inside the table without starting a nested tracking loop.
    override func mouseDown(with event: NSEvent) { highlight(true) }
    override func mouseUp(with event: NSEvent) {
        highlight(false)
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        perform?()
    }
    var perform: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        target = self
        action = #selector(invokeAction)
    }
    @objc private func invokeAction() { perform?() }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor private final class ClipRowView: NSTableCellView {
    let star = HistoryButton(frame: NSRect(x: 451, y: 7, width: 36, height: 36))
    init(entry: ClipEntry, index: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 547, height: 50))
        let title = NSTextField(labelWithString: entry.text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " "))
        title.frame = NSRect(x: 41, y: 14, width: 402, height: 33)
        title.font = .systemFont(ofSize: 21); title.lineBreakMode = .byTruncatingTail
        title.autoresizingMask = [.width]; addSubview(title); textField = title
        let timestamp = entry.lastCapturedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute())
        let source = entry.sourceName ?? ""
        let subtitle = NSTextField(labelWithString: source.isEmpty ? timestamp : "\(timestamp) · \(source)")
        subtitle.frame = NSRect(x: 41, y: 3, width: 402, height: 15)
        subtitle.font = .systemFont(ofSize: 12); subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail; subtitle.autoresizingMask = [.width]; addSubview(subtitle)
        let image = NSImageView(frame: NSRect(x: 0, y: 0, width: 35, height: 50))
        if let sourceID = entry.sourceID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sourceID) {
            image.image = NSWorkspace.shared.icon(forFile: url.path)
        } else { image.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil) }
        image.imageScaling = .scaleProportionallyDown; addSubview(image)
        star.title = ""
        star.toolTip = entry.isFavorite ? "Remove from Favorites" : "Add to Favorites"
        star.setAccessibilityLabel(star.toolTip!)
        star.image = NSImage(systemSymbolName: entry.isFavorite ? "star.fill" : "star", accessibilityDescription: nil)
        star.imagePosition = .imageOnly
        star.contentTintColor = entry.isFavorite ? .systemOrange : .secondaryLabelColor
        star.autoresizingMask = [.minXMargin]
        addSubview(star)
        let shortcut = NSTextField(labelWithString: index < 9 ? String(index + 1) : "")
        shortcut.frame = NSRect(x: 489, y: 6, width: 46, height: 39)
        shortcut.font = .systemFont(ofSize: 26); shortcut.alignment = .center
        shortcut.autoresizingMask = [.minXMargin]; addSubview(shortcut)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
