import AppKit
import ApplicationServices

struct IslandSystemMediaKey {
    enum Action { case increase, decrease, mute }
    let code: Int
    let kind: IslandSystemLevelKind
    let action: Action
    let pressed: Bool
    let repeating: Bool
    let canReplace: Bool
    let needsSingleDisplay: Bool
    private let fine: Bool

    init?(subtype: Int16, data: Int, flags: NSEvent.ModifierFlags) {
        guard subtype == 8 else { return nil }
        code = (data >> 16) & 0xffff
        let modifiers = flags.intersection([.option, .shift, .control, .command])
        needsSingleDisplay = (code == 2 || code == 3) && modifiers.contains(.command)
        switch code {
        case 0: (kind, action) = (.volume, .increase)
        case 1: (kind, action) = (.volume, .decrease)
        case 2: (kind, action) = (needsSingleDisplay ? .keyboardBacklight : .brightness, .increase)
        case 3: (kind, action) = (needsSingleDisplay ? .keyboardBacklight : .brightness, .decrease)
        case 7: (kind, action) = (.volume, .mute)
        case 21: (kind, action) = (.keyboardBacklight, .increase)
        case 22: (kind, action) = (.keyboardBacklight, .decrease)
        default: return nil
        }
        switch (data >> 8) & 0xff {
        case 0x0a: pressed = true
        case 0x0b: pressed = false
        default: return nil
        }
        repeating = data & 1 != 0
        let relevant = needsSingleDisplay ? modifiers.subtracting(.command) : modifiers
        fine = relevant == [.option, .shift] && action != .mute
        canReplace = relevant.isEmpty || fine
    }

    func nextLevel(after value: Double) -> Double {
        let steps: Double = fine ? 64 : 16
        let position = value * steps
        let nearest = position.rounded()
        // A driver's quantized level can sit just either side of an exact step.
        let anchor = abs(position - nearest) < 0.04 ? nearest : position
        let step = action == .increase ? floor(anchor) + 1 : ceil(anchor) - 1
        return min(1, max(0, step / steps))
    }
}

@MainActor
final class IslandSystemMediaKeyTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var consumed: Set<Int> = []
    private let adjust: (IslandSystemMediaKey) -> Bool

    init(adjust: @escaping (IslandSystemMediaKey) -> Bool) { self.adjust = adjust }

    func startIfNeeded() {
        if let port, CFMachPortIsValid(port) { return }
        stop()
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<IslandSystemMediaKeyTap>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { tap.handle(type, event: event) }
        }
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] {
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(1) << 14, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()) else { continue }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
                CFMachPortInvalidate(port)
                continue
            }
            self.port = port
            self.source = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return
        }
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
        consumed.removeAll()
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let original = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            consumed.removeAll()
            if let port, AXIsProcessTrusted() { CGEvent.tapEnable(tap: port, enable: true) }
            return original
        }
        guard type.rawValue == 14, let native = NSEvent(cgEvent: event),
              let key = IslandSystemMediaKey(subtype: native.subtype.rawValue, data: native.data1,
                flags: native.modifierFlags) else { return original }
        if !key.pressed { return consumed.remove(key.code) == nil ? original : nil }
        if key.action == .mute && key.repeating { return consumed.contains(key.code) ? nil : original }
        guard key.canReplace, adjust(key) else {
            consumed.remove(key.code)
            return original
        }
        consumed.insert(key.code)
        return nil
    }
}
