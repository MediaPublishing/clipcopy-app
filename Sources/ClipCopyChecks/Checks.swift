import AppKit
import SwiftUI
import ClipCopyCore
import ClipCopyUI
import ClipCopyNative

@main struct Checks {
    @MainActor static func main() throws {
        if CommandLine.arguments.contains("--benchmark-search") {
            let entries = (0..<1000).map { i -> ClipEntry in
                let prefix = "Projekt \(i) "
                let length = i < 576 ? 1049 : 1048
                return ClipEntry(text: prefix + String(repeating: "a", count: length - prefix.utf8.count))
            }
            let history = History(entries: entries)
            var milliseconds: [Double] = []
            for i in 0..<30 {
                let start = DispatchTime.now().uptimeNanoseconds
                _ = history.visibleEntries(query: i.isMultiple(of: 2) ? "Projekt" : "kein-treffer-\(i)").count
                milliseconds.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            let p95 = milliseconds.sorted()[28]
            let bytes = entries.reduce(0) { $0 + $1.text.utf8.count }
            print("{\"entries\":1000,\"textBytes\":\(bytes),\"searches\":30,\"p95Milliseconds\":\(p95),\"syntheticOnly\":true}")
            exit(p95 < 100 ? 0 : 1)
        }
        if CommandLine.arguments.contains("--foreign-key-probe") {
            do { _ = try KeyStore.load(); print("{\"foreignKeyDenied\":false}"); exit(1) }
            catch { print("{\"foreignKeyDenied\":true}"); return }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let model = ClipModel.demo()
        if CommandLine.arguments.contains("--verify-recorder") {
            let previous = NSWorkspace.shared.frontmostApplication
            defer { previous?.activate(options: []) }
            let preferences = PreferencesWindowController(model: model)
            preferences.selectPane("Organize")
            DispatchQueue.main.async {
                preferences.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let window = preferences.window!
                    defer { window.close() }
                    let view = window.contentView as! OrganizeView
                    let recorder = view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Set shortcut…" }!
                    precondition(window.isKeyWindow, "Recorder test needs a focused window")
                    recorder.performClick(nil)
                    precondition(model.shortcutInput != nil, "Recorder must arm")
                    @MainActor func send(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) {
                        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                    context: nil, characters: "f", charactersIgnoringModifiers: "f",
                                                    isARepeat: false, keyCode: code)!
                        app.sendEvent(event)
                    }
                    send(3, [])
                    precondition(model.shortcutInput != nil)
                    send(3, [.control, .option])
                    precondition(model.shortcuts[.favorites]?.keyCode == 3)
                    precondition(model.shortcuts[.search] == .standard)
                    recorder.performClick(nil)
                    send(53, [])
                    precondition(model.shortcutInput == nil && model.shortcuts[.favorites]?.keyCode == 3)
                    precondition(model.editFolders { $0.saveFolder(name: "Example") })
                    let target = ShortcutAction.folder(model.history.folders[0].id)
                    let folder = view.subviews.compactMap { $0 as? NSButton }.last { $0.title == "Set shortcut…" }!
                    folder.performClick(nil)
                    send(3, [.control, .option, .shift])
                    precondition(model.shortcuts[target]?.keyCode == 3)
                    folder.performClick(nil)
                    send(3, [.control, .option])
                    precondition(model.shortcuts[target]?.modifiers.contains(.shift) == true)
                    print("Folder recording and conflict handling passed.")
                    print("Recorder passed: unmodified input rejected, shortcut set and Escape preserved it.")
                    app.stop(nil)
                    app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                                     timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
                }
            }
            app.run()
            return
        }
        model.query = "Grusse"
        precondition(model.visible.count == 1)
        model.selectedID = model.visible.first?.id
        precondition(model.copySelected())
        model.pasteTest()
        precondition(model.testResult == "Grüße aus dem Testlabor\nZweite Zeile")
        model.query = ""
        model.setPaused(false); precondition(!model.paused)
        model.setPaused(true); precondition(model.paused)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let adapter = PasteboardAdapter(board: board)
        precondition(adapter.write("Synthetische Kopie äöü"))
        precondition(board.string(forType: .string) == "Synthetische Kopie äöü")
        precondition(adapter.capture(policy: CapturePolicy(), activeID: "com.example.Editor", activeName: "Editor", paused: false, locked: false, stillValid: { true }) == nil)
        board.clearContents(); board.setString("Synthetischer neuer Text", forType: .string)
        precondition(adapter.capture(policy: CapturePolicy(), activeID: "com.example.Editor", activeName: "Editor", paused: false, locked: false, stillValid: { true }) == "Synthetischer neuer Text")
        precondition(adapter.capture(policy: CapturePolicy(), activeID: "com.example.Editor", activeName: "Editor", paused: false, locked: false, stillValid: { false }) == nil)
        if let at = CommandLine.arguments.firstIndex(of: "--screenshots"), CommandLine.arguments.count > at+1 {
            let directory = URL(fileURLWithPath: CommandLine.arguments[at+1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for theme in ["light","dark"] {
                let preview = ClipModel.demo()
                preview.toggleFavorite(id: preview.history.entries[0].id)
                let link = preview.history.entries[1].id
                preview.toggleFavorite(id: link)
                _ = preview.editFolders { $0.saveFolder(name: "Links") && $0.saveFolder(name: "Prompts") }
                let links = preview.history.folders[0].id
                _ = preview.editFolders { $0.moveFavorite(link, to: links) }
                let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                                           timestamp: 0, windowNumber: 0, context: nil, characters: "l",
                                           charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 37)!
                precondition(preview.changeShortcut(.folder(links), to: KeyBinding(event: key)))
                let organizer = OrganizeView(model: preview)
                try render(organizer, dark: theme == "dark", to: directory.appendingPathComponent("organize-\(theme).png"))
                preview.history.ingest(ClipEntry(text: "Review notes", createdAt: Date().addingTimeInterval(-86400)))
                preview.selectedID = nil
                let history = HistoryPanelView(model: preview)
                try render(history, dark: theme == "dark", to: directory.appendingPathComponent("clipcopy-popup-\(theme).png"))
                let tall = HistoryPanelView(model: preview)
                tall.scope = .folder(links)
                tall.reload()
                tall.setFrameSize(NSSize(width: 600, height: 460))
                try render(tall, dark: theme == "dark", to: directory.appendingPathComponent("clipcopy-popup-tall-\(theme).png"))
                let general = GeneralPreferencesView(model: model)
                try render(general, dark: theme == "dark", to: directory.appendingPathComponent("clipcopy-general-\(theme).png"))
                let preferences = PreferencesWindowController(model: model)
                for (pane,file) in [("Clips Management","clips"),("Ignored Apps","ignored-apps"),("About","about")] {
                    preferences.selectPane(pane)
                    if let view = preferences.window?.contentView {
                        try render(view, dark: theme == "dark", to: directory.appendingPathComponent("clipcopy-\(file)-\(theme).png"))
                    }
                }
            }
        }
        print("{\"demoFlow\":true,\"namedPasteboard\":true,\"realClipboardRead\":false}")
    }
    @MainActor private static func render(_ view: NSView, dark: Bool, to url: URL) throws {
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
        window.close()
    }
}
