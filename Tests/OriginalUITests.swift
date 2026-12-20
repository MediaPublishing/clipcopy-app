import AppKit
import ClipCopyUI
import ClipCopyCore

@MainActor final class OriginalUITests {
    func testNativeMenuCopiesThroughItsActionAndKeepsOriginalOrder() {
        _ = NSApplication.shared
        let model = ClipModel.demo()
        let controller = MenuBarController(model: model)
        let menu = controller.makeHistoryMenu()
        expectEqual(menu.items[0].title, "Select the clip you want to add to your clipboard")
        expectTrue(menu.items[1].isSeparatorItem)
        expectEqual(menu.items[2].title, "Projektbesprechung am Freitag")
        expectEqual(menu.items[2].keyEquivalent, "1")
        expectEqual(menu.items[3].title, "https://example.com/demo")
        expectEqual(menu.items[4].title, "Grüße aus dem Testlabor")
        expectEqual(menu.items.filter { !$0.isSeparatorItem }.suffix(5).map(\.title), ["Preferences...","Customer Support","Join Mailing List","Rate App","Quit"])
        let item = menu.items[3]
        expectTrue(NSApp.sendAction(item.action!, to: item.target, from: item))
        expectEqual(model.testBuffer, "https://example.com/demo")
    }
    func testNativeSearchReturnAndGeometry() {
        let model = ClipModel.demo(); var copied = false
        let view = HistoryPanelView(model: model) { copied = true }
        expectEqual(view.frame.size, NSSize(width: 600,height: 325))
        expectEqual(view.searchField.frame, NSRect(x: 20,y: 263,width: 560,height: 50))
        expectEqual(view.scrollView.frame, NSRect(x: 20,y: 10,width: 560,height: 250))
        view.searchField.stringValue = "Grusse"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(view.table.numberOfRows, 1)
        expectTrue(view.control(view.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        expectTrue(copied)
        expectEqual(model.testBuffer, "Grüße aus dem Testlabor\nZweite Zeile")
    }
    func testOptionClickSearchesBeyondMenuLimitAndCopiesLastCapture() {
        let captured = Date(timeIntervalSince1970: 1_790_000_000)
        let old = ClipEntry(text: "Grüße\nZweite Zeile", createdAt: captured.addingTimeInterval(-86400), lastCapturedAt: captured)
        let model = ClipModel(isDemo: true, history: History(entries: [ClipEntry(text: "Neu"), old],
                                                            settings: ClipSettings(displayLimit: 1)))
        let controller = MenuBarController(model: model) {
            NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: .option, timestamp: 1,
                               windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)
        }
        controller.start()
        let button = controller.statusButton!
        expectTrue(button.toolTip?.contains("⌥") == true)
        expectEqual(model.visible.count, 1)
        expectTrue(NSApp.sendAction(button.action!, to: button.target, from: button))
        guard let view = NSApp.windows.filter({ $0.isVisible }).compactMap({ $0.contentView as? HistoryPanelView }).first
        else { fatalError("Option-click should open the search panel") }
        let enter = #selector(NSResponder.insertNewline(_:))
        view.searchField.stringValue = "no match"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(view.table.numberOfRows, 0)
        expectTrue(view.control(view.searchField, textView: NSTextView(), doCommandBy: enter))
        expectEqual(model.testBuffer, "")
        expectTrue(view.window?.isVisible == true)
        view.searchField.stringValue = "GRUSSE"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(view.table.numberOfRows, 1)
        expectEqual(model.selectedID, old.id)
        let row = view.tableView(view.table, viewFor: view.table.tableColumns.first, row: 0)!
        let shortcut = row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "1" }!
        expectTrue(shortcut.frame.maxX <= row.bounds.maxX - 8)
        let timestamp = captured.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute())
        expectTrue(row.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == timestamp })
        expectTrue(view.control(view.searchField, textView: NSTextView(), doCommandBy: enter))
        expectEqual(model.testBuffer, old.text)
        expectFalse(view.window?.isVisible == true)
        expectEqual(model.query, "")
        expectEqual(controller.makeHistoryMenu().items[2].title, "Neu")
        expectTrue(NSApp.sendAction(button.action!, to: button.target, from: button))
        expectEqual(view.searchField.stringValue, "")
        model.protect()
        expectFalse(view.window?.isVisible == true)
        view.activateSelection()
        expectEqual(model.testBuffer, "")
    }
    func testDayGroupsFavoritesAndVisibleShortcuts() {
        let day = Calendar.current.startOfDay(for: Date())
        let today = ClipEntry(text: "Alpha", createdAt: day)
        let yesterday = ClipEntry(text: "Beta", createdAt: day.addingTimeInterval(-1))
        let model = ClipModel(isDemo: true, history: History(entries: [today, yesterday],
                                                            settings: ClipSettings(displayLimit: 1)))
        let panel = HistoryPanelView(model: model)
        func button(_ row: Int) -> NSButton {
            let view = panel.tableView(panel.table, viewFor: panel.table.tableColumns.first, row: row)!
            return (view as? NSButton) ?? view.subviews.compactMap { $0 as? NSButton }.first!
        }
        expectEqual(panel.table.numberOfRows, 4)
        expectTrue(button(0).title.contains("Today"))
        expectTrue(button(2).title.contains("Yesterday"))
        model.selectedID = yesterday.id
        for query in ["Alpha", ""] {
            panel.searchField.stringValue = query
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        expectEqual(model.selectedID, yesterday.id)
        model.selectedID = today.id
        panel.reload()
        button(0).performClick(nil)
        expectEqual(panel.table.numberOfRows, 3)
        expectNil(model.selectedID)
        expectTrue(panel.control(panel.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
        expectEqual(model.selectedID, yesterday.id)
        for query in ["Alpha", ""] {
            panel.searchField.stringValue = query
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            expectEqual(model.selectedID, query.isEmpty ? yesterday.id : today.id)
        }
        expectEqual(panel.table.numberOfRows, 3)
        button(2).performClick(nil)
        expectEqual(model.testBuffer, "")
        expectTrue(button(0).title.contains("Favorites"))
        expectEqual(panel.table.numberOfRows, 3)
        expectTrue(model.history.entry(id: yesterday.id)?.isFavorite == true)
        expectEqual(model.visible.map { $0.id }, [today.id])
        expectFalse(panel.activateRow(1))
        expectTrue(panel.activateRow(0))
        expectEqual(model.testBuffer, "Beta")
        button(1).performClick(nil)
        expectFalse(model.history.entry(id: yesterday.id)!.isFavorite)
        button(1).performClick(nil)
        expectEqual(panel.table.numberOfRows, 2)
        model.testBuffer = ""
        panel.activateSelection()
        expectEqual(model.testBuffer, "")
        model.protect()
        expectFalse(model.toggleFavorite(id: today.id))
        let live = ClipModel(isDemo: false, history: History(entries: [today]))
        live.commit = { _ in false }
        expectFalse(live.toggleFavorite(id: today.id))
        expectFalse(live.history.entries[0].isFavorite)
    }
    func testOrganize() throws {
        let model = ClipModel.demo()
        model.toggleFavorite(id: model.history.entries[1].id)
        let settings = PreferencesWindowController(model: model)
        settings.selectPane("Organize")
        let view = settings.window!.contentView as! OrganizeView
        let input = view.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        func press(_ title: String) {
            let button = view.subviews.compactMap { $0 as? NSButton }.first { $0.title == title }!
            button.performClick(nil)
        }
        input.stringValue = "Links"
        press("Add")
        let table = view.subviews.compactMap { $0 as? NSScrollView }.first!.documentView as! NSTableView
        let picker = view.tableView(table, viewFor: table.tableColumns[1], row: 0) as! NSPopUpButton
        picker.selectItem(at: 1)
        expectTrue(NSApp.sendAction(picker.action!, to: picker.target, from: picker))
        expectEqual(model.history.entries[1].folderID, model.history.folders[0].id)
        input.stringValue = "Web"
        press("Rename")
        let panel = HistoryPanelView(model: model)
        let header = panel.tableView(panel.table, viewFor: nil, row: 0) as! NSButton
        expectTrue(header.title.contains("Web"))
        header.performClick(nil)
        panel.searchField.stringValue = "example"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(panel.table.numberOfRows, 1)
        let target = ShortcutAction.folder(model.history.folders[0].id)
        let folderKey = view.subviews.compactMap { $0 as? NSButton }.last { $0.title == "Set shortcut…" }!
        folderKey.performClick(nil)
        model.shortcutInput?(.standard)
        expectNil(model.shortcuts[target])
        expectTrue(model.changeShortcut(.search, to: nil))
        folderKey.performClick(nil)
        model.shortcutInput?(.standard)
        expectEqual(model.shortcuts[target], .standard)
        expectTrue(model.editFolders { $0.saveFolder(id: model.history.folders[0].id, name: "Renamed") })
        let encoded = try JSONEncoder().encode(model.shortcuts)
        expectEqual(try JSONDecoder().decode(ShortcutSettings.self, from: encoded)[target], .standard)
        let legacy = try JSONDecoder().decode(ShortcutSettings.self, from: Data("{}".utf8))
        expectNil(legacy[target])
        press("Delete")
        expectNil(model.shortcuts[target])
        expectTrue(model.changeShortcut(.search, to: .standard))
        expectTrue(model.history.folders.isEmpty)
        expectTrue(model.history.entries[1].isFavorite)
        expectNil(model.history.entries[1].folderID)
        press("Set shortcut…")
        expectTrue(model.shortcutInput != nil)
        model.shortcutInput?(.standard)
        expectNil(model.shortcuts[.favorites])
        press("Set shortcut…")
        press("Press keys…")
        expectNil(model.shortcutInput)
        press("Clear")
        expectNil(model.shortcuts[.search])
        expectTrue(model.changeShortcut(.favorites, to: .standard))
        press("Restore default")
        expectNil(model.shortcuts[.search])
        let saved = try JSONEncoder().encode(model.shortcuts)
        expectEqual(try JSONDecoder().decode(ShortcutSettings.self, from: saved), model.shortcuts)
        expectTrue(model.changeShortcut(.favorites, to: nil))
        press("Restore default")
        expectEqual(model.shortcuts[.search], .standard)
        input.stringValue = "Private"
        press("Add")
        model.protect()
        expectTrue(model.history.folders.isEmpty)
        expectEqual(table.numberOfRows, 0)
        expectFalse(model.editFolders { $0.saveFolder(name: "Locked") })
    }
    func testStarMouseActionInWindow() {
        let model = ClipModel.demo()
        let panel = HistoryPanelView(model: model)
        let window = NSPanel(contentRect: panel.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = panel
        window.orderFront(nil)
        defer { window.close() }
        window.displayIfNeeded()
        panel.layoutSubtreeIfNeeded()
        let row = panel.table.view(atColumn: 0, row: 1, makeIfNecessary: true)!
        let button = row.subviews.compactMap { $0 as? NSButton }.first!
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        expectTrue(panel.hitTest(point) === button)
        window.sendEvent(mouse(.leftMouseDown))
        window.sendEvent(mouse(.leftMouseUp))
        expectTrue(model.history.entries[0].isFavorite)
        expectEqual(model.testBuffer, "")
        expectTrue(window.isVisible)
    }
    func testNativeMenuEmptyAndTruncation() {
        let model = ClipModel.demo(); model.clearHistory()
        let menu = MenuBarController(model: model).makeHistoryMenu()
        expectEqual(menu.items[0].title, "Your clippings will appear here...")
        expectFalse(menu.items[0].isEnabled)
        expectFalse(menu.items.contains { $0.title == "Clear Clippings" })
        expectEqual(MenuBarController.menuTitle(String(repeating: "a",count: 41)), String(repeating: "a",count: 40) + "...")
        expectEqual(MenuBarController.menuTitle("first\nsecond"), "first")
    }
    func testDeleteUsesDisplayedIdentityDuringNewCapture() {
        let model = ClipModel.demo()
        model.confirmBeforeDeleting = false
        let preferences = PreferencesWindowController(model: model)
        preferences.selectPane("Clips Management")
        let views = preferences.window!.contentView!.subviews
        let table = (views.compactMap { $0 as? NSScrollView }.first!.documentView as! NSTableView)
        let button = views.compactMap { $0 as? NSButton }.first { $0.title == "Delete" }!
        table.reloadData()
        let selected = model.history.entries[1].id
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        model.history.ingest(ClipEntry(text: "New synthetic row"))
        let expected = model.history.entries.filter { $0.id != selected }
        expectTrue(NSApp.sendAction(button.action!, to: button.target, from: button))
        expectEqual(model.history.entries, expected)
    }
    func testPreferencesLoadAndDeleteKeepBackendSafety() {
        let model = ClipModel.demo()
        let view = GeneralPreferencesView(model: model)
        expectEqual(view.frame.size, NSSize(width: 420,height: 230))
        expectEqual(view.remember.stringValue, "1000")
        expectEqual(view.display.stringValue, "1000")
        let preferences = PreferencesWindowController(model: model)
        preferences.selectPane("Clips Management")
        expectEqual(preferences.window?.contentView?.frame.size, NSSize(width: 420,height: 320))
        preferences.selectPane("Ignored Apps")
        expectEqual(preferences.window?.contentView?.frame.size, NSSize(width: 420,height: 320))
        preferences.selectPane("General")
        expectEqual(preferences.window?.contentView?.frame.size, NSSize(width: 420,height: 230))
        let id = model.history.entries[0].id
        model.deleteEntries(ids: [id]); expectFalse(model.history.entries.contains { $0.id == id })
        let live = ClipModel(isDemo: false, history: model.history)
        live.commit = { _ in false }
        let remaining = live.history.entries
        live.deleteEntries(ids: Set(remaining.map(\.id)))
        expectEqual(live.history.entries, remaining)
    }
}
