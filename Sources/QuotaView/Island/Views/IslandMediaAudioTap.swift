import Accelerate
import CoreAudio
import Foundation
import os

private let islandAudioLog = Logger(subsystem: "com.zeh.notchgauge.media", category: "CompactWaveform")

struct IslandMediaAudioTarget: Equatable, Sendable {
    let processIdentifier: pid_t?
    let bundleIdentifier: String?
}

enum IslandMediaAudioLevel {
    static func normalized(_ rms: Float) -> Float {
        guard rms.isFinite, rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 54) / 54))
    }

    static func matches(_ processBundle: String, playerBundle: String) -> Bool {
        let process = processBundle.lowercased()
        let player = playerBundle.lowercased()
        return process == player || process.hasPrefix(player + ".")
    }
}

@available(macOS 14.2, *)
actor IslandMediaAudioCapture {
    static let shared = IslandMediaAudioCapture()

    func watch(_ target: IslandMediaAudioTarget, onLevel: @MainActor @Sendable (Float) -> Void) async {
        // Playback can be published before Core Audio registers the player's process.
        guard let processes = await Self.waitForProcesses({ IslandMediaAudioDevice.processObjects(for: target) }),
              !Task.isCancelled else { return }
        let device = IslandMediaAudioDevice()
        defer { device.stop() }
        guard device.prepare(processes) else {
            islandAudioLog.notice("No capture device for the current player")
            return
        }
        for _ in 0..<20 where !device.isAlive {
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        guard device.isAlive, device.start() else { return }
        islandAudioLog.notice("Started compact waveform capture")
        var receivedAudio = false
        while !Task.isCancelled {
            let rms = device.readLevel()
            if !receivedAudio, rms > 0 {
                islandAudioLog.notice("Received player audio")
                receivedAudio = true
            }
            await onLevel(IslandMediaAudioLevel.normalized(rms))
            do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
        }
    }

    static func waitForProcesses(_ resolve: () -> Set<AudioObjectID>, interval: Duration = .seconds(1)) async -> Set<AudioObjectID>? {
        while !Task.isCancelled {
            let processes = resolve()
            if !processes.isEmpty { return processes }
            do { try await Task.sleep(for: interval) } catch { return nil }
        }
        return nil
    }
}

@available(macOS 14.2, *)
private final class IslandMediaAudioDevice {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?
    private var running = false
    private let level = OSAllocatedUnfairLock(initialState: Float.zero)

    func prepare(_ processes: Set<AudioObjectID>) -> Bool {
        let description = CATapDescription(monoMixdownOfProcesses: processes.sorted())
        description.name = "NotchGauge Current Media"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }

        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NotchGauge Current Media",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        var format = AudioStreamBasicDescription()
        guard Self.read(kAudioTapPropertyFormat, of: tap, into: &format),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device) == noErr else {
            stop()
            return false
        }
        let status = AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { [level] _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let buffer = buffers.first, let data = buffer.mData else { return }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
            guard count > 0 else { return }
            var square: Float = 0
            vDSP_measqv(data.assumingMemoryBound(to: Float.self), 1, &square, vDSP_Length(count))
            let rms = square.squareRoot()
            level.withLockIfAvailable { $0 = max($0, rms) }
        }
        guard status == noErr else { stop(); return false }
        return true
    }

    var isAlive: Bool {
        var value: UInt32 = 0
        return Self.read(kAudioDevicePropertyDeviceIsAlive, of: device, into: &value) && value != 0
    }

    func start() -> Bool {
        guard let callback else { return false }
        let status = AudioDeviceStart(device, callback)
        running = status == noErr
        if !running { islandAudioLog.error("Could not start compact audio tap (\(status, privacy: .public))") }
        return running
    }

    func readLevel() -> Float {
        level.withLock { stored in
            let reading = stored
            stored = 0
            return reading
        }
    }

    func stop() {
        if let callback {
            if running { AudioDeviceStop(device, callback) }
            AudioDeviceDestroyIOProcID(device, callback)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        callback = nil
        device = kAudioObjectUnknown
        tap = kAudioObjectUnknown
        running = false
    }

    static func processObjects(for target: IslandMediaAudioTarget) -> Set<AudioObjectID> {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var matches: Set<AudioObjectID> = []
        if var pid = target.processIdentifier, pid > 0 {
            var address = property(kAudioHardwarePropertyTranslatePIDToProcessObject)
            var object = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.stride)
            let status = AudioObjectGetPropertyData(
                system, &address, UInt32(MemoryLayout<pid_t>.stride), &pid, &size, &object
            )
            if status == noErr, object != kAudioObjectUnknown { matches.insert(object) }
        }

        guard let bundle = target.bundleIdentifier, !bundle.isEmpty else { return matches }
        var address = property(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return matches }
        let count = Int(size) / MemoryLayout<AudioObjectID>.stride
        guard count > 0 else { return matches }
        var processes = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        let status = processes.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr else { return matches }
        for process in processes.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride) {
            var identifier: CFString? = nil
            var isOutputRunning: UInt32 = 0
            guard read(kAudioProcessPropertyIsRunningOutput, of: process, into: &isOutputRunning),
                  isOutputRunning != 0,
                  read(kAudioProcessPropertyBundleID, of: process, into: &identifier),
                  let identifier = identifier as String?,
                  IslandMediaAudioLevel.matches(identifier, playerBundle: bundle) else { continue }
            matches.insert(process)
        }
        return matches
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, into value: inout T) -> Bool {
        var address = property(selector)
        var size = UInt32(MemoryLayout<T>.stride)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == noErr
        }
    }
}
