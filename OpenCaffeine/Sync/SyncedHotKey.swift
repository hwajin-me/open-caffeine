import Carbon.HIToolbox
import Combine

/// A hot key in the synced file: `{ "keyCode": 8, "modifiers": ["control", "option"] }`.
/// The same rules as the recorder in Settings, so a damaged file can't take over a
/// plain letter key on every app's keyboard.
struct SyncedHotKey: Equatable {
    private static let modifierNames: [(name: String, carbon: Int)] = [
        ("control", controlKey), ("option", optionKey), ("shift", shiftKey), ("command", cmdKey)
    ]
    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]

    let keyCode: Int
    let carbonModifiers: Int

    /// `nil` if the recorder wouldn't accept this combination.
    init?(keyCode: Int, carbonModifiers: Int) {
        // Function keys also come with a "function" flag that changes nothing.
        let modifiers = carbonModifiers & Self.modifierNames.reduce(0) { $0 | $1.carbon }
        guard (0...127).contains(keyCode),
              modifiers & ~shiftKey != 0 || Self.functionKeys.contains(keyCode) else { return nil }
        self.keyCode = keyCode
        self.carbonModifiers = modifiers
    }

    init?(json: JSONValue) {
        guard let object = json.objectValue,
              let keyCode = object["keyCode"]?.intValue,
              case .array(let names)? = object["modifiers"] else { return nil }
        var carbon = 0
        for name in names {
            guard let known = Self.modifierNames.first(where: { $0.name == name.stringValue }) else { return nil }
            carbon |= known.carbon
        }
        self.init(keyCode: keyCode, carbonModifiers: carbon)
    }

    var json: JSONValue {
        let names = Self.modifierNames.filter { carbonModifiers & $0.carbon != 0 }.map { JSONValue.string($0.name) }
        return .object(["keyCode": .int(keyCode), "modifiers": .array(names)])
    }
}

extension SyncedHotKey {
    /// Whether macOS uses this combination itself, so that it would never reach the app.
    /// People can change these shortcuts, so they differ between Macs.
    /// - Parameter systemHotKeys: The result of `CopySymbolicHotKeys`.
    func isTaken(by systemHotKeys: [[String: Any]]) -> Bool {
        systemHotKeys.contains { entry in
            guard entry[kHISymbolicHotKeyEnabled] as? Bool == true,
                  let keyCode = entry[kHISymbolicHotKeyCode] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers] as? Int else { return false }
            return SyncedHotKey(keyCode: keyCode, carbonModifiers: modifiers) == self
        }
    }
}

/// Where the hot key is kept. `nil` means there is none.
protocol HotKeyStoring {
    /// Fires after the hot key changed.
    var changes: AnyPublisher<Void, Never> { get }
    func hotKey() -> SyncedHotKey?
    /// Saves the new hot key and registers it with the system. Returns `false`, with the
    /// old one still working, if the new one can't be used on this Mac.
    func setHotKey(_ hotKey: SyncedHotKey?) -> Bool
}
