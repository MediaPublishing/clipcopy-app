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
    func testNativeMenuEmptyAndTruncation() {
        let model = ClipModel.demo(); model.clearHistory()
        let menu = MenuBarController(model: model).makeHistoryMenu()
        expectEqual(menu.items[0].title, "Your clippings will appear here...")
        expectFalse(menu.items[0].isEnabled)
        expectFalse(menu.items.contains { $0.title == "Clear Clippings" })
        expectEqual(MenuBarController.menuTitle(String(repeating: "a",count: 41)), String(repeating: "a",count: 40) + "...")
        expectEqual(MenuBarController.menuTitle("first\nsecond"), "first")
    }
    func testSearchMenuAndSourceSelectionPreserveOriginalText() {
        let entry = ClipEntry(text: "\n  \t\r\n  🧪 Draft\nSecond line", sourceName: "Test Editor")
        let model = ClipModel(isDemo: true, history: History(entries: [entry]))
        let menu = MenuBarController(model: model).makeHistoryMenu()
        expectEqual(menu.items[2].title, "🧪 Draft")
        expectEqual(menu.items.first { $0.title == "Search Clippings…" }?.keyEquivalent, "f")
        let panel = HistoryPanelView(model: model)
        panel.searchField.stringValue = "app:\"Test Editor\" Draft"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(panel.table.numberOfRows, 1)
        panel.activateSelection()
        expectEqual(model.testBuffer, entry.text)
        model.protect()
        panel.reload()
        expectEqual(panel.table.numberOfRows, 0)
        expectEqual(panel.searchField.stringValue, "")
        expectTrue(model.testBuffer.isEmpty)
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
