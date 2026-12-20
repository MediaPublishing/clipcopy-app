import Carbon

/// A single system registration. No keyboard event tap or global key monitor.
@MainActor package enum HistoryShortcut {
    private static var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var action: (() -> Void)?
    private static let identifier = EventHotKeyID(signature: 0x434C4350, id: 1)

    package static func start(keyCode: UInt32 = UInt32(kVK_ANSI_V), action callback: @escaping () -> Void) -> Bool {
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
        guard RegisterEventHotKey(keyCode, UInt32(controlKey | optionKey | cmdKey),
                                  identifier, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &hotKey) == noErr else {
            stop()
            return false
        }
        action = callback
        return true
    }

    private static func dispatch(_ id: EventHotKeyID) -> OSStatus {
        guard id.signature == identifier.signature, id.id == identifier.id, let action else {
            return OSStatus(eventNotHandledErr)
        }
        action()
        return noErr
    }

    package static func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        action = nil
    }
}
