import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import Darwin
import OSLog

enum IslandSystemLevelKind: Hashable, Sendable {
    case volume, brightness, keyboardBacklight

    static func normalized(_ value: Double) -> Double? {
        value.isFinite ? min(1, max(0, value)) : nil
    }
}

struct IslandSystemLevel: Equatable, Sendable {
    let target: UInt64
    let value: Double
    var muted = false
    var displayValue: Double { muted ? 0 : value }

    func changed(from previous: Self?) -> Bool {
        guard let previous, previous.target == target else { return false }
        return abs(previous.displayValue - displayValue) >= 0.001 || previous.muted != muted
    }

    func adjustedVolume(using key: IslandSystemMediaKey) -> Self {
        if key.action == .mute { return .init(target: target, value: value, muted: !muted) }
        return .init(target: target, value: key.nextLevel(after: value))
    }
}

actor IslandSystemHardware {
    static let shared = IslandSystemHardware()

    private struct AudioGain {
        let address: AudioObjectPropertyAddress
        let value: Float
    }

    private typealias BrightnessGetter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias BrightnessSetter = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias BrightnessCapability = @convention(c) (CGDirectDisplayID) -> Bool
    // The display service changes the backlight without dispatching a system HUD event.
    private static let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_LAZY | RTLD_LOCAL)
    private static let getBrightness = displayServices.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: BrightnessGetter.self) }
    private static let setBrightness = displayServices.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: BrightnessSetter.self) }
    private static let canSetBrightness = displayServices.flatMap { dlsym($0, "DisplayServicesCanChangeBrightness") }
        .map { unsafeBitCast($0, to: BrightnessCapability.self) }
    private static let masterVolumeSelectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar]

    func brightness(on displayID: CGDirectDisplayID?) -> IslandSystemLevel? {
        Self.readBrightness(on: displayID)
    }

    private static func readBrightness(on displayID: CGDirectDisplayID?) -> IslandSystemLevel? {
        guard let displayID, CGDisplayIsActive(displayID) != 0, CGDisplayIsAsleep(displayID) == 0,
              let get = Self.getBrightness else { return nil }
        var raw: Float = 0
        guard get(displayID, &raw) == 0, let value = IslandSystemLevelKind.normalized(Double(raw)) else { return nil }
        return .init(target: UInt64(displayID), value: value)
    }

    static func adjustBrightness(on displayID: CGDirectDisplayID?, key: IslandSystemMediaKey) -> IslandSystemLevel? {
        guard let displayID, let set = setBrightness, canSetBrightness?(displayID) != false,
              let current = readBrightness(on: displayID) else { return nil }
        let next = key.nextLevel(after: current.value)
        if next == current.value { return current }
        guard set(displayID, Float(next)) == 0 else { return nil }
        return readBrightness(on: displayID) ?? .init(target: UInt64(displayID), value: next)
    }

    static func adjustVolume(_ key: IslandSystemMediaKey) -> IslandSystemLevel? {
        guard let device = defaultOutput(), let previous = volume(for: device) else { return nil }
        let next = previous.adjustedVolume(using: key)
        if next == previous { return previous }
        let muteAddress = outputProperty(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain)
        if next.value == previous.value {
            guard canWriteAudio(device, address: muteAddress),
                  writeAudio(device, address: muteAddress, value: UInt32(next.muted ? 1 : 0)) else { return nil }
            return volume(for: device) ?? next
        }

        let gains = writableGains(for: device)
        guard let maximum = gains.map(\.value).max() else { return nil }
        if previous.muted && !canWriteAudio(device, address: muteAddress) { return nil }

        for (index, gain) in gains.enumerated() {
            let balance = maximum > 0 ? gain.value / maximum : 1
            guard writeAudio(device, address: gain.address, value: Float(next.value) * balance) else {
                for changed in gains.prefix(index) { _ = writeAudio(device, address: changed.address, value: changed.value) }
                return nil
            }
        }
        if previous.muted && !writeAudio(device, address: muteAddress, value: UInt32(0)) {
            for gain in gains { _ = writeAudio(device, address: gain.address, value: gain.value) }
            return nil
        }
        return volume(for: device) ?? next
    }

    func watchVolume(_ receive: @escaping @MainActor @Sendable (IslandSystemLevel?, ContinuousClock.Instant) -> Void) async {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let queue = DispatchQueue(label: "com.zeh.notchgauge.system-volume")
        let listener: AudioObjectPropertyListenerBlock = { _, _ in signal.yield(()) }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var outputAddress = Self.outputDeviceProperty
        guard AudioObjectAddPropertyListenerBlock(system, &outputAddress, queue, listener) == noErr else { return }
        var output: AudioObjectID?
        var addresses: [AudioObjectPropertyAddress] = []

        defer {
            if let output {
                for var address in addresses { AudioObjectRemovePropertyListenerBlock(output, &address, queue, listener) }
            }
            AudioObjectRemovePropertyListenerBlock(system, &outputAddress, queue, listener)
            signal.finish()
        }

        signal.yield(())
        for await _ in changes {
            guard !Task.isCancelled else { return }
            let current = Self.defaultOutput()
            if current != output {
                if let output {
                    for var address in addresses { AudioObjectRemovePropertyListenerBlock(output, &address, queue, listener) }
                }
                output = current
                addresses = current.map { device in
                    Self.volumeAddresses(for: device).filter { candidate in
                        var address = candidate
                        return AudioObjectHasProperty(device, &address)
                            && AudioObjectAddPropertyListenerBlock(device, &address, queue, listener) == noErr
                    }
                } ?? []
            }
            let sampledAt = ContinuousClock.now
            await receive(current.flatMap(Self.volume(for:)), sampledAt)
        }
    }

    private static let outputDeviceProperty = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    private static func defaultOutput() -> AudioObjectID? {
        readAudio(AudioObjectID(kAudioObjectSystemObject), address: outputDeviceProperty,
            initial: AudioObjectID(kAudioObjectUnknown)).flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    private static func scalar(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Float? {
        readAudio(device, address: address, initial: Float(0))
            .flatMap { IslandSystemLevelKind.normalized(Double($0)).map(Float.init) }
    }

    private static func volumeValue(for device: AudioObjectID) -> Double? {
        let main = kAudioObjectPropertyElementMain
        let master = masterVolumeSelectors.lazy.compactMap { scalar(device, outputProperty($0, element: main)) }.first
        let value = master ?? stereoChannels(for: device).compactMap {
            scalar(device, outputProperty(kAudioDevicePropertyVolumeScalar, element: $0))
        }.max()
        return value.map(Double.init)
    }

    private static func volume(for device: AudioObjectID) -> IslandSystemLevel? {
        guard let value = volumeValue(for: device) else { return nil }
        let muteAddress = outputProperty(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain)
        let muted = readAudio(device, address: muteAddress, initial: UInt32(0)) == 1
        return .init(target: UInt64(device), value: value, muted: muted)
    }

    private static func writableGains(for device: AudioObjectID) -> [AudioGain] {
        func gain(_ address: AudioObjectPropertyAddress) -> AudioGain? {
            guard canWriteAudio(device, address: address), let value = scalar(device, address) else { return nil }
            return .init(address: address, value: value)
        }
        for selector in masterVolumeSelectors {
            if let main = gain(outputProperty(selector, element: kAudioObjectPropertyElementMain)) { return [main] }
        }
        let channels = stereoChannels(for: device)
        let gains = channels.compactMap { gain(outputProperty(kAudioDevicePropertyVolumeScalar, element: $0)) }
        return gains.count == channels.count ? gains : []
    }

    private static func volumeAddresses(for device: AudioObjectID) -> [AudioObjectPropertyAddress] {
        let channels = stereoChannels(for: device).filter { $0 != kAudioObjectPropertyElementMain }
        let main = Self.masterVolumeSelectors.map { outputProperty($0, element: kAudioObjectPropertyElementMain) }
        let perChannel = channels.flatMap { channel in
            [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute].map { outputProperty($0, element: channel) }
        }
        return main + [outputProperty(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain)] + perChannel
    }

    private static func stereoChannels(for device: AudioObjectID) -> [AudioObjectPropertyElement] {
        var address = outputProperty(kAudioDevicePropertyPreferredChannelsForStereo, element: kAudioObjectPropertyElementMain)
        var elements: [UInt32] = [1, 2]
        var size = UInt32(2 * MemoryLayout<UInt32>.size)
        let status = elements.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(Set(elements)).sorted() : [1, 2]
    }

    private static func outputProperty(_ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private static func readAudio<T>(_ device: AudioObjectID, address: AudioObjectPropertyAddress, initial: T) -> T? {
        var address = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    private static func writeAudio<T>(_ device: AudioObjectID, address: AudioObjectPropertyAddress, value: T) -> Bool {
        var address = address, value = value
        return withUnsafeBytes(of: &value) {
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32($0.count), $0.baseAddress!) == noErr
        }
    }

    private static func canWriteAudio(_ device: AudioObjectID, address: AudioObjectPropertyAddress) -> Bool {
        var address = address, settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }
}

@MainActor
final class IslandSystemControls: ObservableObject {
    private static let logger = Logger(subsystem: "com.zeh.notchgauge.island", category: "SystemHUD")
    struct Feedback: Equatable {
        let kind: IslandSystemLevelKind
        let value: Double
        let muted: Bool
    }

    @Published private(set) var feedback: Feedback?
    private var displayID: CGDirectDisplayID?
    private var brightnessRevision = 0
    private var lastVolumeCommand: ContinuousClock.Instant?
    private var lastLevels: [IslandSystemLevelKind: IslandSystemLevel] = [:]
    private var feedbackDismissal: Task<Void, Never>?
    private var watchID = 0

    func setDisplay(_ id: CGDirectDisplayID?) {
        guard id != displayID else { return }
        displayID = id
        brightnessRevision &+= 1
        lastLevels[.brightness] = nil
        if feedback?.kind == .brightness { feedback = nil }
    }

    func watch() async {
        guard !Task.isCancelled else { return }
        watchID &+= 1
        let id = watchID
        lastLevels.removeAll()
        feedback = nil
        feedbackDismissal?.cancel()

        async let volume: Void = IslandSystemHardware.shared.watchVolume { [weak self] level, sampledAt in
            guard let self, lastVolumeCommand.map({ sampledAt >= $0 }) != false else { return }
            receive(level, kind: .volume, from: id)
        }
        await watchBacklights(from: id)
        await volume
        if watchID == id {
            feedbackDismissal?.cancel()
            feedback = nil
        }
    }

    func watchMediaKeys(while canPresent: @escaping @MainActor () -> Bool,
                        confirmVisibility: @escaping @MainActor () -> Bool) async {
        let tap = IslandSystemMediaKeyTap { [weak self] key in
            guard let self, canPresent(), Self.isUnlockedConsole, confirmVisibility() else { return false }
            if key.needsSingleDisplay {
                var count: UInt32 = 0
                // Command–brightness is also a system display shortcut on multi-display setups.
                guard CGGetActiveDisplayList(0, nil, &count) == .success, count == 1 else { return false }
            }
            let level: IslandSystemLevel?
            switch key.kind {
            case .volume:
                level = IslandSystemHardware.adjustVolume(key)
                if level != nil { lastVolumeCommand = .now }
            case .brightness:
                level = IslandSystemHardware.adjustBrightness(on: displayID, key: key)
                if level != nil { brightnessRevision &+= 1 }
            case .keyboardBacklight:
                level = IslandKeyboardBacklight.shared?.adjust(key)
            }
            guard let level else { return false }
            lastLevels[key.kind] = level
            show(level, kind: key.kind)
            return true
        }
        defer { tap.stop() }
        var previousAuthorization: Bool?
        while !Task.isCancelled {
            let authorized = AXIsProcessTrusted()
            if authorized != previousAuthorization {
                Self.logger.notice("Media key Accessibility authorized: \(authorized, privacy: .public)")
                previousAuthorization = authorized
            }
            if canPresent() && authorized { tap.startIfNeeded() }
            else { tap.stop() }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private static var isUnlockedConsole: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session[kCGSessionOnConsoleKey as String] as? Bool == true
            && session[kCGSessionLoginDoneKey as String] as? Bool == true
            && session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    private func watchBacklights(from id: Int) async {
        while !Task.isCancelled && id == watchID {
            let screen = displayID
            let revision = brightnessRevision
            let level = await IslandSystemHardware.shared.brightness(on: screen)
            guard !Task.isCancelled else { return }
            if revision == brightnessRevision { receive(level, kind: .brightness, from: id) }
            receive(IslandKeyboardBacklight.shared?.read(), kind: .keyboardBacklight, from: id)
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
    }

    private func receive(_ level: IslandSystemLevel?, kind: IslandSystemLevelKind, from id: Int) {
        guard id == watchID, !Task.isCancelled else { return }
        let previous = lastLevels[kind]
        lastLevels[kind] = level
        guard let level, level.changed(from: previous) else { return }
        show(level, kind: kind)
    }

    private func show(_ level: IslandSystemLevel, kind: IslandSystemLevelKind) {
        feedback = .init(kind: kind, value: level.displayValue, muted: level.muted)
        feedbackDismissal?.cancel()
        feedbackDismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            self?.feedback = nil
        }
    }
}
