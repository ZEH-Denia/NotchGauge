import AppKit
import Foundation
import ImageIO
import SwiftUI

struct IslandMediaTrack: Decodable, Equatable, Sendable {
    private static let musicAppBundles: Set<String> = [
        "com.apple.music", "com.spotify.client", "com.netease.163music",
        "com.tencent.qqmusicmac", "com.amazon.music", "com.tidal.desktop",
        "sh.cider.genten.mac", "tv.plex.plexamp", "com.roon.roon",
        "com.audirvana.audirvana-studio", "com.vox.vox", "com.coppertino.vox"
    ]

    let title: String
    let artist: String?
    let playing: Bool?
    let processIdentifier: pid_t?
    let bundleIdentifier: String?
    let parentApplicationBundleIdentifier: String?
    let artworkData: String?

    private var musicAppBundle: String? {
        let source = bundleIdentifier?.lowercased()
        if let source, Self.musicAppBundles.contains(source) { return source }
        guard let parent = parentApplicationBundleIdentifier?.lowercased(),
              Self.musicAppBundles.contains(parent),
              source == nil || source?.hasPrefix(parent + ".") == true else { return nil }
        return parent
    }

    func isAllowed(musicAppsOnly: Bool) -> Bool { !musicAppsOnly || musicAppBundle != nil }

    var audioTarget: IslandMediaAudioTarget? {
        guard playing == true, processIdentifier != nil || bundleIdentifier != nil else { return nil }
        return .init(processIdentifier: processIdentifier, bundleIdentifier: musicAppBundle ?? bundleIdentifier)
    }
}

/// NotchGauge packages the MediaRemoteAdapter framework and its Perl launcher.
private actor IslandMediaAdapter {
    static let shared = IslandMediaAdapter()

    private struct StreamEvent: Decodable {
        let track: IslandMediaTrack?
        private enum CodingKeys: String, CodingKey { case type, diff, payload }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard try fields.decode(String.self, forKey: .type) == "data",
                  try fields.decode(Bool.self, forKey: .diff) == false else {
                throw DecodingError.dataCorruptedError(forKey: .type, in: fields, debugDescription: "Expected a full media snapshot")
            }
            let payload = try? fields.decodeIfPresent(IslandMediaTrack.self, forKey: .payload)
            track = payload.flatMap { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
    }

    func trackUpdates() -> AsyncStream<IslandMediaTrack?> {
        let (stream, continuation) = AsyncStream<IslandMediaTrack?>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let pipe = Pipe()
        // Players may publish the title just before the artwork. Coalesce that
        // short burst and use full snapshots so a skipped update cannot lose art.
        guard let process = launch(["stream", "--no-diff", "--debounce=60", "--allow-missing-title"], output: pipe) else {
            continuation.finish()
            return stream
        }
        let reader = Task.detached(priority: .utility) {
            defer { continuation.finish() }
            let decoder = JSONDecoder()
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    guard !Task.isCancelled else { return }
                    guard line.utf8.count <= 16_000_000,
                          let event = try? decoder.decode(StreamEvent.self, from: Data(line.utf8)) else { continue }
                    if case .terminated = continuation.yield(event.track) { return }
                }
            } catch {
                // The consumer switches to polling when the stream ends.
            }
        }
        continuation.onTermination = { _ in
            reader.cancel()
            if process.isRunning { process.terminate() }
        }
        return stream
    }

    func currentTrack() -> IslandMediaTrack? {
        guard let data = invoke(["get"]),
              let track = try? JSONDecoder().decode(IslandMediaTrack.self, from: data),
              !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return track
    }

    func send(_ command: Int, expectedTrack: IslandMediaTrack, musicAppsOnly: Bool) {
        // The system's Now Playing source can change after the UI was rendered.
        guard let current = currentTrack(),
              current.bundleIdentifier == expectedTrack.bundleIdentifier,
              current.processIdentifier == expectedTrack.processIdentifier,
              current.isAllowed(musicAppsOnly: musicAppsOnly) else { return }
        _ = invoke(["send", String(command)])
    }

    private func launch(_ arguments: [String], output: Pipe) -> Process? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let script = resources.appendingPathComponent("mediaremote-adapter.pl")
        let packagedFramework = Bundle.main.privateFrameworksURL?
            .appendingPathComponent("MediaRemoteAdapter.framework")
        let framework = [packagedFramework, resources.appendingPathComponent("MediaRemoteAdapter.framework")]
            .compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard FileManager.default.isReadableFile(atPath: script.path),
              let framework else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        return process
    }

    private func invoke(_ arguments: [String]) -> Data? {
        let pipe = Pipe()
        guard let process = launch(arguments, output: pipe) else { return nil }
        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
        defer { timeout.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

@MainActor
final class IslandMediaPlayback: ObservableObject {
    @Published private(set) var track: IslandMediaTrack?
    @Published private(set) var musicAppsOnly = true
    private(set) var artwork: NSImage?
    var onPlaybackChange: (() -> Void)?
    private let readTrack: () async -> IslandMediaTrack?
    private let trackUpdates: (() async -> AsyncStream<IslandMediaTrack?>)?
    private var watchID = 0
    private var receivesLiveUpdates = false
    private var latestSnapshot: IslandMediaTrack?

    init(trackUpdates: (() async -> AsyncStream<IslandMediaTrack?>)? = nil,
         readTrack: (() async -> IslandMediaTrack?)? = nil) {
        self.readTrack = readTrack ?? { await IslandMediaAdapter.shared.currentTrack() }
        self.trackUpdates = trackUpdates ?? (readTrack == nil ? { await IslandMediaAdapter.shared.trackUpdates() } : nil)
    }

    func setMusicAppsOnly(_ value: Bool) {
        guard value != musicAppsOnly else { return }
        musicAppsOnly = value
        updateTrack(latestSnapshot)
    }

    func watch(while canPoll: () -> Bool) async {
        guard !Task.isCancelled, canPoll() else { return }
        watchID &+= 1
        let id = watchID
        receivesLiveUpdates = false
        defer { if id == watchID { receivesLiveUpdates = false } }
        if let trackUpdates {
            for await next in await trackUpdates() {
                guard !Task.isCancelled, id == watchID, canPoll() else { return }
                receivesLiveUpdates = true
                updateTrack(next)
            }
            guard id == watchID else { return }
            receivesLiveUpdates = false
        }
        while !Task.isCancelled && id == watchID && canPoll() {
            await refresh { id == self.watchID && canPoll() }
            guard id == watchID, canPoll() else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    func send(_ command: Int) async {
        guard let track, track.isAllowed(musicAppsOnly: musicAppsOnly) else { return }
        await IslandMediaAdapter.shared.send(command, expectedTrack: track, musicAppsOnly: musicAppsOnly)
        if !receivesLiveUpdates {
            await refresh { !self.receivesLiveUpdates }
        }
    }

    private func refresh(while canApply: () -> Bool) async {
        let next = await readTrack()
        guard !Task.isCancelled, canApply() else { return }
        updateTrack(next)
    }

    func updateTrack(_ snapshot: IslandMediaTrack?) {
        latestSnapshot = snapshot
        let next = snapshot.flatMap { $0.isAllowed(musicAppsOnly: musicAppsOnly) ? $0 : nil }
        guard track != next else { return }
        let playbackChanged = (track?.playing == true) != (next?.playing == true)
        if next?.artworkData != track?.artworkData || next?.bundleIdentifier != track?.bundleIdentifier {
            artwork = Self.thumbnail(next?.artworkData) ?? next?.bundleIdentifier.flatMap { identifier in
                NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first?.icon
            }
        }
        track = next
        if playbackChanged { onPlaybackChange?() }
    }

    private static func thumbnail(_ base64: String?) -> NSImage? {
        guard let base64, base64.utf8.count <= 12_000_000,
              let data = Data(base64Encoded: base64),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 80
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

struct IslandMediaControls: View {
    static let height: CGFloat = 52
    let copy: AppCopy
    @ObservedObject var media: IslandMediaPlayback
    @State private var commandInFlight = false

    var body: some View {
        HStack(spacing: 10) {
            IslandMediaArtwork(artwork: media.artwork, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(media.track?.title ?? (media.musicAppsOnly
                    ? copy.text("暂无音乐播放", "No music playing")
                    : copy.text("暂无媒体播放", "Nothing playing")))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let artist = media.track?.artist, !artist.isEmpty {
                    Text(artist).font(.system(size: 11))
                        .foregroundStyle(IslandBoardStyle.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            mediaButton("backward.fill", copy.text("上一首", "Previous track"), command: 5)
            mediaButton(
                media.track?.playing == true ? "pause.fill" : "play.fill",
                media.track?.playing == true ? copy.text("暂停", "Pause") : copy.text("播放", "Play"),
                command: 2
            )
            mediaButton("forward.fill", copy.text("下一首", "Next track"), command: 4)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .islandControlPanelGlass()
    }

    private func mediaButton(_ symbol: String, _ label: String, command: Int) -> some View {
        Button {
            commandInFlight = true
            Task {
                defer { commandInFlight = false }
                await media.send(command)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize)
        }
        .buttonStyle(IslandUtilityButtonStyle())
        .accessibilityLabel(label)
        .disabled(media.track == nil || commandInFlight)
    }
}

struct IslandMediaArtwork: View {
    let artwork: NSImage?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 4)
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size / 2, weight: .medium))
                    .foregroundStyle(IslandBoardStyle.muted)
            }
        }
        .frame(width: size, height: size)
        .background(Color(red: 23 / 255, green: 19 / 255, blue: 26 / 255))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

struct IslandCompactMediaSide: View {
    private typealias Metrics = IslandVibeLayout
    @ObservedObject var state: IslandBoardState
    @ObservedObject private var media: IslandMediaPlayback
    let leading: Bool
    @State private var outgoingArtwork: NSImage?

    init(state: IslandBoardState, leading: Bool) {
        self.state = state
        self.media = state.media
        self.leading = leading
    }

    private var audioResponse: some View {
        IslandCompactAudioResponse(
            target: state.compact && state.presentsLiveSystemContent && state.playback ? state.compactMediaTrack?.audioTarget : nil,
            reduceMotion: state.reduceMotion
        ).layoutPriority(1)
    }

    var body: some View {
        let showsTrack = state.compactMediaTrack != nil
        let showsTask = showsTrack && state.hasCompactTask
        let showsTaskText = showsTrack && state.showsCompactText
        Group {
            if leading {
                HStack(spacing: Metrics.compactMediaLeadingGap) {
                    IslandMediaArtwork(artwork: state.compactMediaTrack == nil ? outgoingArtwork : media.artwork,
                                       size: Metrics.compactArtworkWidth).layoutPriority(1)
                    if showsTask {
                        IslandCompactActivitySymbol(state: state).layoutPriority(1)
                    } else if showsTrack {
                        audioResponse
                    }
                    if showsTaskText {
                        Text(state.compactStatusText)
                            .font(.system(size: Metrics.compactMediaFontSize, weight: .semibold))
                            .foregroundStyle(IslandBoardStyle.compactStatusColor(state.compactVisualState)
                                ?? Color(red: 214 / 255, green: 208 / 255, blue: 218 / 255))
                            .lineLimit(1)
                    }
                }
                .onChange(of: state.compactMediaTrack, initial: true) { _, track in
                    if track != nil { outgoingArtwork = media.artwork }
                }
            } else {
                HStack(spacing: Metrics.compactMediaTrailingGap) {
                    if showsTaskText {
                        Text(state.quotaPercent)
                            .font(.system(size: Metrics.compactMediaFontSize, weight: .semibold))
                            .monospacedDigit().lineLimit(1).foregroundStyle(.white)
                    } else if let percent = state.display?.remainingPercent {
                        Capsule().fill(.white.opacity(0.20))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color(nsColor: CodexActivityQuotaRingContract.color(for: percent)))
                                    .frame(width: Metrics.compactMediaPillWidth * CGFloat(min(100, max(0, percent))) / 100)
                            }
                            .frame(width: Metrics.compactMediaPillWidth, height: 3.5)
                    } else {
                        Text("—").font(.caption2).foregroundStyle(.secondary)
                            .frame(width: Metrics.compactMediaPillWidth)
                    }
                    if showsTask { audioResponse }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .trailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct IslandCompactAudioResponse: View {
    let target: IslandMediaAudioTarget?
    let reduceMotion: Bool
    @State private var output = Output()

    // Keep the existing SwiftUI task lifetime. Audio samples only change the
    // five layer bounds, without invalidating layout at the sampling rate.
    @MainActor private final class Output {
        weak var view: IslandWaveformView?
    }

    private struct Bars: NSViewRepresentable {
        let output: Output
        let reduceMotion: Bool

        func makeNSView(context: Context) -> IslandWaveformView {
            let view = IslandWaveformView(frame: .zero)
            output.view = view
            return view
        }

        func updateNSView(_ view: IslandWaveformView, context: Context) {
            view.reduceMotion = reduceMotion
        }
    }

    var body: some View {
        Bars(output: output, reduceMotion: reduceMotion)
            .frame(width: IslandVibeLayout.compactWaveformWidth, height: 14)
            .task(id: target) {
                guard let target, #available(macOS 14.2, *) else { return }
                output.view?.reset()
                await IslandMediaAudioCapture.shared.watch(target) { level in
                    guard !Task.isCancelled else { return }
                    output.view?.push(level)
                }
            }
            .accessibilityHidden(true)
    }
}

final class IslandWaveformView: NSView {
    private let bars = (0..<5).map { _ in CAGradientLayer() }
    private var levels = [Float](repeating: 0, count: 5)
    var reduceMotion = false {
        didSet { if reduceMotion && !oldValue { bars.forEach { $0.removeAllAnimations() } } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for bar in bars {
            bar.colors = [NSColor(srgbRed: 224 / 255, green: 69 / 255, blue: 123 / 255, alpha: 1).cgColor,
                          NSColor(srgbRed: 109 / 255, green: 91 / 255, blue: 209 / 255, alpha: 1).cgColor]
            bar.startPoint = CGPoint(x: 0.5, y: 1)
            bar.endPoint = CGPoint(x: 0.5, y: 0)
            bar.cornerRadius = 1
            bar.bounds.size = CGSize(width: 2, height: 2)
            layer?.addSublayer(bar)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.position = CGPoint(x: bounds.midX + CGFloat(index - 2) * 4, y: bounds.midY)
        }
        CATransaction.commit()
    }

    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in bars.indices {
            levels[i] = 0
            bars[i].removeAllAnimations()
            bars[i].bounds.size.height = 2
        }
        CATransaction.commit()
    }

    func push(_ level: Float) {
        let last = levels[4]
        let smoothed = last + (level - last) * (level > last ? 0.65 : 0.45)
        CATransaction.begin()
        CATransaction.setDisableActions(reduceMotion)
        CATransaction.setAnimationDuration(0.055)
        CATransaction.setAnimationTimingFunction(IslandSurfaceMotion.timingFunction)
        for i in bars.indices {
            let next = i == 4 ? smoothed : levels[i + 1]
            guard levels[i] != next else { continue }
            levels[i] = next
            bars[i].bounds.size.height = 2 + CGFloat(next) * 12
        }
        CATransaction.commit()
    }
}
