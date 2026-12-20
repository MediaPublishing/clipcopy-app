import AppKit

package enum ShortcutAction: Hashable {
    case search, favorites, folder(UUID)
    package static let globalActions: [Self] = [.search, .favorites]
    package var title: String {
        switch self {
        case .search: return "Search"
        case .favorites: return "Favorites"
        case .folder: return "Folder"
        }
    }
}

package struct KeyBinding: Codable, Equatable {
    package let keyCode: UInt32
    package let flags: UInt
    private let key: String
    package static let standard = KeyBinding(keyCode: 9, flags: [.control, .option, .command], key: "V")
    private init(keyCode: UInt32, flags: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.flags = flags.rawValue
        self.key = key
    }
    package init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection([.control,.option,.command,.shift])
        guard !mods.intersection([.control,.option,.command]).isEmpty else { return nil }
        let special: [UInt16:String] = [36:"↩",48:"⇥",49:"Space",51:"⌫",123:"←",124:"→",125:"↓",126:"↑",
            122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]
        let plain = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        guard let key = special[event.keyCode] ?? (plain.count == 1 && plain.rangeOfCharacter(from: .controlCharacters) == nil ? plain.uppercased() : nil) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), flags: mods, key: key)
    }
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.flags == rhs.flags
    }
    package var modifiers: NSEvent.ModifierFlags { .init(rawValue: flags) }
    @MainActor package var label: String {
        var current = key
        if key.count == 1, let code = UInt16(exactly: keyCode),
           let plain = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: false, keyCode: code)?.characters(byApplyingModifiers: []),
           plain.count == 1, plain.rangeOfCharacter(from: .controlCharacters) == nil,
           plain.rangeOfCharacter(from: .alphanumerics.union(.punctuationCharacters).union(.symbols)) != nil {
            current = plain.uppercased()
        }
        let symbols: [(NSEvent.ModifierFlags,String)] = [(.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map { $0.1 }.joined() + current
    }
}

package struct ShortcutSettings: Codable, Equatable {
    private var search: KeyBinding? = .standard
    private var favorites: KeyBinding?
    // Optional for settings saved before folder shortcuts. Never store folder names here.
    private var folders: [UUID: KeyBinding]?
    package init() {}
    package var actions: [ShortcutAction] {
        ShortcutAction.globalActions + (folders?.keys.map(ShortcutAction.folder) ?? [])
    }
    package subscript(action: ShortcutAction) -> KeyBinding? {
        get {
            switch action {
            case .search: return search
            case .favorites: return favorites
            case .folder(let id): return folders?[id]
            }
        }
        set {
            switch action {
            case .search: search = newValue
            case .favorites: favorites = newValue
            case .folder(let id):
                if folders == nil { folders = [:] }
                folders?[id] = newValue
                if folders?.isEmpty == true { folders = nil }
            }
        }
    }
}
