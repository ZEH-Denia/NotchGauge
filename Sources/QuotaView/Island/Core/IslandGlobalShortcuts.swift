import AppKit
import Carbon.HIToolbox

enum IslandShortcutAction: UInt32, CaseIterable {
    case toggle = 1, usage, nextRequest

    var keyCode: UInt32 {
        switch self {
        case .toggle: UInt32(kVK_ANSI_I)
        case .usage: UInt32(kVK_ANSI_U)
        case .nextRequest: UInt32(kVK_ANSI_A)
        }
    }

    static func matching(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Self? {
        guard flags.intersection([.control, .option, .command, .shift, .function]) == [.control, .option, .command]
        else { return nil }
        return allCases.first { $0.keyCode == UInt32(keyCode) }
    }

    var shortcut: String {
        switch self {
        case .toggle: "⌃⌥⌘I"
        case .usage: "⌃⌥⌘U"
        case .nextRequest: "⌃⌥⌘A"
        }
    }

    func title(copy: AppCopy) -> String {
        switch self {
        case .toggle: copy.text("展开或收起灵动岛", "Toggle island")
        case .usage: copy.text("查看用量", "Show usage")
        case .nextRequest: copy.text("下一项待确认任务", "Next pending task")
        }
    }
}

/// Register only the chosen chords. No keyboard monitor or Accessibility permission is needed.
@MainActor
final class IslandGlobalShortcuts {
    static let shared = IslandGlobalShortcuts()
    private static let signature: OSType = 0x4E474953 // NGIS
    private var handler: EventHandlerRef?
    private var registrations: [IslandShortcutAction: EventHotKeyRef] = [:]
    private var perform: ((IslandShortcutAction) -> Void)?

    private init() {}

    func register(_ actions: Set<IslandShortcutAction>, perform: @escaping (IslandShortcutAction) -> Void)
        -> Set<IslandShortcutAction> {
        for action in Set(registrations.keys).subtracting(actions) {
            if let ref = registrations.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
        }
        guard !actions.isEmpty else {
            removeHandler()
            return []
        }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                guard status == noErr else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    guard hotKey.signature == IslandGlobalShortcuts.signature, let action = IslandShortcutAction(rawValue: hotKey.id),
                          IslandGlobalShortcuts.shared.registrations[action] != nil else { return OSStatus(eventNotHandledErr) }
                    IslandGlobalShortcuts.shared.perform?(action)
                    return noErr
                }
            }, 1, &type, nil, &handler)
            guard status == noErr else { return actions }
        }
        self.perform = perform
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        for action in actions where registrations[action] == nil {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let status = RegisterEventHotKey(action.keyCode, modifiers, key, GetApplicationEventTarget(),
                                              OptionBits(kEventHotKeyExclusive), &ref)
            if status == noErr { registrations[action] = ref }
        }
        if registrations.isEmpty { removeHandler() }
        return actions.subtracting(registrations.keys)
    }

    // Events delivered directly to an app window can bypass Carbon. Reuse only
    // successfully registered shortcuts, including its privacy and conflict gates.
    func handleLocalKey(_ event: NSEvent) -> Bool {
        guard !registrations.isEmpty, let perform,
              let action = IslandShortcutAction.matching(keyCode: event.keyCode, flags: event.modifierFlags),
              registrations[action] != nil else { return false }
        if !event.isARepeat { perform(action) }
        return true
    }

    private func removeHandler() {
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        perform = nil
    }
}
