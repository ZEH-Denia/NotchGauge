import AppKit
import Combine
import MetalKit
import SwiftUI
import XCTest
@testable import NotchGauge
@testable import NotchGaugeCore

final class Island079ReleaseSmokeTests: XCTestCase {
    @MainActor
    func testWaveformReusesFiveBarsAndResetsHistory() throws {
        let view = IslandWaveformView(frame: CGRect(x: 0, y: 0, width: 18, height: 14))
        view.reduceMotion = true
        view.layoutSubtreeIfNeeded()
        let bars = try XCTUnwrap(view.layer?.sublayers?.compactMap { $0 as? CAGradientLayer })
        XCTAssertEqual(bars.count, 5)
        let original = bars.map(ObjectIdentifier.init)
        view.push(1)
        XCTAssertEqual(bars.last?.bounds.height ?? 0, 9.8, accuracy: 0.01)
        view.push(0)
        XCTAssertEqual(bars.dropLast().last?.bounds.height ?? 0, 9.8, accuracy: 0.01)
        for i in 0..<120 { view.push(Float(i % 10) / 10) }
        XCTAssertEqual(view.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.map(ObjectIdentifier.init), original)
        XCTAssertTrue(bars.allSatisfy { (2...14).contains($0.bounds.height) && ($0.animationKeys()?.isEmpty ?? true) })
        view.reset()
        XCTAssertTrue(bars.allSatisfy { $0.bounds.height == 2 })
    }

    func testSystemLevelFeedbackRequiresAChangeOnTheSameDevice() {
        let level = IslandSystemLevel(target: 2, value: 0.75)
        XCTAssertFalse(level.changed(from: nil))
        XCTAssertFalse(level.changed(from: level))
        XCTAssertFalse(level.changed(from: .init(target: 1, value: 0.25)))
        XCTAssertTrue(level.changed(from: .init(target: 2, value: 0.50)))
        XCTAssertTrue(IslandSystemLevel(target: 2, value: 0, muted: true).changed(from: .init(target: 2, value: 0)))
        XCTAssertEqual(IslandSystemLevelKind.normalized(-0.2), 0)
        XCTAssertEqual(IslandSystemLevelKind.normalized(1.2), 1)
        XCTAssertNil(IslandSystemLevelKind.normalized(.nan))
    }

    func testChangingStoredGainWhileMutedDoesNotShowAnAdjustment() {
        let muted = IslandSystemLevel(target: 2, value: 0.75, muted: true)
        XCTAssertEqual(muted.displayValue, 0)
        XCTAssertFalse(muted.changed(from: .init(target: 2, value: 0.5, muted: true)))
        XCTAssertTrue(muted.changed(from: .init(target: 2, value: 0.75)))
    }

    func testVolumeKeysStepFromStoredGainWhileMuted() throws {
        let muted = IslandSystemLevel(target: 2, value: 0.75, muted: true)
        for (code, modifiers, gain): (Int, NSEvent.ModifierFlags, Double) in [
            (0, [], 13.0 / 16), (1, [], 11.0 / 16),
            (0, [.option, .shift], 49.0 / 64), (1, [.option, .shift], 47.0 / 64), (7, [], 0.75)
        ] {
            let key = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (code << 16) | 0x0a00, flags: modifiers))
            XCTAssertEqual(muted.adjustedVolume(using: key), .init(target: 2, value: gain))
        }
    }

    func testMediaKeyTakeoverPreservesUnrelatedKeysAndNativeSteps() throws {
        let down = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (3 << 16) | 0x0a00, flags: []))
        let up = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (2 << 16) | 0x0a01, flags: [.shift, .option]))
        let release = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (2 << 16) | 0x0b00, flags: [.command]))
        XCTAssertFalse(release.pressed)
        XCTAssertTrue(up.pressed)
        XCTAssertTrue(up.repeating)
        XCTAssertEqual(up.kind, .brightness)
        XCTAssertEqual(down.nextLevel(after: 0.53), 0.5)
        XCTAssertEqual(down.nextLevel(after: 0.938), 14.0 / 16)
        XCTAssertEqual(up.nextLevel(after: 0.5), 33.0 / 64)
        XCTAssertEqual(down.nextLevel(after: 0), 0)
        XCTAssertEqual(up.nextLevel(after: 1), 1)
        let volume = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: 0x0a00, flags: []))
        XCTAssertEqual(volume.kind, .volume)
        XCTAssertEqual(volume.action, .increase)
        let mute = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (7 << 16) | 0x0a01, flags: []))
        XCTAssertEqual(mute.action, .mute)
        XCTAssertTrue(mute.repeating)
        let backlight = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (22 << 16) | 0x0a00, flags: []))
        XCTAssertEqual(backlight.kind, .keyboardBacklight)
        let shortcut = try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (3 << 16) | 0x0a00, flags: [.command]))
        XCTAssertEqual(shortcut.kind, .keyboardBacklight)
        XCTAssertTrue(shortcut.needsSingleDisplay)
        XCTAssertFalse(try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (3 << 16) | 0x0a00, flags: [.option])).canReplace)
        XCTAssertFalse(try XCTUnwrap(IslandSystemMediaKey(subtype: 8, data: (3 << 16) | 0x0a00, flags: [.command, .shift])).canReplace)
        XCTAssertNil(IslandSystemMediaKey(subtype: 7, data: (2 << 16) | 0x0a00, flags: []))
        XCTAssertNil(IslandSystemMediaKey(subtype: 8, data: (16 << 16) | 0x0a00, flags: []))
    }

    @MainActor
    func testIslandSystemLevelFeedbackDefaultsOnAndCanBeDisabled() throws {
        let suite = "QuotaView.SystemControls.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        defaults.set(false, forKey: "island.systemKeyFeedbackEnabled")
        XCTAssertTrue(preferences.islandSystemLevelFeedbackEnabled)
        XCTAssertTrue(AppPreferences(defaults: defaults).islandSystemLevelFeedbackEnabled)
        XCTAssertTrue(preferences.islandReplacesSystemAdjustmentHUD)
        defaults.set(false, forKey: "island.replacesSystemBrightnessHUD")
        XCTAssertFalse(AppPreferences(defaults: defaults).islandReplacesSystemAdjustmentHUD)
        preferences.islandSystemLevelFeedbackEnabled = false
        preferences.islandReplacesSystemAdjustmentHUD = true
        let restored = AppPreferences(defaults: defaults)
        XCTAssertFalse(restored.islandSystemLevelFeedbackEnabled)
        XCTAssertTrue(restored.islandReplacesSystemAdjustmentHUD)

        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
        board.update(display, reduceMotion: true)
        XCTAssertFalse(board.canReplaceSystemAdjustmentHUD)
        board.setIslandOnScreen(true)
        XCTAssertTrue(board.canReplaceSystemAdjustmentHUD)
        board.preview()
        XCTAssertTrue(board.canReplaceSystemAdjustmentHUD, "The expanded header can display adjustment feedback")
        board.configureSystemFeedback(enabled: true, replacesAdjustmentHUD: false)
        XCTAssertTrue(board.showsSystemAdjustmentFeedback, "The in-app bar also works when the system keeps its own HUD")
        XCTAssertFalse(board.canReplaceSystemAdjustmentHUD)
        board.configureSystemFeedback(enabled: true, replacesAdjustmentHUD: true)
        board.setIslandOnScreen(false)
        XCTAssertFalse(board.showsSystemAdjustmentFeedback)
        board.setIslandOnScreen(true)
        board.collapse()
        display.privacyMode = true
        board.update(display, reduceMotion: true)
        XCTAssertFalse(board.canReplaceSystemAdjustmentHUD)
    }

    @MainActor
    func testAdjustmentKeysRequireFreshWindowServerVisibility() {
        let board = IslandBoardState()
        board.update(IslandLiveStore().display(english: true, remaining: nil, enabled: true, privacy: false), reduceMotion: true)
        board.setIslandOnScreen(true)
        let window: CGWindowID = 42
        let number = kCGWindowNumber as String
        let onScreen = kCGWindowIsOnscreen as String

        for (entries, expected): ([[String: Any]]?, Bool) in [
            (nil, false), ([], false), ([[number: window]], false),
            ([[number: window, onScreen: false]], false),
            ([[number: NSNumber(value: 44), onScreen: true], [number: NSNumber(value: window)]], false),
            ([[number: NSNumber(value: window), onScreen: NSNumber(value: true)]], true)
        ] {
            board.verifyWindowOnScreen = { IslandBoardController.isWindowOnScreen(window, entries: entries) }
            XCTAssertEqual(board.canHandleSystemAdjustmentKey(), expected)
        }
        board.setIslandOnScreen(false)
        XCTAssertFalse(board.canHandleSystemAdjustmentKey())
    }

    @MainActor
    func testMediaPollingPausesOffScreenAndDiscardsAnInFlightResult() async {
        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: nil, enabled: true, privacy: false)
        board.update(display, reduceMotion: true)
        var reads = 0
        let playback = IslandMediaPlayback {
            reads += 1
            board.setIslandOnScreen(false)
            return .init(title: "Fixture", artist: nil, playing: true, processIdentifier: nil,
                bundleIdentifier: "com.apple.music", parentApplicationBundleIdentifier: nil, artworkData: nil)
        }
        await playback.watch { board.presentsLiveSystemContent }
        XCTAssertEqual(reads, 0)
        board.setIslandOnScreen(true)
        await playback.watch { board.presentsLiveSystemContent }
        XCTAssertEqual(reads, 1)
        XCTAssertNil(playback.track)

        board.setIslandOnScreen(true)
        display.privacyMode = true
        board.update(display, reduceMotion: true)
        XCTAssertFalse(board.presentsLiveSystemContent)
        display.privacyMode = false
        display.visible = false
        board.update(display, reduceMotion: true)
        XCTAssertFalse(board.presentsLiveSystemContent)
    }

    @MainActor
    func testMusicNotificationPublishesNewTitleAndArtworkWithoutPolling() async throws {
        func track(_ title: String, color: NSColor) throws -> IslandMediaTrack {
            let canvas = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            canvas.setFillColor(color.cgColor)
            canvas.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(canvas.makeImage()))
            let artwork = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            return .init(title: title, artist: nil, playing: true, processIdentifier: 42,
                         bundleIdentifier: "com.apple.music", parentApplicationBundleIdentifier: nil,
                         artworkData: artwork.base64EncodedString())
        }

        let (updates, continuation) = AsyncStream<IslandMediaTrack?>.makeStream()
        var reads = 0
        var visible = true
        let playback = IslandMediaPlayback(trackUpdates: { updates }, readTrack: {
            reads += 1
            return nil
        })
        let task = Task { await playback.watch { visible } }
        defer { task.cancel(); continuation.finish() }

        let first = try track("First", color: .red)
        let next = try track("Next", color: .cyan)
        XCTAssertNotEqual(first.artworkData, next.artworkData)
        for value in [first, next] {
            let previousArtwork = playback.artwork
            continuation.yield(value)
            let deadline = ContinuousClock.now + .milliseconds(500)
            while playback.track != value, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(playback.track, value)
            XCTAssertNotNil(playback.artwork)
            XCTAssertFalse(playback.artwork === previousArtwork)
        }
        XCTAssertEqual(reads, 0)

        // A stream event delivered after hiding the island must not replace its state.
        visible = false
        continuation.yield(first)
        continuation.finish()
        await task.value
        XCTAssertEqual(playback.track, next)
        XCTAssertEqual(reads, 0)
    }

    @MainActor
    func testMusicNotificationFailureFallsBackToPolling() async {
        let (updates, continuation) = AsyncStream<IslandMediaTrack?>.makeStream()
        continuation.finish()
        var reads = 0
        let playback = IslandMediaPlayback(trackUpdates: { updates }, readTrack: {
            reads += 1
            return .init(title: "Fallback", artist: nil, playing: true, processIdentifier: nil,
                         bundleIdentifier: "com.apple.music", parentApplicationBundleIdentifier: nil, artworkData: nil)
        })
        let task = Task { await playback.watch { true } }
        let deadline = ContinuousClock.now + .milliseconds(500)
        while playback.track == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await task.value
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(playback.track?.title, "Fallback")
    }

    func testWaveformRetriesWhenThePlayersAudioProcessRegistersLate() async {
        guard #available(macOS 14.2, *) else { return }
        var reads = 0
        let processes = await IslandMediaAudioCapture.waitForProcesses({
            reads += 1
            return reads == 1 ? [] : [42]
        }, interval: .zero)
        XCTAssertEqual(processes, [42])
        XCTAssertEqual(reads, 2)
    }

    @MainActor
    func testContourExitClosesAnUnpinnedPreviewWithoutAMouseEvent() async {
        _ = NSApplication.shared
        let controller = IslandBoardController(presentsWindows: false)
        controller.state.preview()
        controller.updateHover(inside: true, allowsOpening: false)
        let closed = expectation(description: "stationary pointer is outside the settled contour")
        let observation = controller.state.$presentation.dropFirst().sink { presentation in
            if presentation == .resting { closed.fulfill() }
        }
        controller.updateHover(inside: false, allowsOpening: false)
        await fulfillment(of: [closed], timeout: 1)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testExpandedWidthDefaultsAndPersistenceAreBounded() throws {
        let suite = "QuotaView.Release079.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.codexIslandExpandedWidth, 680)
        for (input, expected) in [(420.0, 560.0), (610, 610), (900, 680),
                                  (.nan, 680), (.infinity, 680), (-.infinity, 680)] {
            preferences.codexIslandExpandedWidth = input
            XCTAssertEqual(AppPreferences(defaults: defaults).codexIslandExpandedWidth, expected)
            XCTAssertEqual(AppPreferences.IslandExpandedWidth.normalized(input), expected)
        }
    }

    func testExpandedWidthRespectsPhysicalNotchAndScreenBounds() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        for cameraWidth in [0.0, 180, 250, 360] {
            let leftWidth = (frame.width - cameraWidth) / 2
            let geometry = IslandNotchGeometry(frame: frame, safeTop: cameraWidth > 0 ? 32 : 0,
                left: CGRect(x: 0, y: 950, width: leftWidth, height: 32),
                right: CGRect(x: leftWidth + cameraWidth, y: 950, width: leftWidth, height: 32))
            XCTAssertEqual(geometry.cameraWidth, cameraWidth)
            XCTAssertEqual(geometry.expandedWidth(preferred: 560),
                           min(geometry.maximumExpandedWidth, max(560, cameraWidth + 360)))
            XCTAssertEqual(geometry.expandedWidth(preferred: 680), geometry.maximumExpandedWidth)
            XCTAssertEqual(geometry.expandedWidth(preferred: .nan), geometry.maximumExpandedWidth)
        }
        let narrow = IslandNotchGeometry(frame: CGRect(x: 0, y: 0, width: 600, height: 900))
        XCTAssertEqual(narrow.expandedWidth(preferred: 560), 552)
        XCTAssertEqual(narrow.expandedWidth(preferred: 680), 552)
    }

    @MainActor
    func testExpandedWidthChangesPreserveContentSizedCompactWidthAndUsageNavigation() {
        let board = IslandBoardState()
        board.setGeometry(.init(frame: CGRect(x: 0, y: 0, width: 1512, height: 982)))
        let model = IslandLiveStore()
        var display = model.display(english: true, remaining: 80, enabled: true, privacy: false)
        display.state.tasks = [.init(id: 1, renderState: .init(visualState: .working,
            approximateProgressFraction: nil, windowTitle: "Task", statusTitle: "Running",
            operation: "", accessibilityLabel: "Running"))]
        board.update(display, reduceMotion: true)
        let originalCompact = board.compactWidth
        let originalReset = board.resetWidth
        board.pin()
        display.expandedWidth = 560
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.expandedWidth, 560)
        XCTAssertEqual(board.compactWidth, originalCompact)
        board.openUsage()
        display.expandedWidth = 610
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.surfaceWidth, 610)
        XCTAssertTrue(board.showsUsage)
        XCTAssertEqual(board.presentation, .pinned)
        XCTAssertEqual(board.compactWidth, originalCompact)
        board.openReset()
        XCTAssertEqual(board.surfaceWidth, originalReset)
        XCTAssertEqual(board.compactWidth, originalCompact)
        XCTAssertEqual(board.maximumExpandedWidth, 680)
    }

    @MainActor
    func testCompactWidthFollowsVisibleActivitiesAndReclaimsCompletedSpace() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let physical = IslandNotchGeometry(frame: frame, safeTop: 32,
            left: CGRect(x: 0, y: 950, width: 666, height: 32),
            right: CGRect(x: 846, y: 950, width: 666, height: 32))
        let board = IslandBoardState()
        let model = IslandLiveStore()
        var display = model.display(english: false, remaining: 100, enabled: true, privacy: false)
        display.automaticPopupEnabled = false

        func task(_ status: CodexActivityVisualState, pending: Bool = false) -> CodexMultitaskRenderTask {
            .init(id: 1, renderState: .init(visualState: status, approximateProgressFraction: nil,
                windowTitle: "Task", statusTitle: "", operation: "", accessibilityLabel: "Task"),
                hasPendingRequest: pending)
        }

        for geometry in [physical, .simulated(in: frame), .init(frame: frame)] {
            board.setGeometry(geometry)
            for language in AppPreferences.Language.allCases {
                display.language = language
                let playing = IslandMediaTrack(title: "Fixture", artist: nil, playing: true,
                    processIdentifier: nil, bundleIdentifier: "com.apple.music",
                    parentApplicationBundleIdentifier: nil, artworkData: nil)
                display.state.tasks = []
                board.media.updateTrack(nil)
                board.update(display, reduceMotion: true)
                let idleWidth = board.compactWidth
                board.media.updateTrack(playing)
                let musicWidth = board.compactWidth
                XCTAssertGreaterThan(musicWidth, idleWidth)
                XCTAssertLessThan(musicWidth, geometry.cameraWidth + 125, "Music-only content should fit tightly")
                var previousRunningWidth: CGFloat?
                for quota in [nil, 9, 80, 100] as [Int?] {
                    display.remainingPercent = quota
                    display.state.tasks = [task(.working)]
                    board.media.updateTrack(nil)
                    board.update(display, reduceMotion: true)
                    let runningWidth = board.surfaceWidth
                    XCTAssertGreaterThan(runningWidth, idleWidth)
                    if let previousRunningWidth { XCTAssertEqual(runningWidth, previousRunningWidth) }
                    previousRunningWidth = runningWidth
                    board.media.updateTrack(playing)
                    XCTAssertGreaterThan(board.surfaceWidth, max(runningWidth, musicWidth))
                    let combined = board.compactLayout
                    XCTAssertGreaterThan(combined.leading, IslandVibeLayout.compactArtworkWidth + IslandVibeLayout.compactOrbWidth)
                    XCTAssertGreaterThan(combined.trailing, IslandVibeLayout.compactWaveformWidth + IslandVibeLayout.compactMediaTrailingGap)
                    display.state.tasks = [task(.completed)]
                    board.update(display, reduceMotion: true)
                    XCTAssertEqual(board.surfaceWidth, musicWidth)
                    XCTAssertFalse(board.showsCompactText)
                    XCTAssertEqual(board.visibleTasks.map(\.id), [1])
                    board.media.updateTrack(nil)
                    XCTAssertEqual(board.surfaceWidth, idleWidth)
                    display.state.tasks = [task(.completed, pending: true)]
                    display.state.tasks[0].completionExpired = true
                    board.update(display, reduceMotion: true)
                    XCTAssertGreaterThan(board.surfaceWidth, idleWidth, "An unanswered request stays visible")
                    XCTAssertEqual(board.visibleTasks.map(\.id), [1])
                }
            }
        }
    }

    @MainActor
    func testCompletionHintExpiryImmediatelyResizesTheCompactContour() async {
        _ = NSApplication.shared
        let board = IslandBoardState()
        let surface = IslandNotchSurface(state: board)
        surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
        defer { surface.stop() }
        var display = IslandLiveStore().display(english: true, remaining: 100, enabled: true, privacy: false)
        display.automaticPopupEnabled = false
        func task(_ id: Int, _ state: CodexActivityVisualState, _ title: String? = nil) -> CodexMultitaskRenderTask {
            .init(id: id, renderState: .init(visualState: state, approximateProgressFraction: nil,
                windowTitle: "Task", statusTitle: "", operation: "", accessibilityLabel: "Task"),
                compactStatusTitle: title)
        }
        let expired = expectation(description: "Compact contour refreshes when the completion hint expires")
        board.onChange = {
            surface.update(state: board, animated: false)
            if board.compactStatusText == "Queued", board.completedCount == 1 { expired.fulfill() }
        }
        defer { board.onChange = nil }
        display.state.tasks = [task(1, .thinking, "Queued"), task(2, .working)]
        board.update(display, reduceMotion: true)
        display.state.tasks[1] = task(2, .completed)
        board.update(display, reduceMotion: true)
        XCTAssertEqual(board.compactVisualState, .completed)
        let completionContour = surface.targetRect
        await fulfillment(of: [expired], timeout: 4)
        XCTAssertNotEqual(surface.targetRect, completionContour)
        XCTAssertEqual(surface.targetRect.width, board.compactWidth)
    }

    @MainActor
    func testEmptyCompactContourReturnsToCameraCenter() {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let hardware = IslandNotchGeometry(frame: frame, safeTop: 32,
            left: CGRect(x: 0, y: 950, width: 666, height: 32),
            right: CGRect(x: 846, y: 950, width: 666, height: 32))
        for geometry in [hardware, .simulated(in: frame), .init(frame: frame)] {
            let board = IslandBoardState()
            board.setGeometry(geometry)
            let surface = IslandNotchSurface(state: board)
            surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
            var display = IslandLiveStore().display(english: false, remaining: 67, enabled: true, privacy: false)
            display.automaticPopupEnabled = false
            display.islandMaterial = .classic
            display.state.tasks = [.init(id: 1, renderState: .init(visualState: .working,
                approximateProgressFraction: 0.5, windowTitle: "Task", statusTitle: "Running",
                operation: "", accessibilityLabel: "Task running"))]
            board.update(display, reduceMotion: false)
            surface.update(state: board, animated: false)
            let withText = surface.targetRect

            display.state.tasks = [.init(id: 1, renderState: .init(visualState: .completed,
                approximateProgressFraction: 1, windowTitle: "Task", statusTitle: "Completed",
                operation: "", accessibilityLabel: "Task completed"))]
            board.update(display, reduceMotion: false)
            surface.update(state: board, animated: true)
            let empty = surface.targetRect
            XCTAssertFalse(board.showsCompactText)
            XCTAssertLessThan(empty.width, withText.width)
            XCTAssertGreaterThanOrEqual(empty.width, geometry.cameraWidth)
            XCTAssertEqual(empty.midX, surface.bounds.midX, accuracy: 0.001)
            XCTAssertGreaterThan(empty.minX - withText.minX, withText.maxX - empty.maxX)
            XCTAssertEqual(surface.transitionCount, 1)

            board.media.updateTrack(.init(title: "Fixture", artist: nil, playing: true,
                processIdentifier: nil, bundleIdentifier: "com.apple.music",
                parentApplicationBundleIdentifier: nil, artworkData: nil))
            let mediaWidth = board.compactWidth
            XCTAssertGreaterThan(mediaWidth, empty.width)
            display.state.tasks[0].completionExpired = false
            board.update(display, reduceMotion: true)
            XCTAssertEqual(board.compactWidth, mediaWidth)
            display.state.tasks[0].completionExpired = true
            board.update(display, reduceMotion: true)
            XCTAssertFalse(board.showsCompactText)
            XCTAssertEqual(board.compactWidth, mediaWidth)
            board.media.updateTrack(nil)
            XCTAssertEqual(board.compactWidth, empty.width)

            display.showsCompactText = false
            display.state.tasks = [.init(id: 2, renderState: .init(visualState: .working,
                approximateProgressFraction: nil, windowTitle: "Running", statusTitle: "Working",
                operation: "", accessibilityLabel: "Running task"))]
            board.update(display, reduceMotion: false)
            XCTAssertFalse(board.showsCompactText)
            XCTAssertGreaterThan(board.compactWidth, empty.width, "An active orb is visible with the text switch off")
            surface.stop()
        }
    }

    @MainActor
    func testMediaOnlyIslandKeepsRoomUntilPlaybackPausesOrStops() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let hardware = IslandNotchGeometry(frame: frame, safeTop: 32,
            left: CGRect(x: 0, y: 950, width: 666, height: 32),
            right: CGRect(x: 846, y: 950, width: 666, height: 32))
        let playing = IslandMediaTrack(title: "First track", artist: nil, playing: true,
            processIdentifier: 42, bundleIdentifier: "com.apple.music",
            parentApplicationBundleIdentifier: nil, artworkData: nil)
        let paused = IslandMediaTrack(title: playing.title, artist: nil, playing: false,
            processIdentifier: playing.processIdentifier, bundleIdentifier: playing.bundleIdentifier,
            parentApplicationBundleIdentifier: nil, artworkData: nil)
        let next = IslandMediaTrack(title: "Next track", artist: nil, playing: true,
            processIdentifier: playing.processIdentifier, bundleIdentifier: playing.bundleIdentifier,
            parentApplicationBundleIdentifier: nil, artworkData: nil)

        for geometry in [hardware, .simulated(in: frame), .init(frame: frame)] {
            let board = IslandBoardState()
            board.setGeometry(geometry)
            let surface = IslandNotchSurface(state: board)
            surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
            defer { surface.stop() }
            var display = IslandLiveStore().display(english: false, remaining: 67, enabled: true, privacy: false)
            display.islandMaterial = .classic
            display.automaticPopupEnabled = false
            board.setIslandOnScreen(true)

            for showsText in [true, false] {
                display.showsCompactText = showsText
                board.update(display, reduceMotion: true)
                XCTAssertTrue(board.tasks.isEmpty)
                XCTAssertTrue(board.compactContentIsEmpty)
                surface.update(state: board, animated: false)
                let idle = surface.targetRect

                board.media.updateTrack(playing)
                XCTAssertFalse(board.showsCompactText)
                XCTAssertEqual(board.compactMediaTrack, playing)
                XCTAssertEqual(try XCTUnwrap(board.compactMediaTrack?.audioTarget).processIdentifier, 42)
                XCTAssertFalse(board.compactContentIsEmpty)
                surface.update(state: board, animated: false)
                let withMedia = surface.targetRect
                XCTAssertGreaterThan(withMedia.width, idle.width)
                XCTAssertGreaterThan(idle.minX - withMedia.minX, withMedia.maxX - idle.maxX)
                let layout = board.compactLayout
                XCTAssertGreaterThanOrEqual(layout.leading, 20 + 7 + 14)
                XCTAssertGreaterThanOrEqual(layout.trailing, 18)
                XCTAssertEqual(withMedia.minX + IslandVibeLayout.compactHorizontalInset + layout.leading + layout.gap / 2,
                               idle.midX, accuracy: 0.001)
                XCTAssertEqual(withMedia.midX + layout.cameraOffset, idle.midX, accuracy: 0.001)

                board.preview()
                XCTAssertEqual(board.taskMediaControlsHeight, IslandMediaControls.height)
                board.media.updateTrack(paused)
                XCTAssertNil(board.compactMediaTrack)
                XCTAssertEqual(board.taskMediaControlsHeight, 0)
                board.collapse()
                surface.update(state: board, animated: false)
                XCTAssertEqual(surface.targetRect, idle)

                board.media.updateTrack(playing)
                XCTAssertEqual(board.compactWidth, withMedia.width)
                board.media.updateTrack(next)
                XCTAssertEqual(board.compactMediaTrack, next)
                XCTAssertEqual(board.compactWidth, withMedia.width)

                display.privacyMode = true
                board.update(display, reduceMotion: true)
                XCTAssertNil(board.compactMediaTrack)
                XCTAssertEqual(board.compactWidth, idle.width)
                display.privacyMode = false
                board.update(display, reduceMotion: true)
                XCTAssertEqual(board.compactMediaTrack, next)
                XCTAssertEqual(board.compactWidth, withMedia.width)

                board.media.updateTrack(nil)
                surface.update(state: board, animated: false)
                XCTAssertEqual(surface.targetRect, idle)
            }
        }
    }

    @MainActor
    func testMediaOnlyIslandHonorsMusicAppRestriction() {
        let board = IslandBoardState()
        let display = IslandLiveStore().display(english: false, remaining: 67, enabled: true, privacy: false)
        board.update(display, reduceMotion: true)
        let idleWidth = board.compactWidth
        for (source, parent, allowed): (String, String?, Bool) in [
            ("com.apple.Music", nil, true),
            ("com.netease.163music", nil, true),
            ("com.spotify.client", nil, true),
            ("com.spotify.client.helper", "com.spotify.client", true),
            ("com.google.Chrome", nil, false),
            ("com.apple.QuickTimePlayerX", nil, false),
            ("com.google.Chrome", "com.apple.music", false)
        ] {
            let track = IslandMediaTrack(title: "Track", artist: nil, playing: true,
                processIdentifier: 42, bundleIdentifier: source,
                parentApplicationBundleIdentifier: parent, artworkData: nil)
            XCTAssertEqual(track.isAllowed(musicAppsOnly: true), allowed, source)
            XCTAssertTrue(track.isAllowed(musicAppsOnly: false), source)

            board.media.setMusicAppsOnly(false)
            board.media.updateTrack(track)
            XCTAssertGreaterThan(board.compactWidth, idleWidth, source)
            board.media.setMusicAppsOnly(true)
            XCTAssertEqual(board.compactMediaTrack, allowed ? track : nil, source)
            if !allowed { XCTAssertEqual(board.compactWidth, idleWidth, source) }
            board.media.setMusicAppsOnly(false)
            XCTAssertEqual(board.compactMediaTrack, track, source)
        }
    }

    @MainActor
    func testCompactMediaMovesAndClipsWithTheContourInBothMaterials() throws {
        _ = NSApplication.shared
        for material in [AppPreferences.IslandMaterial.classic, .liquidGlass] {
            let board = IslandBoardState()
            var display = IslandLiveStore().display(english: false, remaining: 67, enabled: true, privacy: false)
            display.islandMaterial = material
            board.update(display, reduceMotion: false)
            let surface = IslandNotchSurface(state: board, shouldReduceTransparency: { false })
            surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
            defer { surface.stop() }
            surface.update(state: board, animated: false)
            let foreground = try XCTUnwrap(surface.subviews.flatMap(\.subviews).first {
                $0.subviews.count == 3 && $0.layer?.mask is CAShapeLayer
            })
            XCTAssertTrue(foreground.subviews.contains { $0 is NSHostingView<IslandBoardView> })
            let mask = try XCTUnwrap(foreground.layer?.mask as? CAShapeLayer)
            let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
            let sides = foreground.subviews.compactMap { $0 as? NSHostingView<IslandCompactMediaSide> }
            let track = IslandMediaTrack(title: "Fixture", artist: nil, playing: true,
                processIdentifier: 42, bundleIdentifier: "com.apple.music",
                parentApplicationBundleIdentifier: nil, artworkData: nil)

            for playing in [true, false] {
                let prior = sides.map { $0.frame.midX }
                board.media.updateTrack(playing ? track : nil)
                surface.update(state: board, animated: true)
                let duration: CFTimeInterval
                if material == .liquidGlass {
                    let motion = try XCTUnwrap(surface.glassContourMotion)
                    let frame = motion.sample(at: motion.start + motion.duration * 0.5)
                    surface.presentGlassContour(frame, for: motion, finished: false)
                    XCTAssertEqual(mask.path?.boundingBox.width, shell.path?.boundingBox.width)
                    XCTAssertNil(mask.animation(forKey: "path"))
                    duration = motion.duration
                    surface.presentGlassContour(motion.to, for: motion, finished: false)
                } else {
                    let contour = try XCTUnwrap(shell.animation(forKey: "path") as? CABasicAnimation)
                    let clip = try XCTUnwrap(mask.animation(forKey: "path") as? CABasicAnimation)
                    XCTAssertEqual(clip.duration, contour.duration)
                    XCTAssertEqual(clip.beginTime, contour.beginTime)
                    duration = contour.duration
                }
                XCTAssertEqual(mask.path?.boundingBox.width, surface.targetRect.width)
                for (side, oldX) in zip(sides, prior) {
                    let layer = try XCTUnwrap(side.layer)
                    XCTAssertEqual(layer.animation(forKey: "position")?.duration, duration)
                    XCTAssertEqual(layer.animation(forKey: "opacity")?.duration, duration)
                    XCTAssertEqual(layer.opacity, playing ? 1 : 0)
                    let center = surface.bounds.midX
                    if playing {
                        XCTAssertGreaterThan(abs(side.frame.midX - center), abs(oldX - center))
                    } else {
                        XCTAssertLessThan(abs(side.frame.midX - center), abs(oldX - center))
                    }
                }
            }

            board.media.updateTrack(track)
            surface.update(state: board, animated: false)
            XCTAssertNil(mask.animation(forKey: "path"))
            XCTAssertTrue(sides.allSatisfy { $0.layer?.opacity == 1 && $0.layer?.animationKeys() == nil })
        }
    }

    @MainActor
    func testGlassWallpaperContrastAndTokenLevels() {
        let region = IslandWallpaperRegion(screen: CGRect(x: -1600, y: 0, width: 1600, height: 900),
            centerX: -800, size: CGSize(width: 600, height: 300), shade: 0)
        XCTAssertEqual(region.crop(image: CGSize(width: 160, height: 120)), CGRect(x: 50, y: 15, width: 60, height: 30))
        XCTAssertTrue(IslandWallpaperRegion.prefersBlack(red: 0.9, green: 0.9, blue: 0.9))
        XCTAssertFalse(IslandWallpaperRegion.prefersBlack(red: 0.1, green: 0.1, blue: 0.1))
        XCTAssertTrue(IslandWallpaperRegion.prefersBlack(red: 0, green: 1, blue: 0))
        XCTAssertFalse(IslandWallpaperRegion.prefersBlack(red: 0, green: 0, blue: 1))
        let samples: [Double] = [0, 1, 5, 18, 40, 70]
        XCTAssertEqual(samples.map { IslandUsageChartPalette.level($0, maximum: 100) }, Array(0...5))
        XCTAssertEqual(IslandUsageChartPalette.level(nil, maximum: 0), 0)
        for scheme in [ColorScheme.light, .dark] {
            for sample in samples {
                XCTAssertEqual(IslandUsageChartPalette.color(sample / 100, maximum: 1, scheme: scheme),
                               IslandUsageChartPalette.color(sample, maximum: 100, scheme: scheme))
            }
            XCTAssertEqual(Set(samples.map { IslandUsageChartPalette.color($0, maximum: 100, scheme: scheme) }).count, 6)
        }
    }

    @MainActor
    func testRunningOperationContrast() {
        for state: CodexActivityVisualState in [.working, .thinking, .compactingContext] {
            for selected in [true, false] {
                XCTAssertEqual(IslandOperationContrast.usesWhiteInk(state, selected: selected, scheme: .light), selected)
                XCTAssertTrue(IslandOperationContrast.usesWhiteInk(state, selected: selected, scheme: .dark))
                XCTAssertFalse(IslandOperationContrast.usesWhiteInk(state, selected: selected, scheme: nil))
            }
        }
        XCTAssertFalse(IslandOperationContrast.usesWhiteInk(.completed, selected: true, scheme: .light))
        let line = IslandOperationText(operation: "执行中 · swift test", statusTitle: "工作中", completed: false)
        XCTAssertEqual(line.detail, "swift test")
    }

    @MainActor
    func testGlassInkAndCompactBacking() {
        var environment = EnvironmentValues()
        environment.colorScheme = .light
        for ink in [IslandBoardStyle.muted, IslandBoardStyle.secondary, Color.islandInk(.white)] {
            XCTAssertEqual(ink.resolve(in: environment), Color.black.resolve(in: environment))
        }
        environment.colorScheme = .dark
        XCTAssertEqual(Color.islandInk(.white).resolve(in: environment), Color.white.resolve(in: environment))
        for shade in [0.0, 0.3] {
            let compact = IslandGlassContour(rect: .zero, radius: 0, compactOpacity: 1).backingColor(shade: shade)
            XCTAssertEqual(compact.alpha, 1)
            XCTAssertEqual(compact.components?.first, 0)
            let expanded = IslandGlassContour(rect: .zero, radius: 0, compactOpacity: 0).backingColor(shade: shade)
            XCTAssertEqual(expanded.alpha, shade, accuracy: 0.00001)
            XCTAssertEqual(expanded.components?.first, 0)
            let halfway = IslandGlassContour(rect: .zero, radius: 0, compactOpacity: 0.5).backingColor(shade: shade)
            XCTAssertEqual(halfway.alpha, 0.5 + shade * 0.5, accuracy: 0.00001)
        }
    }

    @MainActor
    func testGlassCoversFullContourAtEveryHeight() {
        for height: CGFloat in [32, 240, 500, 781, 820] {
            let rect = CGRect(x: 0, y: 0, width: 560, height: height)
            let contour = IslandGlassContour(rect: rect, radius: 24, compactOpacity: height == 32 ? 1 : 0)
            let path = contour.backdropShape.path(in: rect)
            XCTAssertEqual(path.boundingRect, rect)
            for y in [1, height / 2, height - 1] {
                XCTAssertTrue(path.contains(CGPoint(x: rect.midX, y: y)))
            }
        }
    }

    @MainActor
    func testGlassKeepsTheContentViewportOnItsMovingContour() throws {
        _ = NSApplication.shared
        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
        display.islandMaterial = .liquidGlass
        board.update(display, reduceMotion: false)
        var reduceTransparency = false
        let surface = IslandNotchSurface(state: board, shouldReduceTransparency: { reduceTransparency })
        defer { surface.stop() }
        surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
        surface.update(state: board, animated: false)
        let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let expanded = try XCTUnwrap(surface.subviews.flatMap(\.subviews).flatMap(\.subviews)
            .compactMap { $0 as? NSHostingView<IslandBoardView> }.first { !$0.rootView.compactContent })
        let viewport = try XCTUnwrap(expanded.superview)
        XCTAssertEqual(viewport.frame.width, surface.targetRect.width)
        let mask = try XCTUnwrap(surface.subviews.flatMap(\.subviews).compactMap { $0.layer?.mask as? CAShapeLayer }.first)

        func assertFrame(_ contour: IslandGlassContour) throws {
            let path = try XCTUnwrap(shell.path)
            var translation = CGAffineTransform(translationX: contour.rect.minX, y: contour.rect.minY)
            let rendered = IslandNotchShape(bottomRadius: contour.radius)
                .path(in: CGRect(origin: .zero, size: contour.rect.size)).cgPath.copy(using: &translation)
            XCTAssertEqual(path, rendered)
            var mirror = CGAffineTransform(translationX: 0, y: surface.bounds.height).scaledBy(x: 1, y: -1)
            XCTAssertEqual(mask.path, path.copy(using: &mirror))
            XCTAssertEqual(viewport.frame, contour.rect.applying(mirror))
            XCTAssertEqual(viewport.bounds, viewport.frame)
        }

        board.preview()
        surface.update(state: board, animated: true)
        XCTAssertNil(shell.animation(forKey: "path"))
        XCTAssertNil(viewport.layer?.animation(forKey: "bounds"))
        let opening = try XCTUnwrap(surface.glassContourMotion)
        let openingFrame = opening.sample(at: opening.start + opening.duration * 0.4)
        XCTAssertGreaterThan(openingFrame.rect.width, opening.from.rect.width)
        XCTAssertLessThan(openingFrame.rect.height, opening.to.rect.height)
        surface.presentGlassContour(openingFrame, for: opening, finished: false)
        try assertFrame(openingFrame)
        let expandedFrame = expanded.frame

        board.collapse()
        surface.update(state: board, animated: true)
        let closing = try XCTUnwrap(surface.glassContourMotion)
        XCTAssertEqual(closing.from, openingFrame)
        surface.presentGlassContour(opening.to, for: opening, finished: true)
        try assertFrame(openingFrame)
        let closingFrame = closing.sample(at: closing.start + closing.duration * 0.5)
        XCTAssertLessThan(closingFrame.rect.width, openingFrame.rect.width)
        surface.presentGlassContour(closingFrame, for: closing, finished: false)
        try assertFrame(closingFrame)
        XCTAssertEqual(expanded.frame, expandedFrame)

        board.preview()
        surface.update(state: board, animated: true)
        let reopening = try XCTUnwrap(surface.glassContourMotion)
        XCTAssertEqual(reopening.from, closingFrame)
        try assertFrame(closingFrame)
        surface.update(state: board, animated: false)
        try assertFrame(reopening.to)
        XCTAssertEqual(surface.glassContourMotion?.duration, 0)

        reduceTransparency = true
        surface.update(state: board, animated: true)
        XCTAssertNil(surface.glassContourMotion)
        try assertFrame(reopening.to)
    }

    @MainActor
    func testNotchTransitionKeepsShellAndContentOnTheSameTimeline() async throws {
        _ = NSApplication.shared
        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
        display.islandMaterial = .classic
        board.update(display, reduceMotion: false)
        board.media.updateTrack(.init(title: "Fixture", artist: nil, playing: true,
            processIdentifier: nil, bundleIdentifier: "com.apple.music",
            parentApplicationBundleIdentifier: nil, artworkData: nil))
        board.updateHiddenMenuBarItems([.init(bundleID: "example.hidden-icon-fixture",
            name: "Fixture", settingsNames: [], itemCount: 2)])
        let surface = IslandNotchSurface(state: board)
        surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
        surface.update(state: board, animated: false)
        let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let children = surface.subviews.flatMap(\.subviews)
        let hosts = (children + children.flatMap(\.subviews)).compactMap { $0 as? NSHostingView<IslandBoardView> }
        XCTAssertEqual(hosts.count, 2)
        let expandedHost = try XCTUnwrap(hosts.first { !$0.rootView.compactContent })

        for compact in [false, true] {
            let expandedFrame = expandedHost.frame
            let iconHeight = board.hiddenMenuBarLayout.height
            if compact { board.collapse() } else { board.preview() }
            surface.update(state: board, animated: true)
            XCTAssertEqual(surface.targetRect.width, board.surfaceWidth)
            if compact {
                XCTAssertEqual(expandedHost.frame, expandedFrame, "Keep the fading page at its original frame")
                XCTAssertEqual(board.taskMediaControlsHeight, IslandMediaControls.height)
                XCTAssertGreaterThan(iconHeight, 0)
                XCTAssertEqual(board.hiddenMenuBarLayout.height, iconHeight)
            }
            let path = try XCTUnwrap(shell.animation(forKey: "path") as? CABasicAnimation)
            let timing = try XCTUnwrap(path.timingFunction)
            XCTAssertEqual(path.duration, AppPreferences.IslandExpansionSpeed.medium.duration)
            var entrance = [Float](repeating: 0, count: 2)
            var exit = entrance
            timing.getControlPoint(at: 1, values: &entrance)
            timing.getControlPoint(at: 2, values: &exit)
            XCTAssertEqual(entrance[0], entrance[1], accuracy: 0.001)
            XCTAssertEqual(exit[0], exit[1], accuracy: 0.001)
            for host in hosts {
                let opacity = try XCTUnwrap(host.layer?.animation(forKey: "opacity") as? CABasicAnimation)
                let position = try XCTUnwrap(host.layer?.animation(forKey: "transform") as? CABasicAnimation)
                XCTAssertEqual(opacity.duration, path.duration)
                let fade = try XCTUnwrap(opacity.timingFunction)
                var control: [Float] = [0, 0]
                fade.getControlPoint(at: 1, values: &control)
                if host.rootView.compactContent == compact {
                    XCTAssertLessThan(control[1], control[0], "Incoming text waits for the outgoing label")
                } else {
                    XCTAssertGreaterThan(control[1], control[0], "Outgoing text clears first")
                }
                XCTAssertEqual(position.duration, path.duration)
                XCTAssertEqual(opacity.toValue as? Float, host.rootView.compactContent == compact ? 1 : 0)
            }
            let transitions = surface.transitionCount
            surface.update(state: board, animated: true)
            XCTAssertEqual(surface.transitionCount, transitions, "An unchanged refresh must not restart the transition")
        }

        let deadline = ContinuousClock.now + .seconds(2)
        while board.expandedContentFadingOut && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(board.taskMediaControlsHeight, 0)
        XCTAssertEqual(board.hiddenMenuBarLayout.height, 0)

        board.preview()
        surface.update(state: board, animated: true)
        board.collapse()
        surface.update(state: board, animated: true)
        XCTAssertTrue(board.expandedContentFadingOut)
        surface.update(state: board, animated: false)
        XCTAssertTrue(shell.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(hosts.allSatisfy { $0.layer?.animationKeys()?.isEmpty ?? true })
        XCTAssertEqual(board.taskMediaControlsHeight, 0)
        XCTAssertEqual(board.hiddenMenuBarLayout.height, 0)
    }

    @MainActor
    func testIslandExpansionSpeedPersistsAndFallsBackToMedium() throws {
        let suite = "NotchGaugeTests.expansionSpeed.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.islandExpansionSpeed, .medium)
        for speed in AppPreferences.IslandExpansionSpeed.allCases {
            preferences.islandExpansionSpeed = speed
            XCTAssertEqual(AppPreferences(defaults: defaults).islandExpansionSpeed, speed)
        }
        defaults.set("unknown", forKey: "island.expansionSpeed")
        XCTAssertEqual(AppPreferences(defaults: defaults).islandExpansionSpeed, .medium)
    }

    @MainActor
    func testUsagePageAndMeasuredHeightSwitchWithTheirContour() throws {
        _ = NSApplication.shared
        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
        display.islandMaterial = .classic
        board.update(display, reduceMotion: false)
        board.preview()
        let surface = IslandNotchSurface(state: board)
        surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
        surface.update(state: board, animated: false)
        let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)

        board.openUsage()
        surface.update(state: board, animated: true)
        XCTAssertEqual(surface.targetRect.height, board.expandedHeight)
        XCTAssertEqual(shell.animation(forKey: "path")?.duration, 0.38)

        board.updateUsageHeight(290)
        surface.update(state: board, animated: true)
        XCTAssertEqual(surface.targetRect.height, board.headerHeight + 290)
        let retarget = try XCTUnwrap(shell.animation(forKey: "path"))
        XCTAssertGreaterThan(retarget.duration, 0)
        XCTAssertLessThan(retarget.duration, 0.38, "A measured height uses the remaining time")

        board.closeUsage()
        surface.update(state: board, animated: true)
        XCTAssertEqual(surface.targetRect.height, board.expandedHeight)
        XCTAssertEqual(shell.animation(forKey: "path")?.duration, 0.38)

        surface.update(state: board, animated: false)
        XCTAssertNil(shell.animation(forKey: "path"))
        XCTAssertFalse(board.usageTransitionActive)
    }

    func testPageRevealSeparatesTextWithoutABlankFrame() {
        XCTAssertEqual(IslandPageReveal.opacity(at: 0), 0)
        XCTAssertEqual(IslandPageReveal.opacity(at: 1), 1)
        for step in 0...100 {
            let progress = Double(step) / 100
            let incoming = IslandPageReveal.opacity(at: progress)
            let outgoing = IslandPageReveal.opacity(at: 1 - progress)
            XCTAssertLessThan(min(incoming, outgoing), 0.3)
            XCTAssertGreaterThan(incoming + outgoing, 0.55)
            XCTAssertGreaterThanOrEqual(incoming, IslandPageReveal.opacity(at: progress - 0.01))
        }
    }

    @MainActor
    func testProviderHeightFollowsMeasurementWithoutReopeningTasks() throws {
        _ = NSApplication.shared
        for material in AppPreferences.IslandMaterial.allCases {
            let board = IslandBoardState()
            var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
            display.islandMaterial = material
            let window = AgentQuotaReport.Window(title: "Daily", remaining: 60, resetsAt: nil)
            display.agentQuotas[.dsh] = .current(AgentQuotaReport(provider: "deepseek", windows: [], balance: "12 CNY", updatedAt: Date()))
            display.agentQuotas[.magpie] = .current(AgentQuotaReport(provider: "magpie", windows: [window],
                                                               balance: nil, updatedAt: Date()))
            board.update(display, reduceMotion: false)
            board.openUsage()
            board.usageProvider = .codex
            let surface = IslandNotchSurface(state: board, shouldReduceTransparency: { false })
            defer { surface.stop() }
            surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
            surface.update(state: board, animated: false)
            let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)

            // Mounting the real hosting view reports its intrinsic height. In the app
            // state.onChange commits that layout before the next user selection.
            surface.update(state: board, animated: false)
            XCTAssertEqual(surface.targetRect.height, board.expandedHeight)
            let initial = surface.transitionCount
            board.usageProvider = .dsh
            surface.update(state: board, animated: true)
            XCTAssertEqual(surface.transitionCount, initial, "Wait for the measured height")
            board.updateUsageHeight(170)
            surface.update(state: board, animated: true)
            let duration = try XCTUnwrap(surface.glassContourMotion?.duration ?? shell.animation(forKey: "path")?.duration)
            XCTAssertGreaterThan(duration, 0)
            XCTAssertLessThanOrEqual(duration, board.expansionSpeed.duration)
            XCTAssertEqual(surface.targetRect.height, board.headerHeight + 170)
            XCTAssertFalse(board.usageTransitionActive)
            surface.update(state: board, animated: true)
            XCTAssertEqual(surface.transitionCount, initial + 1, "Refreshing the same source must not replay")

            let midpoint = surface.glassContourMotion.map { motion in
                let frame = motion.sample(at: motion.start + duration / 2)
                surface.presentGlassContour(frame, for: motion, finished: false)
                return frame
            }
            board.usageProvider = .codex
            board.updateUsageHeight(430)
            surface.update(state: board, animated: true)
            XCTAssertEqual(surface.glassContourMotion?.from, midpoint)
            XCTAssertEqual(surface.transitionCount, initial + 2)
            XCTAssertFalse(board.usageTransitionActive)

            board.update(display, reduceMotion: true)
            surface.update(state: board, animated: true)
            XCTAssertNil(shell.animation(forKey: "path"))
            XCTAssertEqual(surface.glassContourMotion?.duration ?? 0, 0)
            XCTAssertEqual(surface.targetRect.height, board.expandedHeight)
        }
    }

    @MainActor
    func testAllSpeedsApplyToUsageViewportAndIslandInBothMaterials() throws {
        _ = NSApplication.shared
        for material in AppPreferences.IslandMaterial.allCases {
            for speed in AppPreferences.IslandExpansionSpeed.allCases {
                let board = IslandBoardState()
                var display = IslandLiveStore().display(english: true, remaining: 80, enabled: true, privacy: false)
                display.islandMaterial = material
                display.islandExpansionSpeed = speed
                board.update(display, reduceMotion: false)
                let surface = IslandNotchSurface(state: board, shouldReduceTransparency: { false })
                defer { surface.stop() }
                surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
                surface.update(state: board, animated: false)
                let shell = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
                let containers = surface.subviews.flatMap(\.subviews)
                let expanded = try XCTUnwrap(containers.flatMap(\.subviews)
                    .compactMap { $0 as? NSHostingView<IslandBoardView> }.first { !$0.rootView.compactContent })
                let viewport = try XCTUnwrap(expanded.superview)
                XCTAssertTrue(viewport.clipsToBounds)
                XCTAssertNil(viewport.layer?.mask)

                board.preview()
                surface.update(state: board, animated: true)
                XCTAssertEqual(surface.glassContourMotion?.duration ?? shell.animation(forKey: "path")?.duration,
                    speed.duration)
                XCTAssertEqual(expanded.layer?.animation(forKey: "opacity")?.duration, speed.duration)

                board.openUsage()
                surface.update(state: board, animated: true)
                if let motion = surface.glassContourMotion {
                    XCTAssertEqual(motion.duration, speed.duration)
                    surface.presentGlassContour(motion.to, for: motion, finished: false)
                    XCTAssertNil(viewport.layer?.animation(forKey: "bounds"))
                } else {
                    let path = try XCTUnwrap(shell.animation(forKey: "path"))
                    let bounds = try XCTUnwrap(viewport.layer?.animation(forKey: "bounds"))
                    XCTAssertEqual(bounds.duration, speed.duration)
                    XCTAssertEqual(bounds.beginTime, path.beginTime)
                    XCTAssertEqual(viewport.layer?.animation(forKey: "position")?.beginTime, path.beginTime)
                }
                XCTAssertEqual(viewport.bounds.height, surface.targetRect.height)
                XCTAssertEqual(viewport.bounds.maxY, surface.bounds.height)
                let commits = surface.layoutCommitCount
                surface.update(state: board, animated: true)
                XCTAssertEqual(surface.layoutCommitCount, commits)

                board.closeUsage()
                surface.update(state: board, animated: true)
                XCTAssertTrue(board.usageTransitionActive)
                surface.update(state: board, animated: true)
                XCTAssertTrue(board.usageTransitionActive, "Unchanged refresh preserves the outgoing usage page")
                XCTAssertEqual(surface.glassContourMotion?.duration ?? viewport.layer?.animation(forKey: "bounds")?.duration,
                    speed.duration)
                surface.update(state: board, animated: false)
                XCTAssertFalse(board.usageTransitionActive)
                XCTAssertNil(viewport.layer?.animation(forKey: "bounds"))
            }
        }
    }

    @MainActor
    func testContourSettlesOnceAfterDataRefreshAndReversal() async {
        _ = NSApplication.shared
        let board = IslandBoardState()
        let model = IslandLiveStore()
        board.update(model.display(english: true, remaining: 80, enabled: true, privacy: false), reduceMotion: false)
        let surface = IslandNotchSurface(state: board, shouldReduceTransparency: { false })
        surface.frame = CGRect(x: 0, y: 0, width: 760, height: 600)
        surface.update(state: board, animated: false)
        let settled = expectation(description: "final contour settled once")
        settled.assertForOverFulfill = true
        surface.onContourSettled = { settled.fulfill() }
        board.preview()
        surface.update(state: board, animated: true)
        board.collapse()
        surface.update(state: board, animated: true)
        for quota in 81...85 {
            board.update(model.display(english: true, remaining: quota, enabled: true, privacy: false), reduceMotion: false)
            surface.update(state: board, animated: true)
        }
        if let motion = surface.glassContourMotion {
            surface.presentGlassContour(motion.to, for: motion, finished: true)
            surface.presentGlassContour(motion.to, for: motion, finished: true)
        }
        await fulfillment(of: [settled], timeout: 1)
        let canceled = expectation(description: "disable motion invalidates the pending callback")
        canceled.isInverted = true
        surface.onContourSettled = { canceled.fulfill() }
        board.preview()
        surface.update(state: board, animated: true)
        if let motion = surface.glassContourMotion {
            surface.presentGlassContour(motion.to, for: motion, finished: true)
        }
        surface.update(state: board, animated: false)
        await fulfillment(of: [canceled], timeout: 0.5)
        XCTAssertTrue(surface.containsSurfacePoint(CGPoint(x: surface.targetRect.midX, y: surface.targetRect.midY)))
    }

    @MainActor
    func testLivePreviewKeepsBudgetAndPausesOffWindow() throws {
        for effect in [AppPreferences.CodexActivityProgressEffect.stateSmoke, .dropField, .sloshFlow] {
            let host = CodexActivityStateSmokePreviewHostView(effect: effect)
            host.frame = CGRect(x: 0, y: 0, width: 210, height: 56)
            host.update(effect: effect, reduceMotion: false, cornerRadius: 4)
            host.layoutSubtreeIfNeeded()
            let metal = try XCTUnwrap(host.subviews.first as? MTKView)
            XCTAssertEqual(metal.preferredFramesPerSecond, 24)
            XCTAssertFalse(metal.autoResizeDrawable)
            XCTAssertEqual(metal.drawableSize, CGSize(width: 210, height: 56))
            XCTAssertTrue(metal.isPaused, "Detached previews must not render in the background")
            XCTAssertEqual(host.layer?.cornerRadius, 4)
            XCTAssertEqual(metal.layer?.cornerRadius, 4)
            XCTAssertTrue(metal.layer?.masksToBounds == true)
            XCTAssertNil(host.hitTest(CGPoint(x: 10, y: 10)))
            host.update(effect: effect, reduceMotion: true, playbackEnabled: false)
            host.stop()
            XCTAssertTrue(metal.isPaused)
        }
    }
}
