import AppKit
import Foundation
import XCTest
@testable import NotchGauge

final class IslandAttentionSmokeTests: XCTestCase {
    private let now = Date()

    @MainActor private func event(_ model: IslandLiveStore, _ method: String, _ thread: String, id: Int? = nil) {
        var params: [String: Any] = ["threadId": thread, "turnId": "turn"]
        switch method {
        case "turn/started": params["turn"] = ["id": "turn"]
        case "turn/completed": params["turn"] = ["id": "turn", "status": "completed"]
        case "serverRequest/resolved": params["requestId"] = id
        default: params["command"] = "swift build"
        }
        var message: [String: Any] = ["method": method, "params": params]
        if let id, method != "serverRequest/resolved" { message["id"] = id }
        model.receive(try! JSONSerialization.data(withJSONObject: message), at: now)
    }

    @MainActor private func update(_ board: IslandBoardState, _ model: IslandLiveStore,
                                   after seconds: TimeInterval = 0, privacy: Bool = false) {
        let time = now.addingTimeInterval(seconds)
        let display = model.display(english: false, remaining: nil, enabled: true, privacy: privacy, at: time)
        board.update(display, reduceMotion: true, now: time)
    }

    @MainActor func testSelectionPersistsAndSceneOverrideDoesNotOverwritePreferences() throws {
        let suite = "NotchGauge.AttentionSmoke.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = IslandAttentionController(defaults: defaults, register: { _, _ in [] })
        XCTAssertEqual(controller.effectivePopups, Set(IslandPopupEvent.allCases))
        XCTAssertTrue(controller.shortcuts.isEmpty)
        controller.popups = [.newTask]
        controller.shortcuts = [.usage, .nextRequest]
        controller.focusOnly = true
        XCTAssertEqual(controller.effectivePopups, [.request])
        let restored = IslandAttentionController(defaults: defaults, register: { _, _ in [] })
        XCTAssertEqual(restored.effectivePopups, [.newTask])
        XCTAssertEqual(restored.shortcuts, [.usage, .nextRequest])
        restored.requestsOnly = true
        XCTAssertEqual(restored.effectivePopups, [.request])
        restored.requestsOnly = false
        XCTAssertEqual(restored.effectivePopups, [.newTask])
        restored.reset()
        XCTAssertEqual(restored.effectivePopups, Set(IslandPopupEvent.allCases))
        XCTAssertTrue(restored.shortcuts.isEmpty)
    }

    @MainActor func testCompletionBurstSharesOneDeadlineAndLeavesManualPagesAlone() {
        let model = IslandLiveStore(), board = IslandBoardState()
        board.setAttentionOptions([.completion], snoozed: false)
        update(board, model)
        for thread in ["A", "B", "C"] { event(model, "turn/started", thread) }
        update(board, model)
        XCTAssertTrue(board.compact)
        event(model, "turn/completed", "A")
        update(board, model, after: 1)
        XCTAssertEqual(board.automaticPreviewDeadline, now.addingTimeInterval(4))
        event(model, "turn/completed", "B")
        update(board, model, after: 2)
        XCTAssertEqual(board.automaticPreviewDeadline, now.addingTimeInterval(5))
        board.finishAutomaticPreview(at: now.addingTimeInterval(4))
        XCTAssertFalse(board.compact)
        board.finishAutomaticPreview(at: now.addingTimeInterval(5))
        XCTAssertTrue(board.compact)
        board.openUsage()
        event(model, "turn/completed", "C")
        update(board, model, after: 6)
        board.setAttentionOptions([], snoozed: true)
        XCTAssertTrue(board.showsUsage)
        XCTAssertNil(board.automaticPreviewDeadline)
    }

    @MainActor func testQuietDeadlineSurvivesRestartAndOnlyRevealsStillWaitingRequests() throws {
        let suite = "NotchGauge.QuietSmoke.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = IslandLiveStore(), board = IslandBoardState()
        let controller = IslandAttentionController(defaults: defaults, register: { _, _ in [] })
        controller.snooze(.fifteenMinutes, now: now)
        XCTAssertEqual(controller.quietUntil, now.addingTimeInterval(900))
        let restored = IslandAttentionController(defaults: defaults, register: { _, _ in [] })
        restored.start(board: board)
        defer { restored.stop() }
        XCTAssertTrue(restored.isSnoozed(at: now.addingTimeInterval(899)))
        XCTAssertFalse(restored.isSnoozed(at: now.addingTimeInterval(900)))
        update(board, model)
        for (index, thread) in ["A", "B"].enumerated() {
            event(model, "turn/started", thread)
            event(model, "item/commandExecution/requestApproval", thread, id: index + 1)
        }
        update(board, model)
        XCTAssertTrue(board.compact)
        XCTAssertEqual(board.attentionCount, 2)
        event(model, "serverRequest/resolved", "A", id: 1)
        update(board, model, after: 5)
        restored.reconcileExpiry(at: now.addingTimeInterval(900))
        XCTAssertNil(restored.quietUntil)
        XCTAssertEqual(board.approval?.request.protocolRequest?.threadID, "B")
        XCTAssertNil(board.automaticPreviewDeadline)
        board.collapse()
        restored.snooze(.oneHour, now: now)
        XCTAssertEqual(restored.quietUntil, now.addingTimeInterval(3600))
        restored.cancelSnooze()
        XCTAssertTrue(board.compact, "Explicitly dismissed requests must not be replayed")
        XCTAssertNil(IslandAttentionController(defaults: defaults).quietUntil)
    }

    @MainActor func testUsageDismissalAndExpiryDuringLockPreserveUnseenRequest() {
        let model = IslandLiveStore(), board = IslandBoardState()
        board.setAttentionOptions([.request], snoozed: true)
        update(board, model)
        event(model, "turn/started", "A")
        event(model, "item/commandExecution/requestApproval", "A", id: 1)
        update(board, model)
        board.openUsage()
        board.collapse()
        board.update(model.display(english: false, remaining: nil, enabled: false, privacy: false), reduceMotion: true)
        board.setAttentionOptions([.request], snoozed: false)
        XCTAssertTrue(board.compact)
        update(board, model, after: 2)
        XCTAssertEqual(board.approval?.request.protocolRequest?.threadID, "A")
        board.collapse()
        update(board, model, after: 3)
        XCTAssertTrue(board.compact)
    }

    @MainActor func testDisabledRequestPopupDoesNotSuppressOtherEnabledEvents() {
        let model = IslandLiveStore(), board = IslandBoardState()
        board.setAttentionOptions([.completion], snoozed: false)
        update(board, model)
        event(model, "turn/started", "A")
        event(model, "turn/started", "B")
        event(model, "item/commandExecution/requestApproval", "A", id: 1)
        update(board, model)
        XCTAssertTrue(board.compact)
        event(model, "turn/completed", "B")
        update(board, model, after: 1)
        XCTAssertEqual(board.automaticPreviewDeadline, now.addingTimeInterval(4))
        board.finishAutomaticPreview(at: now.addingTimeInterval(4))
        XCTAssertTrue(board.compact)
        XCTAssertEqual(board.attentionCount, 1)
    }

    @MainActor func testTomorrowUsesNextLocalMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let evening = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 12, day: 31, hour: 23, minute: 50)))
        XCTAssertEqual(IslandQuietPeriod.tomorrow.end(from: evening, calendar: calendar), evening.addingTimeInterval(600))
    }

    @MainActor func testRequestClocksSurvivePollingAndQueueSwitchesWithoutApproval() throws {
        let model = IslandLiveStore(), board = IslandBoardState()
        board.setAttentionOptions([.request], snoozed: false)
        board.onConfirmation = { _, _, _ in XCTFail("Navigation must never submit a response") }
        board.onNextRequest = { model.nextRequest($0) }
        update(board, model)
        event(model, "turn/started", "A")
        update(board, model)
        XCTAssertTrue(board.compact)
        event(model, "item/commandExecution/requestApproval", "A", id: 1)
        update(board, model, after: 10)
        let first = try XCTUnwrap(board.approval?.task)
        XCTAssertEqual(board.attentionSince(for: first), now.addingTimeInterval(10))
        event(model, "item/commandExecution/requestApproval", "A", id: 2)
        update(board, model, after: 20)
        XCTAssertEqual(board.attentionSince(for: first), now.addingTimeInterval(10))
        board.performShortcut(.nextRequest)
        update(board, model, after: 30)
        XCTAssertEqual(board.attentionSince(for: first), now.addingTimeInterval(20))
        board.performShortcut(.nextRequest)
        update(board, model, after: 40)
        XCTAssertEqual(board.attentionSince(for: first), now.addingTimeInterval(10))
        XCTAssertEqual(IslandAttentionElapsed.duration(since: now, at: now.addingTimeInterval(-1)), "00:00")
        XCTAssertEqual(IslandAttentionElapsed.duration(since: now, at: now.addingTimeInterval(91)), "01:31")
        XCTAssertEqual(IslandAttentionElapsed.duration(since: now, at: now.addingTimeInterval(3601)), "1:00:01")
        update(board, model, after: 45, privacy: true)
        XCTAssertNil(board.attentionSince(for: first))
        XCTAssertNil(board.approval)
    }

    @MainActor func testEscapeDismissesOnlyOneLayerWhenAppKitEndsTrackingFirst() {
        let route = IslandBoardController.shouldRouteEscape(pressedAt:repeatPress:menuDismissedAt:)
        XCTAssertTrue(route(4.0, false, nil))
        XCTAssertFalse(route(3.99, false, 4.0))
        XCTAssertFalse(route(4.01, false, 4.0))
        XCTAssertFalse(route(4.4, true, 4.0))
        XCTAssertTrue(route(4.4, false, 4.0))
    }

    func testLocalKeyMatchingRequiresTheExactChordAndHandlesCapsLock() {
        let flags: NSEvent.ModifierFlags = [.control, .option, .command]
        for action in IslandShortcutAction.allCases {
            let key = UInt16(action.keyCode)
            XCTAssertEqual(IslandShortcutAction.matching(keyCode: key, flags: flags), action)
            XCTAssertEqual(IslandShortcutAction.matching(keyCode: key, flags: flags.union(.capsLock)), action)
            XCTAssertNil(IslandShortcutAction.matching(keyCode: key, flags: flags.union(.shift)))
            XCTAssertNil(IslandShortcutAction.matching(keyCode: key, flags: flags.subtracting(.control)))
        }
        XCTAssertNil(IslandShortcutAction.matching(keyCode: 53, flags: flags))
    }

    @MainActor func testGlobalShortcutRegistrationFailurePrivacyAndCleanup() async throws {
        let suite = "NotchGauge.ShortcutSmoke.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = IslandLiveStore(), board = IslandBoardState()
        var active = Set<IslandShortcutAction>()
        var invoke: ((IslandShortcutAction) -> Void)?
        let ready = expectation(description: "Register only enabled shortcuts")
        let controller = IslandAttentionController(defaults: defaults, register: { actions, perform in
            active = actions.subtracting([.usage])
            invoke = perform
            if !actions.isEmpty { ready.fulfill() }
            return actions.intersection([.usage])
        })
        controller.start(board: board)
        defer { controller.stop() }
        controller.shortcuts = Set(IslandShortcutAction.allCases)
        XCTAssertTrue(active.isEmpty)
        update(board, model)
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertEqual(controller.failedShortcuts, [.usage])
        XCTAssertEqual(active, [.toggle, .nextRequest])
        invoke?(.toggle)
        XCTAssertFalse(board.compact)
        invoke?(.toggle)
        XCTAssertTrue(board.compact)
        board.setAttentionOptions([], snoozed: false)
        for (index, thread) in ["A", "B"].enumerated() {
            event(model, "turn/started", thread)
            event(model, "item/commandExecution/requestApproval", thread, id: index + 1)
        }
        update(board, model)
        invoke?(.nextRequest)
        let first = try XCTUnwrap(board.detailID)
        invoke?(.nextRequest)
        XCTAssertNotEqual(board.detailID, first)
        board.performShortcut(.usage)
        XCTAssertTrue(board.showsUsage)
        let stale = invoke
        update(board, model, privacy: true)
        XCTAssertTrue(active.isEmpty)
        XCTAssertTrue(controller.failedShortcuts.isEmpty)
        board.collapse()
        stale?(.toggle)
        XCTAssertTrue(board.compact)
        controller.shortcuts = []
        update(board, model)
        XCTAssertTrue(active.isEmpty)
    }
}
