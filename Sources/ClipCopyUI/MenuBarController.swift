import AppKit
import Combine

private final class HistoryWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor public final class MenuBarController: NSObject, NSWindowDelegate, NSMenuDelegate {
    private let model: ClipModel
    private var statusItem: NSStatusItem!
    private var popup: NSPanel!
    private var panel: HistoryPanelView!
    private var preferences: PreferencesWindowController!
    private var localMonitor: Any?
    private var layoutChange: AnyCancellable?
    private var observation: AnyCancellable?
    private let currentEvent: () -> NSEvent?
    package var statusButton: NSStatusBarButton? { statusItem?.button }
    public convenience init(model: ClipModel) {
        self.init(model: model, currentEvent: { NSApp.currentEvent })
    }
    package init(model: ClipModel, currentEvent: @escaping () -> NSEvent?) {
        self.model = model
        self.currentEvent = currentEvent
        super.init()
    }
    public func start(showImmediately: Bool = false) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "ClipCopy")
            button.toolTip = "ClipCopy · Option-click (⌥) to search clippings"
            button.target = self; button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popup = HistoryWindow(contentRect: NSRect(x: 0,y: 0,width: 600,height: 325), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        popup.isReleasedWhenClosed = false; popup.delegate = self
        popup.level = .popUpMenu; popup.hasShadow = true
        panel = HistoryPanelView(model: model) { [weak self] in self?.popup.close() }
        popup.contentView = panel
        preferences = PreferencesWindowController(model: model)
        observation = model.$locked.sink { [weak self] locked in
            guard locked, let self else { return }
            self.statusItem.menu?.cancelTracking()
            self.popup.orderOut(nil)
            self.preferences.window?.orderOut(nil)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popup.isKeyWindow else { return event }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
               let chars = event.charactersIgnoringModifiers, let number = Int(chars), (1...9).contains(number),
               self.panel.activateRow(number - 1) { return nil }
            return event
        }
        layoutChange = NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateShortcutTip() }
        if showImmediately { showHistory() }
    }
    @objc private func statusClicked() {
        if let event = currentEvent(), event.type == .leftMouseUp, event.modifierFlags.contains(.option) {
            showHistory()
        } else {
            showMenu()
        }
    }
    package func updateShortcutTip() {
        var tips = ["ClipCopy", "⌥-click to search"]
        for action in ShortcutAction.globalActions {
            if let binding = model.shortcuts[action] {
                tips.append(action.title + " " + binding.label + (model.unavailable.contains(action) ? " unavailable" : ""))
            }
        }
        statusButton?.toolTip = tips.joined(separator: " · ")
    }
    package func openFromShortcut(_ target: ShortcutAction = .search) {
        guard !model.locked, statusItem.menu == nil, NSApp.modalWindow == nil else { return }
        if let input = model.shortcutInput {
            if let key = model.shortcuts[target] { input(key) }
            return
        }
        if case .folder(let id) = target, !model.history.folders.contains(where: { $0.id == id }) { return }
        if popup.isVisible && panel.scope == target {
            popup.makeKeyAndOrderFront(nil)
            popup.makeFirstResponder(panel.searchField)
        } else {
            showHistory(scope: target)
        }
    }
    package func showHistory(scope: ShortcutAction = .search) {
        panel.scope = scope
        if model.locked {
            model.retryOpen?()
            if model.locked { showFailure(); return }
        }
        model.query = ""; model.selectedID = nil; panel.reload()
        if panel.table.numberOfRows > 0 { panel.table.scrollRowToVisible(0) }
        if let button = statusButton, let statusWindow = button.window,
           let visible = (statusWindow.screen ?? NSScreen.main)?.visibleFrame {
            let anchor = statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let x = min(max(anchor.midX - 300, visible.minX), visible.maxX - 600)
            popup.setFrameOrigin(NSPoint(x: x, y: anchor.minY - 325))
        } else { popup.center() }
        popup.makeKeyAndOrderFront(nil); popup.makeFirstResponder(panel.searchField)
    }
    public func windowWillClose(_ notification: Notification) {
        model.query = ""
        model.selectedID = nil
        panel.searchField.stringValue = ""
    }
    public func windowDidResignKey(_ notification: Notification) { if popup.isVisible { popup.close() } }
    public func makeHistoryMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        let entries = model.visible
        if !entries.isEmpty {
            let title = NSMenuItem(title: "Select the clip you want to add to your clipboard", action: nil, keyEquivalent: "")
            title.isEnabled = false; menu.addItem(title); menu.addItem(.separator())
            for (index,entry) in entries.enumerated() {
                let item = NSMenuItem(title: Self.menuTitle(entry.text), action: #selector(copyMenuEntry(_:)), keyEquivalent: index < 9 ? String(index + 1) : "")
                item.target = self; item.representedObject = entry.id; item.toolTip = entry.text
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let clear = NSMenuItem(title: "Clear Clippings", action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self; menu.addItem(clear)
        } else {
            let empty = NSMenuItem(title: "Your clippings will appear here...", action: nil, keyEquivalent: "")
            empty.isEnabled = false; menu.addItem(empty)
        }
        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Preferences...", action: #selector(openPreferences), keyEquivalent: ",")
        prefs.target = self; menu.addItem(prefs)
        menu.addItem(.separator())
        for name in ["Customer Support", "Join Mailing List", "Rate App"] {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: ""); item.isEnabled = false; menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        return menu
    }
    public static func menuTitle(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).first ?? ""
        return line.count > 40 ? String(line.prefix(40)) + "..." : line
    }
    @objc private func copyMenuEntry(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        model.selectedID = id
        if !model.copySelected() { showFailure() }
    }
    private func showMenu() {
        if model.locked {
            model.retryOpen?()
            if model.locked { showFailure(); return }
        }
        model.query = ""
        statusItem.menu = makeHistoryMenu(); statusItem.button?.performClick(nil); statusItem.menu = nil
    }
    @objc private func openPreferences() { preferences.show() }
    @objc private func clearHistory() {
        let alert = NSAlert(); alert.messageText = "Clear Clippings"
        alert.informativeText = "Click the Clear button if you want to delete all recorded clippings, including favorites."
        alert.addButton(withTitle: "Clear"); alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.clearHistory() }
    }
    @objc private func quitApp() { NSApp.terminate(nil) }
    private func showFailure() {
        let alert = NSAlert(); alert.messageText = "ClipCopy"; alert.informativeText = model.message
        alert.addButton(withTitle: "OK"); alert.runModal()
    }
}
