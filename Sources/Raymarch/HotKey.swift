import Carbon
import RaymarchCore

/// A system-wide hotkey via Carbon, which needs no accessibility permission.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static var actions: [UInt32: () -> Void] = [:]
    private static var releases: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false
    /// Hotkeys currently held down. Holding a hotkey makes the system repeat its press events;
    /// only the first press of each hold runs the action, so the panel doesn't flicker open and shut.
    private static var held: Set<UInt32> = []
    /// A hotkey is held down now.
    static var anyHeld: Bool { !held.isEmpty }

    /// `release` runs when the key is let go after a press that ran `action`.
    init?(combo: KeyCombo, release: (() -> Void)? = nil, action: @escaping () -> Void) {
        HotKey.installHandler()
        id = HotKey.nextID
        HotKey.nextID += 1
        var mods: UInt32 = 0
        if combo.modifiers.contains(.command) { mods |= UInt32(cmdKey) }
        if combo.modifiers.contains(.option) { mods |= UInt32(optionKey) }
        if combo.modifiers.contains(.control) { mods |= UInt32(controlKey) }
        if combo.modifiers.contains(.shift) { mods |= UInt32(shiftKey) }
        let hotKeyID = EventHotKeyID(signature: OSType(0x524D_4348), id: id) // 'RMCH'
        let status = RegisterEventHotKey(UInt32(combo.keyCode), mods, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return nil }
        HotKey.actions[id] = action
        HotKey.releases[id] = release
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                let id = hotKeyID.id
                if !pressed {
                    if HotKey.held.remove(id) != nil { HotKey.releases[id]?() }
                    return
                }
                guard HotKey.held.insert(id).inserted else { return } // a repeat while held
                HotKey.actions[id]?()
            }
            return noErr
        }, specs.count, &specs, nil, nil)
        handlerInstalled = true
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        let id = self.id
        MainActor.assumeIsolated {
            _ = HotKey.actions.removeValue(forKey: id)
            _ = HotKey.releases.removeValue(forKey: id)
            HotKey.held.remove(id)
        }
    }
}
