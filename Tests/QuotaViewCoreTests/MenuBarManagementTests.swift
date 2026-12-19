import ApplicationServices
import CoreGraphics
import Foundation
import XCTest
@testable import NotchGauge

final class MenuBarManagementTests: XCTestCase {
    private let hiddenAppsKey = "menuBarManagement.hiddenApps"
    private let shownAppsKey = "menuBarManagement.temporarilyShown"

    private func fixture(_ name: String) -> SystemMenuBar.Owner {
        .init(bundleID: "test." + name, name: name, settingsNames: [name], itemCount: 1)
    }

    func testRelativeOrderDoesNotGuessAcrossDisplaysOrRearrangedNeighbors() throws {
        let position = try XCTUnwrap(MenuBarPosition(screen: "A", id: "x", order: ["a", "x", "b"]))
        XCTAssertEqual(position.check(screen: "A", id: "x", order: ["a", "x", "b"]), .matches)
        XCTAssertEqual(position.check(screen: "A", id: "x", order: ["x", "a", "b"]),
                       .misplaced(neighbor: "a", direction: 1))
        XCTAssertEqual(position.check(screen: "A", id: "x", order: ["b", "x"]),
                       .misplaced(neighbor: "b", direction: -1))
        XCTAssertEqual(position.check(screen: "B", id: "x", order: ["x", "a", "b"]), .unknown)
        XCTAssertEqual(position.check(screen: "A", id: "x", order: ["x", "b", "a"]), .unknown)
        XCTAssertNil(MenuBarPosition(screen: "A", id: "x", order: ["x", "x"]))
    }

    func testMissingImmediateNeighborUsesSameScreenFallback() throws {
        let anchor = try XCTUnwrap(MenuBarPosition(screen: "A", id: "target", order: ["a", "b", "target", "c", "d"]))
        XCTAssertEqual(anchor.check(screen: "A", id: "target", order: ["target", "a", "d"]),
                       .misplaced(neighbor: "a", direction: 1))
        XCTAssertEqual(anchor.check(screen: "A", id: "target", order: ["a", "target", "d"]), .matches)
        XCTAssertEqual(anchor.check(screen: "A", id: "target", order: ["d", "target", "a"]), .unknown)
        XCTAssertEqual(anchor.check(screen: "B", id: "target", order: ["a", "target", "d"]), .unknown)
        let legacy = try JSONDecoder().decode(MenuBarPosition.self, from: Data(#"{"screen":"A","right":"d"}"#.utf8))
        XCTAssertEqual(legacy.check(screen: "A", id: "target", order: ["target", "d"]), .matches)
    }

    @MainActor
    func testEightAppRoundTripPreservesThreeVisibleAndRestoresFiveHidden() async throws {
        let key = "NotchGaugeTests.roundtrip." + UUID().uuidString
        let local = try XCTUnwrap(UserDefaults(suiteName: key))
        let peer = try XCTUnwrap(UserDefaults(suiteName: key + ".peer"))
        defer {
            local.removePersistentDomain(forName: key)
            peer.removePersistentDomain(forName: key + ".peer")
        }
        let apps = (0..<8).map { fixture("App\($0)") }
        local.set(try JSONEncoder().encode(Array(apps[0..<3])), forKey: hiddenAppsKey)
        let original = try JSONEncoder().encode(Array(apps[1..<8]))
        peer.set(original, forKey: hiddenAppsKey)
        func load() -> IslandMenuBarController {
            .init(preferences: AppPreferences(defaults: local), defaults: local,
                  bundleIdentifier: ActivityChannelIdentity.developmentBundleIdentifier, distributionDefaults: { peer })
        }
        let controller = load()
        let previous = Set(apps.prefix(5).map(\.bundleID))
        var hidden = previous
        _ = await controller.setHiding(false) { show, owner, checkpoint in
            XCTAssertTrue(show)
            guard hidden.contains(owner.bundleID) else { return .unchanged }
            checkpoint()
            hidden.remove(owner.bundleID)
            return .changed
        }
        XCTAssertTrue(hidden.isEmpty)
        let resumed = load()
        XCTAssertEqual(Set(resumed.record.resumeOwners.map(\.bundleID)), previous)
        _ = await resumed.setHiding(true) { show, owner, _ in
            XCTAssertFalse(show)
            XCTAssertTrue(hidden.insert(owner.bundleID).inserted)
            return .changed
        }
        XCTAssertEqual(hidden, previous)
        XCTAssertEqual(load().hidden, Array(apps.prefix(3)))
        XCTAssertEqual(peer.data(forKey: hiddenAppsKey), original)
        XCTAssertTrue(load().record.resumeOwners.isEmpty)
    }

    @MainActor
    func testUnconfirmedPeerWriteSurvivesRestartAndDoesNotMistakeTrayForOrder() async throws {
        let key = "NotchGaugeTests.peerInterrupt." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        func load() -> IslandMenuBarController {
            .init(preferences: AppPreferences(defaults: defaults), defaults: defaults, bundleIdentifier: nil)
        }
        let owner = fixture("Peer")
        let job = MenuBarChange(owner: owner, kind: .otherVersion)
        _ = await load().change([job], enabled: false) { _, _, checkpoint in
            checkpoint()
            XCTAssertEqual(load().record.pending.first?.wasHidden, true)
            return .unconfirmed
        }
        let restored = load()
        let item = SystemMenuBar.Item(owner: owner, frame: .zero, element: AXUIElementCreateSystemWide(), isVisible: false)
        restored.reconcile(.init(items: [item]), screen: "A")
        XCTAssertEqual(restored.record.resumeOwners, [owner])
        restored.reconcile(.init(overflowExpanded: true), screen: "A")
        XCTAssertEqual(restored.placement[owner.bundleID], .overflow)
        _ = await restored.setHiding(true) { _, _, _ in .settingsInUse }
        let retry = load()
        XCTAssertEqual(retry.record.pending.first?.kind, .resumeOther)
        _ = await retry.change(retry.record.pending) { _, _, _ in .changed }
        XCTAssertTrue(load().hidden.isEmpty)
        XCTAssertTrue(load().record.resumeOwners.isEmpty)
    }

    func testASecondVersionCanHideAnAlreadyPausedAppWithoutChangingLocalSelection() {
        let local = fixture("Local")
        var record = MenuBarRecord(enabled: false, paused: [local])
        let peer = record.foreign([local, local])
        XCTAssertEqual(peer, [local])
        record.confirmed(.init(owner: local, kind: .otherVersion))
        XCTAssertEqual(record.paused, [local])
        XCTAssertTrue(record.hidden.isEmpty)
        XCTAssertTrue(record.foreign([local]).isEmpty, "Don't repeat an already-confirmed switch while waiting for an icon")
    }

    @MainActor
    func testMissingAppIsNotReportedAsRestoredUntilAnIconIsObserved() async throws {
        let key = "NotchGaugeTests.verify." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let owner = fixture("Later")
        defaults.set(try JSONEncoder().encode([owner]), forKey: hiddenAppsKey)
        let controller = IslandMenuBarController(preferences: AppPreferences(defaults: defaults), defaults: defaults, bundleIdentifier: nil)
        _ = await controller.setHiding(false) { _, _, _ in .changed }
        controller.reconcile(.init(), screen: "A")
        XCTAssertEqual(controller.placement[owner.bundleID], .waiting)
        XCTAssertEqual(controller.record.verifying, [owner])
        let item = SystemMenuBar.Item(owner: owner, frame: .zero,
                                      element: AXUIElementCreateSystemWide(), isVisible: true)
        controller.reconcile(.init(items: [item]), screen: "A")
        XCTAssertTrue(controller.placement.isEmpty)
        XCTAssertTrue(controller.record.verifying.isEmpty)
        XCTAssertEqual(controller.record.paused, [owner])
    }

    @MainActor
    func testPeerRestoresAndRehidesAcrossRestartWithoutChangingEitherSelection() async throws {
        let key = "NotchGaugeTests.peer." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let peer = try XCTUnwrap(UserDefaults(suiteName: key + ".stable"))
        defer {
            defaults.removePersistentDomain(forName: key)
            peer.removePersistentDomain(forName: key + ".stable")
        }
        let one = fixture("One"), two = fixture("Two")
        let original = try JSONEncoder().encode([one, two, two])
        peer.set(original, forKey: hiddenAppsKey)
        defaults.set(try JSONEncoder().encode([one]), forKey: hiddenAppsKey)
        let controller = IslandMenuBarController(preferences: AppPreferences(defaults: defaults),
            defaults: defaults, bundleIdentifier: ActivityChannelIdentity.developmentBundleIdentifier,
            distributionDefaults: { peer })
        XCTAssertEqual(controller.otherVersion, [two])
        var seen: [String] = []
        _ = await controller.setHiding(false) { allowed, owner, _ in
            XCTAssertTrue(allowed)
            XCTAssertEqual(controller.hidden, [one])
            seen.append(owner.name)
            return .changed
        }
        XCTAssertEqual(seen, ["One", "Two"])
        XCTAssertEqual(controller.record.paused, [one])
        XCTAssertEqual(peer.data(forKey: hiddenAppsKey), original)
        XCTAssertEqual(controller.record.resumeOwners, [one, two])
        let restarted = IslandMenuBarController(preferences: AppPreferences(defaults: defaults),
            defaults: defaults, bundleIdentifier: ActivityChannelIdentity.developmentBundleIdentifier,
            distributionDefaults: { peer })
        seen.removeAll()
        _ = await restarted.setHiding(true) { allowed, owner, _ in
            XCTAssertFalse(allowed)
            seen.append(owner.name)
            return .changed
        }
        XCTAssertEqual(seen, ["One", "Two"])
        XCTAssertEqual(restarted.hidden, [one])
        XCTAssertTrue(restarted.record.resumeOwners.isEmpty)
        XCTAssertEqual(peer.data(forKey: hiddenAppsKey), original)
    }

    @MainActor
    func testCrashCheckpointAndPassiveReconciliationOnlyAcceptObservedRestores() async throws {
        let key = "NotchGaugeTests.crash." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let one = fixture("One"), two = fixture("Two")
        defaults.set(try JSONEncoder().encode([one, two]), forKey: hiddenAppsKey)
        func load() -> IslandMenuBarController {
            .init(preferences: AppPreferences(defaults: defaults), defaults: defaults, bundleIdentifier: nil)
        }
        let controller = load()
        _ = await controller.setHiding(false) { _, owner, _ in
            if owner == one { return .changed }
            let atCrash = load()
            XCTAssertEqual(atCrash.record.pending.map(\.owner), [two])
            XCTAssertEqual(atCrash.record.paused, [one])
            XCTAssertEqual(controller.progress?.completed, 1)
            return .settingsInUse
        }
        let recovered = load()
        XCTAssertEqual(recovered.record.pending.first?.failure, .busy)
        recovered.reconcile(.init(), screen: "A")
        XCTAssertTrue(recovered.hidingEnabled)
        let item = SystemMenuBar.Item(owner: two, frame: .zero,
                                      element: AXUIElementCreateSystemWide(), isVisible: false)
        recovered.reconcile(.init(items: [item]), screen: "A")
        XCTAssertFalse(recovered.hidingEnabled)
        XCTAssertEqual(recovered.placement[two.bundleID], .overflow)
        XCTAssertTrue(load().record.pending.isEmpty)
        _ = await recovered.setHiding(true) { _, owner, _ in
            XCTAssertEqual(owner, one)
            return .unconfirmed
        }
        XCTAssertEqual(recovered.temporarilyShown, [two.bundleID])
        XCTAssertEqual(recovered.record.pending.count, 1)
        XCTAssertEqual(load().record.changes(enabling: false, other: []).count, 2)
    }

    @MainActor
    func testHidingSwitchRestoresAllAndRetriesOnlyUnconfirmedApps() async throws {
        let domain = "NotchGaugeTests.menuBar.toggle." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let owners = ["One", "Two", "Three"].map {
            SystemMenuBar.Owner(bundleID: "example." + $0, name: $0, settingsNames: [$0], itemCount: 2)
        }
        defaults.set(try JSONEncoder().encode(owners), forKey: hiddenAppsKey)
        defaults.set([owners[0].bundleID], forKey: shownAppsKey)
        func loadController() -> IslandMenuBarController {
            IslandMenuBarController(preferences: AppPreferences(defaults: defaults), defaults: defaults)
        }
        var controller = loadController()
        XCTAssertTrue(controller.hidingEnabled)
        var calls: [String] = []
        let first = await controller.setHiding(false) { allowed, owner, _ in
            XCTAssertTrue(allowed)
            calls.append(owner.name)
            return owner == owners[1] ? .unconfirmed : .unchanged
        }
        XCTAssertFalse(first)
        XCTAssertEqual(calls, ["One", "Two", "Three"])
        XCTAssertTrue(controller.hidingEnabled)
        XCTAssertEqual(controller.hidden, [owners[1]])
        XCTAssertTrue(controller.temporarilyShown.isEmpty)
        controller = loadController()
        let retry = await controller.setHiding(false) { allowed, owner, _ in
            XCTAssertTrue(allowed)
            XCTAssertEqual(owner, owners[1])
            return .changed
        }
        XCTAssertTrue(retry)
        controller = loadController()
        XCTAssertFalse(controller.hidingEnabled)
        XCTAssertTrue(controller.hidden.isEmpty)
        let resumed = await controller.setHiding(true) { allowed, _, _ in
            XCTAssertFalse(allowed)
            return .changed
        }
        XCTAssertTrue(resumed)
        controller = loadController()
        XCTAssertTrue(controller.hidingEnabled)
        XCTAssertEqual(controller.hidden.map(\.name).sorted(), ["One", "Three", "Two"])
    }

    @MainActor
    func testFirstShortcutClickStartsOnceAndWaitsForTheMenuBarItem() async {
        var events: [String] = []
        var probes = 0
        let result = await SystemMenuBar.openShortcut(startIfNeeded: {
            events.append("launch")
            return .starting
        }, probe: {
            events.append("probe")
            probes += 1
            return probes == 3 ? .resolved(.pressed(.opened)) : nil
        }, pause: {
            events.append("wait")
        })

        XCTAssertEqual(result, .pressed(.opened))
        XCTAssertEqual(events, ["launch", "probe", "wait", "probe", "wait", "probe"])
    }

    @MainActor
    func testShortcutDoesNotRevealIfTheMenuBarItemNeverBecomesReady() async {
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .running }, probe: {
            return nil
        }, timeout: .zero, pause: {
            XCTFail("A timed-out shortcut should stop checking its target")
        })

        XCTAssertEqual(result, .notReady)
    }

    @MainActor
    func testShortcutCanRevealAfterTheAppKeepsItsHiddenItemOutOfAccessibility() async {
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .running }, probe: {
            return .hiddenItemNotExposed
        }, timeout: .zero)

        XCTAssertEqual(result, .needsReveal)
    }

    @MainActor
    func testShortcutCanOpenDirectlyWhenAnInitiallyAbsentIconRegisters() async {
        var probes = 0
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .running }, probe: {
            probes += 1
            return probes == 1 ? .hiddenItemNotExposed : .resolved(.pressed(.opened))
        }, pause: {})

        XCTAssertEqual(result, .pressed(.opened))
        XCTAssertEqual(probes, 2)
    }

    @MainActor
    func testRecentlyStartedAppKeepsWaitingForItsSlowMenuBarItem() async {
        var time = ContinuousClock.now
        var probes = 0
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .starting }, probe: {
            probes += 1
            return probes == 4 ? .resolved(.pressed(.opened)) : .hiddenItemNotExposed
        }, now: { time }, pause: {
            time += .milliseconds(1500)
        })

        XCTAssertEqual(result, .pressed(.opened))
        XCTAssertEqual(probes, 4)
    }

    func testAutomaticRevealLeavesAnExistingSettingsWindowOnItsCurrentPage() {
        XCTAssertTrue(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: false,
            windowCount: nil, isActive: false, userConfirmed: false))
        XCTAssertTrue(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: true,
            windowCount: 0, isActive: false, userConfirmed: false))
        XCTAssertFalse(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: true,
            windowCount: 0, isActive: true, userConfirmed: false))
        XCTAssertFalse(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: true,
            windowCount: 1, isActive: false, userConfirmed: false))
        XCTAssertFalse(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: true,
            windowCount: nil, isActive: false, userConfirmed: false))
        XCTAssertTrue(MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: true,
            windowCount: 1, isActive: true, userConfirmed: true))
    }

    @MainActor
    func testShortcutCanRevealAnItemThatIsReadyButCannotBePressedWhileHidden() async {
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .running }, probe: {
            return .resolved(.needsReveal)
        }, pause: {
            XCTFail("A ready item should not wait for another probe")
        })

        XCTAssertEqual(result, .needsReveal)
    }

    @MainActor
    func testShortcutStopsWhenTheTargetCannotBeLaunched() async {
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { nil }, probe: {
            XCTFail("The target failed to launch")
            return nil
        })

        XCTAssertEqual(result, .appUnavailable)
    }

    @MainActor
    func testShortcutDoesNotRepeatAnUnconfirmedPress() async {
        var presses = 0
        let result = await SystemMenuBar.openShortcut(startIfNeeded: { .running }, probe: {
            presses += 1
            return .resolved(.pressed(.unconfirmed))
        }, pause: {
            XCTFail("A second press could dismiss the menu that just opened")
        })

        XCTAssertEqual(result, .pressed(.unconfirmed))
        XCTAssertEqual(presses, 1)
    }

    func testShortcutPermissionNoticeDoesNotEnterApplicationModalSession() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let controller = repo.appendingPathComponent("Sources/QuotaView/Island/Core/IslandMenuBarController.swift")
        let source = try String(contentsOf: controller, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "private func reportMissingMenuAccess("))
        let end = try XCTUnwrap(source.range(of: "private func reportFailure(", range: start.upperBound..<source.endIndex))
        let notice = source[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(notice.contains("runModal"))
        XCTAssertTrue(notice.contains("makeKeyAndOrderFront"))
    }

    @MainActor
    func testAccessibilityRequestLeavesMainThreadBeforeOpeningSettings() async {
        let requested = expectation(description: "Accessibility was requested")
        await openAccessibilitySettings(requestAccess: true, requestIfNeeded: {
            XCTAssertFalse(Thread.isMainThread)
            requested.fulfill()
        }, openPane: {
            XCTAssertTrue(Thread.isMainThread)
            self.wait(for: [requested], timeout: 0)
        })
    }

    @MainActor
    func testAccessibilitySettingsCanOpenWithoutRequestingPermission() async {
        var opened = false
        await openAccessibilitySettings(requestAccess: false, requestIfNeeded: {
            XCTFail("Opening settings alone must not request permission")
        }, openPane: {
            opened = true
        })
        XCTAssertTrue(opened)
    }

    @MainActor
    func testHiddenMenuBarMigrationImportsPersistedDevelopmentShortcuts() throws {
        try withMenuBarDefaults { stable, development in
            let owner = SystemMenuBar.Owner(bundleID: "example.menu-buddy", name: "Menu Buddy",
                                           settingsNames: ["Menu Buddy"], itemCount: 2)
            let data = try JSONEncoder().encode([owner])
            development.set(data, forKey: hiddenAppsKey)
            development.set([owner.bundleID], forKey: shownAppsKey)

            let controller = IslandMenuBarController(preferences: AppPreferences(defaults: stable),
                defaults: stable, bundleIdentifier: ActivityChannelIdentity.distributionBundleIdentifier,
                developmentDefaults: { development })

            XCTAssertEqual(controller.hidden, [owner])
            XCTAssertEqual(stable.data(forKey: hiddenAppsKey), data)
            XCTAssertTrue(controller.temporarilyShown.isEmpty)
            XCTAssertNil(stable.object(forKey: shownAppsKey))
            XCTAssertEqual(development.data(forKey: hiddenAppsKey), data)
        }
    }

    @MainActor
    func testHiddenMenuBarMigrationPreservesStableChoicesAndIntentionalEmptyList() throws {
        try withMenuBarDefaults { stable, development in
            let previous = SystemMenuBar.Owner(bundleID: "example.from-development", name: "Development",
                                               settingsNames: [], itemCount: 1)
            let current = SystemMenuBar.Owner(bundleID: "example.from-stable", name: "Stable",
                                              settingsNames: [], itemCount: 1)
            development.set(try JSONEncoder().encode([previous]), forKey: hiddenAppsKey)
            for saved in [[current], []] {
                let data = try JSONEncoder().encode(saved)
                stable.set(data, forKey: hiddenAppsKey)

                let controller = IslandMenuBarController(preferences: AppPreferences(defaults: stable),
                    defaults: stable, bundleIdentifier: ActivityChannelIdentity.distributionBundleIdentifier,
                    developmentDefaults: { development })

                XCTAssertEqual(controller.hidden, saved)
                XCTAssertEqual(stable.data(forKey: hiddenAppsKey), data)
            }
        }
    }

    @MainActor
    func testHiddenMenuBarMigrationSkipsDevelopmentBundlesAndMalformedData() throws {
        try withMenuBarDefaults { stable, development in
            let owner = SystemMenuBar.Owner(bundleID: "example.menu-buddy", name: "Menu Buddy",
                                           settingsNames: [], itemCount: 1)
            development.set(try JSONEncoder().encode([owner]), forKey: hiddenAppsKey)
            let developmentController = IslandMenuBarController(preferences: AppPreferences(defaults: stable),
                defaults: stable, bundleIdentifier: ActivityChannelIdentity.developmentBundleIdentifier,
                developmentDefaults: { development })
            XCTAssertTrue(developmentController.hidden.isEmpty)
            XCTAssertNil(stable.object(forKey: hiddenAppsKey))

            development.set(Data("Invalid records".utf8), forKey: hiddenAppsKey)
            let stableController = IslandMenuBarController(preferences: AppPreferences(defaults: stable),
                defaults: stable, bundleIdentifier: ActivityChannelIdentity.distributionBundleIdentifier,
                developmentDefaults: { development })
            XCTAssertTrue(stableController.hidden.isEmpty)
            XCTAssertNil(stable.object(forKey: hiddenAppsKey))
        }
    }

    @MainActor
    private func withMenuBarDefaults(_ test: (UserDefaults, UserDefaults) throws -> Void) throws {
        let stableDomain = "NotchGaugeTests.menuBar.stable." + UUID().uuidString
        let developmentDomain = "NotchGaugeTests.menuBar.development." + UUID().uuidString
        let stable = try XCTUnwrap(UserDefaults(suiteName: stableDomain))
        let development = try XCTUnwrap(UserDefaults(suiteName: developmentDomain))
        defer {
            stable.removePersistentDomain(forName: stableDomain)
            development.removePersistentDomain(forName: developmentDomain)
        }
        try test(stable, development)
    }

    @MainActor
    func testSnapshotCountsAnAppsVisibleAndOverflowIconsTogether() {
        let owner = SystemMenuBar.Owner(bundleID: "example.mixed-icons", name: "Example", settingsNames: ["Example"], itemCount: 1)
        let element = AXUIElementCreateSystemWide()
        let visible = SystemMenuBar.Item(owner: owner, frame: CGRect(x: 300, y: 0, width: 25, height: 25),
                                         element: element, isVisible: true)
        let overflow = SystemMenuBar.Item(owner: owner, frame: CGRect(x: 90, y: 0, width: 25, height: 25),
                                          element: element, isVisible: false)
        let snapshot = SystemMenuBar.ItemSnapshot(items: [overflow, visible])
        XCTAssertEqual(snapshot.visible.map(\.frame), [visible.frame])
        XCTAssertEqual(snapshot.overflow.map(\.frame), [overflow.frame])
        XCTAssertEqual(snapshot.visible.map(\.owner.itemCount), [2])
        XCTAssertEqual(snapshot.overflow.map(\.owner.itemCount), [2])
    }

    func testObservedMenuIsWatchedUntilItCloses() {
        var watcher = MenuBarManagementPolicy.MenuWatch()
        XCTAssertEqual(watcher.poll(isOpen: true, elapsed: .seconds(1), canRehide: true), .wait)
        XCTAssertEqual(watcher.poll(isOpen: true, elapsed: .seconds(90), canRehide: true), .wait)
        XCTAssertEqual(watcher.poll(isOpen: nil, elapsed: .seconds(91), canRehide: true), .wait)
        XCTAssertEqual(watcher.poll(isOpen: false, elapsed: .seconds(92), canRehide: false), .wait)
        XCTAssertEqual(watcher.poll(isOpen: false, elapsed: .seconds(93), canRehide: true), .rehide)
    }

    func testUnobservableMenuKeepsManualRecoveryAvailable() {
        var watcher = MenuBarManagementPolicy.MenuWatch()
        XCTAssertEqual(watcher.poll(isOpen: false, elapsed: .seconds(1), canRehide: true), .wait)
        XCTAssertEqual(watcher.poll(isOpen: nil, elapsed: .seconds(2), canRehide: true), .manual)
    }

    @MainActor
    func testMenuBarSettingsRecognizeLocalizationsOutsideTheAppLanguages() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Menu bar management requires macOS 27") }
        let titles = SystemMenuBar.settingsTitles
        XCTAssertTrue(titles.heading.contains("メニューバーコントロール"))
        XCTAssertTrue(titles.open.contains("メニューバーコントロール…"))
        XCTAssertTrue(titles.open.contains("Menüleistensteuerung\u{00A0}…"))
        XCTAssertTrue(titles.open.contains("選單列控制項目⋯"))
        XCTAssertTrue(titles.close.contains("完了"))
        XCTAssertTrue(titles.close.contains("Terminé"))
    }

    func testSwitchMatchingRejectsAmbiguousNames() {
        XCTAssertNil(MenuBarManagementPolicy.switchIndex(names: ["Example", "Example"], appNames: ["Example"]))
        XCTAssertEqual(MenuBarManagementPolicy.switchIndex(names: ["Not Example", "Example"], appNames: ["Example"]), 1)
        XCTAssertNil(MenuBarManagementPolicy.switchIndex(names: ["Example Dev"], appNames: ["Example"]))
        XCTAssertNil(MenuBarManagementPolicy.switchIndex(
            names: ["Example", "Example", "Example Dev"], appNames: ["Example", "Example Dev"]
        ))
    }

    func testSortUsesRequestedSideAndRejectsOverlap() {
        let source = CGRect(x: 420, y: 0, width: 28, height: 25)
        let left = CGRect(x: 390, y: 0, width: 30, height: 25)
        let right = CGRect(x: 448, y: 0, width: 28, height: 25)
        XCTAssertLessThan(MenuBarManagementPolicy.dropPoint(from: source, beside: left, direction: -1)!.x, left.midX)
        XCTAssertGreaterThan(MenuBarManagementPolicy.dropPoint(from: source, beside: right, direction: 1)!.x, right.midX)
        XCTAssertNil(MenuBarManagementPolicy.dropPoint(from: source, beside: left, direction: 1))
        XCTAssertNil(MenuBarManagementPolicy.dropPoint(from: source, beside: source, direction: -1))
    }

    func testSortRejectsFramesOnDifferentBars() {
        let source = CGRect(x: 420, y: 0, width: 28, height: 25)
        let otherDisplay = CGRect(x: 448, y: 630, width: 28, height: 25)
        XCTAssertNil(MenuBarManagementPolicy.dropPoint(from: source, beside: otherDisplay, direction: 1))
    }

    func testPartiallyOverlappingTargetsAreAmbiguous() {
        let frame = CGRect(x: 100, y: 0, width: 28, height: 25)
        let overlap = CGRect(x: 110, y: 0, width: 28, height: 25)
        let adjacent = CGRect(x: 128, y: 0, width: 28, height: 25)
        XCTAssertTrue(MenuBarManagementPolicy.overlaps(frame, overlap))
        XCTAssertFalse(MenuBarManagementPolicy.overlaps(frame, adjacent))
    }

    func testIslandHiddenIconsFitInOneRowAndWrapAtTheAvailableWidth() {
        let width = 2 * IslandHiddenMenuBarLayout.horizontalInset
            + 4 * IslandHiddenMenuBarLayout.buttonSize + 3 * IslandHiddenMenuBarLayout.gap
        let single = IslandHiddenMenuBarLayout(count: 1, width: width, availableHeight: 300)
        XCTAssertEqual(single.rows, [0..<1])
        XCTAssertEqual(single.stripWidth, width)
        let wrapped = IslandHiddenMenuBarLayout(count: 9, width: width, availableHeight: 300)
        XCTAssertEqual(wrapped.rows, [0..<4, 4..<8, 8..<9])
        XCTAssertEqual(wrapped.visibleRowCount, 3)
    }

    func testIslandHiddenIconsKeepEveryItemReachableInATallList() {
        let width = 2 * IslandHiddenMenuBarLayout.horizontalInset
            + 3 * IslandHiddenMenuBarLayout.buttonSize + 2 * IslandHiddenMenuBarLayout.gap
        let oneRow = IslandHiddenMenuBarLayout(count: 1, width: width, availableHeight: 300)
        let crowded = IslandHiddenMenuBarLayout(count: 37, width: width, availableHeight: oneRow.height)
        XCTAssertEqual(crowded.visibleRowCount, 1)
        XCTAssertEqual(crowded.height, oneRow.height)
        XCTAssertEqual(crowded.rows.flatMap(Array.init), Array(0..<37))
    }

    func testIslandHiddenIconLayerDoesNotReserveSpaceWhenItCannotBeShown() {
        XCTAssertEqual(IslandHiddenMenuBarLayout(count: 0, width: 200, availableHeight: 300).height, 0)
        XCTAssertEqual(IslandHiddenMenuBarLayout(count: 4, width: 200, availableHeight: 5).height, 0)
        XCTAssertEqual(IslandHiddenMenuBarLayout(count: 4, width: 5, availableHeight: 300).height, 0)
    }

    @MainActor
    func testIslandBudgetIncludesTheIconLayerOnTheExpandedTasksPage() {
        let board = IslandBoardState()
        let model = IslandLiveStore()
        board.setGeometry(.init(frame: CGRect(x: 0, y: 0, width: 1280, height: 600)))
        board.update(model.display(english: false, remaining: nil, enabled: true, privacy: false), reduceMotion: true)
        board.pin()
        let initialHeight = board.expandedHeight
        board.updateHiddenMenuBarItems([.init(bundleID: "example.hidden-icon-fixture", name: "Fixture", settingsNames: [], itemCount: 2)])
        XCTAssertEqual(board.hiddenMenuBarItems.map(\.index), [0, 1])
        XCTAssertGreaterThan(board.hiddenMenuBarLayout.height, 0)
        XCTAssertEqual(board.expandedHeight, initialHeight + board.hiddenMenuBarLayout.height)
        board.openUsage()
        XCTAssertEqual(board.hiddenMenuBarLayout.height, 0)
        board.closeUsage()
        board.update(model.display(english: false, remaining: nil, enabled: true, privacy: true), reduceMotion: true)
        XCTAssertEqual(board.hiddenMenuBarLayout.height, 0)
        board.update(model.display(english: false, remaining: nil, enabled: true, privacy: false), reduceMotion: true)
        board.collapse()
        XCTAssertEqual(board.hiddenMenuBarLayout.height, 0)
    }

    @MainActor
    func testIslandHiddenIconLayerMatchesTaskCardWidthWithAndWithoutRail() throws {
        let board = IslandBoardState()
        let model = IslandLiveStore()
        board.setGeometry(.init(frame: CGRect(x: 0, y: 0, width: 1280, height: 600)))
        board.update(model.display(english: false, remaining: nil, enabled: true, privacy: false), reduceMotion: true)
        board.pin()
        board.updateHiddenMenuBarItems([.init(bundleID: "example.hidden-icon-fixture", name: "Fixture", settingsNames: [], itemCount: 2)])
        XCTAssertFalse(board.showsScrollRail)
        let plainWidth = board.rowWidth
        XCTAssertEqual(board.hiddenMenuBarLayout.stripWidth, plainWidth)

        let now = Date()
        for index in 1...5 {
            let event = try JSONSerialization.data(withJSONObject: ["method": "turn/started", "params": [
                "threadId": "width-task-\(index)", "turn": ["id": "width-turn-\(index)", "startedAtMs": now.timeIntervalSince1970 * 1000]
            ]])
            model.receive(event, at: now)
        }
        board.update(model.display(english: false, remaining: nil, enabled: true, privacy: false), reduceMotion: true)
        XCTAssertTrue(board.showsScrollRail)
        XCTAssertLessThan(board.rowWidth, plainWidth)
        XCTAssertEqual(board.hiddenMenuBarLayout.stripWidth, board.rowWidth)
    }
}
