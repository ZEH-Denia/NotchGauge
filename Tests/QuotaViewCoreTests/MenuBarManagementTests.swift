import ApplicationServices
import CoreGraphics
import Foundation
import XCTest
@testable import NotchGauge

final class MenuBarManagementTests: XCTestCase {
    private let hiddenAppsKey = "menuBarManagement.hiddenApps"
    private let shownAppsKey = "menuBarManagement.temporarilyShown"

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
