import Foundation
import Carbon
import AppKit
import ClipCopyCore
import ClipCopyUI
import ClipCopyNative

@MainActor final class AdapterTests: LocalTestCase {
    func testShortcutOpensOnlyUnlockedSearch() {
        _ = NSApplication.shared
        let model = ClipModel.demo()
        let menu = MenuBarController(model: model)
        menu.start()
        model.unavailable.insert(.search)
        menu.updateShortcutTip()
        model.unavailable.remove(.search)
        expectTrue(menu.statusButton?.toolTip?.contains("unavailable") == true)
        // Leave the installed app's V binding untouched.
        func binding(_ code: Int) -> KeyBinding {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control,.option,.command],
                                         timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: UInt16(code))!
            return KeyBinding(event: event)!
        }
        expectTrue(HistoryShortcut.install { menu.openFromShortcut($0) })
        defer { HistoryShortcut.stop() }
        model.replaceShortcut = { HistoryShortcut.replace($0, with: $1) }
        expectTrue(HistoryShortcut.replace(.search, with: binding(kVK_F19)))
        expectTrue(HistoryShortcut.replace(.favorites, with: binding(kVK_F18)))
        expectFalse(HistoryShortcut.replace(.search, with: binding(kVK_F18)))
        expectTrue(HistoryShortcut.replace(.search, with: binding(kVK_F17)))
        func send(_ number: UInt32) -> OSStatus {
            var event: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                              GetCurrentEventTime(), 0, &event) == noErr, let event else { fatalError() }
            defer { ReleaseEvent(event) }
            var id = EventHotKeyID(signature: 0x434C4350, id: number)
            precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           MemoryLayout<EventHotKeyID>.size, &id) == noErr)
            return SendEventToEventTarget(event, GetApplicationEventTarget())
        }
        func visiblePanel() -> HistoryPanelView? {
            NSApp.windows.filter { $0.isVisible }.compactMap { $0.contentView as? HistoryPanelView }.first
        }
        _ = send(42)
        expectNil(visiblePanel())
        expectEqual(send(1), noErr)
        guard let panel = visiblePanel() else { fatalError("Shortcut did not open search") }
        panel.searchField.stringValue = "Grusse"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(send(1), noErr)
        expectEqual(model.query, "Grusse")
        panel.activateSelection()
        expectEqual(model.testBuffer, "Grüße aus dem Testlabor\nZweite Zeile")
        model.toggleFavorite(id: model.history.entries[0].id)
        expectEqual(send(2), noErr)
        expectTrue(visiblePanel()?.favoritesOnly == true)
        expectEqual(visiblePanel()?.table.numberOfRows, 2)
        expectEqual(send(1), noErr)
        expectFalse(visiblePanel()!.favoritesOnly)
        expectTrue(model.editFolders { $0.saveFolder(name: "First") && $0.saveFolder(name: "Second") })
        let first = model.history.folders[0].id
        let second = model.history.folders[1].id
        let clip = model.history.entries[0].id
        expectTrue(model.editFolders { $0.moveFavorite(clip, to: first) })
        expectTrue(HistoryShortcut.replace(.folder(first), with: binding(kVK_F16)))
        expectFalse(HistoryShortcut.replace(.folder(second), with: binding(kVK_F16)))
        expectTrue(HistoryShortcut.replace(.folder(second), with: binding(kVK_F15)))
        expectEqual(send(3), noErr)
        expectEqual(panel.scope, .folder(first))
        expectEqual(panel.table.numberOfRows, 1)
        panel.searchField.stringValue = "example"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        expectEqual(panel.table.numberOfRows, 0)
        expectEqual(send(4), noErr)
        expectEqual(panel.scope, .folder(second))
        expectEqual(model.query, "")
        expectEqual(panel.table.numberOfRows, 0)
        expectTrue(HistoryShortcut.replace(.folder(first), with: nil))
        expectTrue(HistoryShortcut.replace(.folder(second), with: binding(kVK_F16)))
        expectTrue(HistoryShortcut.replace(.favorites, with: nil))
        model.protect()
        expectEqual(send(1), noErr)
        expectNil(visiblePanel())
    }
    func testOverlappingSessionHolds() {
        var protection = SessionProtection()
        expectFalse(protection.release(.sleep))
        protection.suspend(.screen)
        protection.suspend(.screen)
        protection.suspend(.sleep)
        protection.suspend(.session)
        expectFalse(protection.release(.sleep))
        expectFalse(protection.release(.session))
        expectTrue(protection.isBlocked)
        expectTrue(protection.release(.screen))
        expectFalse(protection.isBlocked)
        expectFalse(protection.release(.screen))
        protection.suspend(.sleep)
        protection.suspend(.screen)
        expectFalse(protection.release(.screen))
        expectTrue(protection.release(.sleep))
    }
    func testKeyboardSelectionMovesWithinFilteredResultsAndStopsAtEdges() {
        let model = ClipModel.demo()
        model.selectedID = nil
        model.moveSelection(by: 1)
        expectEqual(model.selectedID, model.visible.first?.id)
        model.moveSelection(by: 1)
        expectEqual(model.selectedID, model.visible[1].id)
        model.moveSelection(by: 99)
        expectEqual(model.selectedID, model.visible.last?.id)
        model.moveSelection(by: -99)
        expectEqual(model.selectedID, model.visible.first?.id)
        model.query = "kein-treffer-xyz"
        model.moveSelection(by: 1)
        expectNil(model.selectedID)
    }
    func testAlternativePlainTextRepresentationIsCaptured() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("Alternative synthetic text", forType: .init("public.plain-text"))
        expectTrue(board.writeObjects([item]))
        expectEqual(PasteboardAdapter(board: board).capture(policy: CapturePolicy(), activeID: "com.example.fixture", activeName: "Fixture", paused: false, locked: false, stillValid: { true }), "Alternative synthetic text")
    }
    func testInvalidDisplayLimitKeepsConfirmedSettings() {
        let model = ClipModel.demo()
        model.applySettings(store: "1000", display: "1001", excludedIDs: [], excludedNames: [])
        expectEqual(model.history.settings.displayLimit, 1000)
        expectFalse(model.message == "Einstellungen gespeichert.")
        model.applySettings(store: "10", display: "1000", excludedIDs: [], excludedNames: [])
        expectEqual(model.history.settings.storeLimit, 10)
        expectEqual(model.history.settings.displayLimit, 10)
    }
    func testNamedPasteboardRoundtripAndOwnCopiesAreIgnored() async throws {
        await MainActor.run {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let adapter = PasteboardAdapter(board: board)
            expectTrue(adapter.write("Synthetic äöü\nsecond line"))
            expectEqual(board.string(forType: .string), "Synthetic äöü\nsecond line")
            expectTrue(board.types?.contains(.init(CapturePolicy.ownedType)) == true)
            expectNil(adapter.capture(policy: CapturePolicy(), activeID: "com.example.fixture", activeName: "Fixture", paused: false, locked: false, stillValid: { true }))
        }
    }
    func testNamedPasteboardSensitiveAndChangingSourceAreRejected() async throws {
        await MainActor.run {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let adapter = PasteboardAdapter(board: board)
            let item = NSPasteboardItem()
            item.setString("Synthetic concealed fixture", forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            board.writeObjects([item])
            expectNil(adapter.capture(policy: CapturePolicy(), activeID: "com.example.fixture", activeName: "Fixture", paused: false, locked: false, stillValid: { true }))
            board.clearContents(); board.setString("Normal fixture", forType: .string)
            expectEqual(adapter.capture(policy: CapturePolicy(), activeID: "com.example.fixture", activeName: "Fixture", paused: false, locked: false, stillValid: { true }), "Normal fixture")
            expectNil(adapter.capture(policy: CapturePolicy(), activeID: "com.example.fixture", activeName: "Fixture", paused: false, locked: false, stillValid: { false }))
        }
    }
    func testDemoSelectionDeletedAndProtectedStateCannotCopy() async throws {
        await MainActor.run {
            let model = ClipModel.demo()
            model.query = "Grusse"; model.selectedID = model.visible.first?.id
            expectTrue(model.copySelected()); model.pasteTest()
            expectEqual(model.testResult, "Grüße aus dem Testlabor\nZweite Zeile")
            model.clearHistory()
            expectFalse(model.copySelected()); expectTrue(model.testBuffer.isEmpty)
            model.protect(); expectTrue(model.visible.isEmpty); expectFalse(model.copySelected())
        }
    }
}
