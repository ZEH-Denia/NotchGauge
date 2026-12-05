import Foundation
import Darwin
import ObjectiveC

@MainActor
final class IslandKeyboardBacklight {
    static let shared = IslandKeyboardBacklight()

    private typealias IDs = @convention(c) (NSObject, Selector) -> Unmanaged<NSArray>?
    private typealias Getter = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias Setter = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
    private typealias Saturation = @convention(c) (NSObject, Selector, UInt64) -> Bool

    private static let idsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")
    private static let saturationSelector = NSSelectorFromString("isBacklightSaturatedOnKeyboard:")
    private let client: NSObject
    private let copyIDs: IDs
    private let get: Getter
    private let set: Setter
    private let saturated: Saturation?

    private init?() {
        // Load only the backlight service. The selected channel comes from macOS, never a fixed hardware ID.
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY | RTLD_LOCAL) != nil,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              let ids = class_getInstanceMethod(type, Self.idsSelector),
              let get = class_getInstanceMethod(type, Self.getSelector),
              let set = class_getInstanceMethod(type, Self.setSelector) else { return nil }
        client = type.init()
        copyIDs = unsafeBitCast(method_getImplementation(ids), to: IDs.self)
        self.get = unsafeBitCast(method_getImplementation(get), to: Getter.self)
        self.set = unsafeBitCast(method_getImplementation(set), to: Setter.self)
        saturated = class_getInstanceMethod(type, Self.saturationSelector)
            .map { unsafeBitCast(method_getImplementation($0), to: Saturation.self) }
    }

    func read() -> IslandSystemLevel? {
        guard let channels = copyIDs(client, Self.idsSelector)?.takeRetainedValue() as? [NSNumber],
              channels.count == 1, let id = channels.first?.uint64Value,
              let value = IslandSystemLevelKind.normalized(Double(get(client, Self.getSelector, id))) else { return nil }
        return .init(target: id, value: value)
    }

    func adjust(_ key: IslandSystemMediaKey) -> IslandSystemLevel? {
        guard let current = read(), saturated?(client, Self.saturationSelector, current.target) != true else { return nil }
        let next = key.nextLevel(after: current.value)
        if next == current.value { return current }
        guard set(client, Self.setSelector, Float(next), current.target) else { return nil }
        return read() ?? .init(target: current.target, value: next)
    }
}
