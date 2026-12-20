import AppKit
import Combine
import ClipCopyCore

@MainActor private final class AssignmentMenu: NSPopUpButton {
    var clipID: UUID?
    var ids: [UUID] = []
}

@MainActor package final class OrganizeView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let model: ClipModel
    private var capture: Any?
    private var recording: ShortcutAction?
    private var observation: AnyCancellable?
    private var layoutChange: AnyCancellable?
    private var resign: AnyCancellable?
    private var clips: [ClipEntry] = []
    private var folders: [FavoriteFolder] = []
    private var recorders: [ShortcutAction:NSButton] = [:]
    private var folderKey: NSButton!
    private var clearFolderKey: NSButton!
    private let feedback = NSTextField(labelWithString: "")
    private let folder = NSPopUpButton()
    private let name = NSTextField()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "Star a clip in search to organize it here.")
    private var rename: NSButton!
    private var remove: NSButton!

    package init(model: ClipModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 480))
        label("Global shortcuts", 20, 441, bold: true)
        for (index, action) in ShortcutAction.globalActions.enumerated() {
            let y = 401 - CGFloat(index * 34)
            label(action.title, 20, y + 4)
            let record = button("", 141, y, 178, #selector(recordKey(_:)))
            record.tag = index + 1
            record.setAccessibilityLabel("Record " + action.title + " shortcut")
            recorders[action] = record
            let disable = button("Clear", 324, y, 76, #selector(clearKey(_:)))
            disable.tag = record.tag
            if action == .search { button("Restore default", 405, y, 139, #selector(resetKey)) }
        }
        feedback.frame = NSRect(x: 20, y: 339, width: 525, height: 20)
        feedback.font = .systemFont(ofSize: 12)
        feedback.textColor = .secondaryLabelColor
        addSubview(feedback)
        label("Favorite folders", 20, 303, bold: true)
        folder.frame = NSRect(x: 16, y: 265, width: 153, height: 28)
        folder.setAccessibilityLabel("Folder to edit or assign a shortcut")
        folder.target = self
        folder.action = #selector(selectFolder)
        addSubview(folder)
        name.frame = NSRect(x: 174, y: 269, width: 150, height: 22)
        name.placeholderString = "Folder name"
        name.setAccessibilityLabel("Folder name")
        addSubview(name)
        button("Add", 326, 265, 60, #selector(addFolder))
        rename = button("Rename", 384, 265, 82, #selector(renameFolder))
        remove = button("Delete", 464, 265, 80, #selector(deleteFolder))
        label("Folder shortcut", 20, 235)
        folderKey = button("", 141, 231, 178, #selector(recordKey(_:)))
        clearFolderKey = button("Clear", 324, 231, 76, #selector(clearKey(_:)))
        clearFolderKey.setAccessibilityLabel("Clear folder shortcut")
        let hint = NSTextField(labelWithString: "Deleting a folder keeps its clips in Favorites.")
        hint.frame = NSRect(x: 20, y: 207, width: 515, height: 18)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        addSubview(hint)
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 520, height: 177))
        for (title, width) in [("Favorite", 310.0), ("Folder", 176.0)] {
            let column = NSTableColumn(identifier: .init(title))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.rowHeight = 30
        table.dataSource = self
        table.delegate = self
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnResizing = false
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        addSubview(scroll)
        empty.frame = NSRect(x: 45, y: 89, width: 470, height: 23)
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        addSubview(empty)
        refreshKeys()
        layoutChange = NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshKeys() }
        observation = model.$history.combineLatest(model.$locked).sink { [weak self] history, locked in
            guard let self else { return }
            if locked { self.cancel(); self.name.stringValue = "" }
            self.refresh(locked ? [] : history.folders, locked ? [] : history.entries.filter { $0.isFavorite })
        }
    }
    override package func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func label(_ title: String, _ x: CGFloat, _ y: CGFloat, bold: Bool = false) {
        let field = NSTextField(labelWithString: title)
        field.frame = NSRect(x: x, y: y, width: 180, height: 21)
        if bold { field.font = .boldSystemFont(ofSize: 14) }
        addSubview(field)
    }
    @discardableResult private func button(_ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.frame = NSRect(x: x, y: y, width: width, height: 30)
        addSubview(b)
        return b
    }
    private func refreshKeys() {
        for (action, b) in recorders {
            b.title = recording == action ? "Press keys…" : (model.shortcuts[action]?.label ?? "Set shortcut…")
        }
        folderKey.isEnabled = folderID != nil
        folderKey.title = "Set shortcut…"
        clearFolderKey.isEnabled = false
        if let id = folderID {
            let target = ShortcutAction.folder(id)
            folderKey.title = recording == target ? "Press keys…" : (model.shortcuts[target]?.label ?? "Set shortcut…")
            folderKey.setAccessibilityLabel("Record shortcut for " + (folder.titleOfSelectedItem ?? "folder"))
            clearFolderKey.isEnabled = model.shortcuts[target] != nil
        }
        feedback.stringValue = model.unavailable.isEmpty
            ? "Click a shortcut, then press a key with Control, Option or Command. Esc cancels."
            : "Shortcut unavailable. Choose another combination or Option-click the paperclip."
    }
    private func cancel() {
        if let capture { NSEvent.removeMonitor(capture) }
        capture = nil
        recording = nil
        model.shortcutInput = nil
        refreshKeys()
    }
    override package func viewWillMove(toWindow newWindow: NSWindow?) {
        cancel()
        resign = nil
        if let newWindow {
            resign = NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: newWindow)
                .sink { [weak self] _ in self?.cancel() }
        }
        super.viewWillMove(toWindow: newWindow)
    }
    private func action(for button: NSButton) -> ShortcutAction? {
        if button === folderKey || button === clearFolderKey { return folderID.map(ShortcutAction.folder) }
        return ShortcutAction.globalActions.first { recorders[$0]?.tag == button.tag }
    }
    @objc private func recordKey(_ sender: NSButton) {
        guard let target = action(for: sender), !model.locked else { return }
        let wasRecording = recording == target
        cancel()
        if wasRecording { return }
        recording = target
        model.shortcutInput = { [weak self] key in self?.apply(target, key) }
        refreshKeys()
        capture = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self, let target = self.recording else { return event }
            if event.type == .leftMouseDown, let button = self.recorders[target] ?? self.folderKey,
               event.window === self.window, button.bounds.contains(button.convert(event.locationInWindow, from: nil)) {
                return event
            }
            guard event.type == .keyDown, self.window?.isKeyWindow == true else {
                self.cancel()
                return event
            }
            if event.isARepeat { return nil }
            if event.keyCode == 53 { self.cancel(); return nil }
            guard let key = KeyBinding(event: event) else {
                self.feedback.stringValue = "Include Control, Option or Command. Esc cancels."
                return nil
            }
            self.apply(target, key)
            return nil
        }
    }
    private func apply(_ action: ShortcutAction, _ value: KeyBinding?) {
        cancel()
        if model.changeShortcut(action, to: value) { refreshKeys() }
        else { feedback.stringValue = "Shortcut unavailable. Your previous shortcut is unchanged." }
    }
    @objc private func clearKey(_ sender: NSButton) {
        if let action = action(for: sender) { apply(action, nil) }
    }
    @objc private func resetKey() { apply(.search, .standard) }
    private var folderID: UUID? {
        folders.indices.contains(folder.indexOfSelectedItem) ? folders[folder.indexOfSelectedItem].id : nil
    }
    private func refresh(_ updated: [FavoriteFolder], _ favorites: [ClipEntry]) {
        let selected = folderID
        folders = updated
        clips = favorites
        folder.removeAllItems()
        folder.addItems(withTitles: folders.map(\.name))
        if let index = folders.firstIndex(where: { $0.id == selected }) { folder.selectItem(at: index) }
        folder.isEnabled = !folders.isEmpty
        rename.isEnabled = folder.isEnabled
        remove.isEnabled = folder.isEnabled
        empty.isHidden = !clips.isEmpty
        table.reloadData()
        refreshKeys()
    }
    @objc private func selectFolder() { cancel(); name.stringValue = folders.first { $0.id == folderID }?.name ?? "" }
    private func save(_ id: UUID?) {
        let title = name.stringValue
        guard model.editFolders({ $0.saveFolder(id: id, name: title) }) else {
            feedback.stringValue = "Could not save. Use a unique folder name of 1–48 characters."
            return
        }
        if id == nil { folder.selectItem(at: folders.count - 1) }
        name.stringValue = ""
        refreshKeys()
    }
    @objc private func addFolder() { save(nil) }
    @objc private func renameFolder() { if let folderID { save(folderID) } }
    @objc private func deleteFolder() {
        guard let folderID else { return }
        if model.editFolders({ $0.removeFolder(folderID) }) { name.stringValue = ""; refreshKeys() }
        else { feedback.stringValue = "Could not delete folder." }
    }
    package func numberOfRows(in tableView: NSTableView) -> Int { clips.count }
    package func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard clips.indices.contains(row) else { return nil }
        let clip = clips[row]
        if column?.identifier.rawValue == "Favorite" {
            let text = NSTextField(labelWithString: clip.text.components(separatedBy: .newlines).first ?? "")
            text.lineBreakMode = .byTruncatingTail
            return text
        }
        let picker = AssignmentMenu(frame: .zero, pullsDown: false)
        picker.clipID = clip.id
        picker.ids = folders.map(\.id)
        picker.addItem(withTitle: "No folder")
        for item in folders { picker.menu?.addItem(NSMenuItem(title: "▣  " + item.name, action: nil, keyEquivalent: "")) }
        if let index = folders.firstIndex(where: { $0.id == clip.folderID }) { picker.selectItem(at: index + 1) }
        picker.target = self
        picker.action = #selector(assign(_:))
        picker.setAccessibilityLabel("Folder for favorite \(row + 1)")
        return picker
    }
    @objc private func assign(_ sender: AssignmentMenu) {
        guard let id = sender.clipID else { return }
        let index = sender.indexOfSelectedItem - 1
        let destination = sender.ids.indices.contains(index) ? sender.ids[index] : nil
        if !model.editFolders({ $0.moveFavorite(id, to: destination) }) {
            table.reloadData()
        refreshKeys()
            feedback.stringValue = "Could not move favorite."
        }
    }
}
