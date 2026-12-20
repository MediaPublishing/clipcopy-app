import Carbon
import AppKit
import ClipCopyUI

/// App-scoped system registrations. No keyboard event tap or global key monitor.
@MainActor package enum HistoryShortcut {
    private static var keys: [ShortcutAction:EventHotKeyRef] = [:]
    private static var bindings: [ShortcutAction:KeyBinding] = [:]
    private static var folderIDs: [UUID: UInt32] = [:]
    private static var nextID: UInt32 = 3
    private static var handler: EventHandlerRef?
    private static var action: ((ShortcutAction) -> Void)?
    private static let identifier = EventHotKeyID(signature: 0x434C4350, id: 1)

    package static func install(_ callback: @escaping (ShortcutAction) -> Void) -> Bool {
        guard handler == nil else { return false }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else {
                return OSStatus(eventNotHandledErr)
            }
            return MainActor.assumeIsolated { HistoryShortcut.dispatch(id) }
        }, 1, &type, nil, &handler)
        guard status == noErr else { return false }
        action = callback
        return true
    }

    package static func replace(_ target: ShortcutAction, with binding: KeyBinding?) -> Bool {
        guard handler != nil else { return false }
        if bindings[target] == binding { return true }
        if let binding {
            guard !bindings.values.contains(binding) else { return false }
            var modifiers: UInt32 = 0
            if binding.modifiers.contains(.control) { modifiers |= UInt32(controlKey) }
            if binding.modifiers.contains(.option) { modifiers |= UInt32(optionKey) }
            if binding.modifiers.contains(.command) { modifiers |= UInt32(cmdKey) }
            guard modifiers != 0 else { return false }
            if binding.modifiers.contains(.shift) { modifiers |= UInt32(shiftKey) }
            let number: UInt32
            switch target {
            case .search: number = 1
            case .favorites: number = 2
            case .folder(let folder):
                number = folderIDs[folder] ?? nextID
                if number == nextID { nextID += 1 }
            }
            let id = EventHotKeyID(signature: identifier.signature, id: number)
            var fresh: EventHotKeyRef?
            guard RegisterEventHotKey(binding.keyCode, modifiers, id, GetApplicationEventTarget(),
                                      UInt32(kEventHotKeyExclusive), &fresh) == noErr, let fresh else { return false }
            if let old = keys[target], UnregisterEventHotKey(old) != noErr {
                UnregisterEventHotKey(fresh)
                return false
            }
            keys[target] = fresh
            if case .folder(let folder) = target { folderIDs[folder] = number }
        } else {
            if let old = keys[target], UnregisterEventHotKey(old) != noErr { return false }
            keys[target] = nil
            if case .folder(let folder) = target { folderIDs[folder] = nil }
        }
        bindings[target] = binding
        return true
    }

    private static func dispatch(_ id: EventHotKeyID) -> OSStatus {
        let target: ShortcutAction?
        switch id.id {
        case 1: target = .search
        case 2: target = .favorites
        default: target = folderIDs.first { $0.value == id.id }.map { .folder($0.key) }
        }
        guard id.signature == identifier.signature, let target, keys[target] != nil, let action else {
            return OSStatus(eventNotHandledErr)
        }
        action(target)
        return noErr
    }

    package static func stop() {
        for key in keys.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        keys.removeAll()
        folderIDs.removeAll()
        bindings.removeAll()
        handler = nil
        action = nil
    }
}
