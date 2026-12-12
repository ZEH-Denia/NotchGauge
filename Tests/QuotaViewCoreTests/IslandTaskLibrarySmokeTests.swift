import Foundation
import XCTest
@testable import NotchGauge
@testable import NotchGaugeCore

@MainActor
final class IslandTaskLibrarySmokeTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_790_000_000)
    private func hash(_ value: String) -> String { CodexActivityPrivacy.hashIdentifier(value) }
    private func event(_ type: CodexActivityHookEvent, _ name: String, turn: String = "a", offset: Double = 0) -> CodexActivityEvent {
        .init(event: type, sessionHash: hash(name), turnHash: hash(turn), workspaceName: "identical",
            sessionKind: .user, source: .hook, occurredAt: time.addingTimeInterval(offset))
    }
    private func display(_ model: IslandLiveStore, privacy: Bool = false, after seconds: Double = 10) -> CodexMultitaskDisplay {
        model.display(english: true, remaining: nil, enabled: true, privacy: privacy, at: time.addingTimeInterval(seconds))
    }

    func testWorktreesRequireBacklinkAndDoNotMergeUnrelatedFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("left/app")
        let second = root.appendingPathComponent("right/app")
        let linked = root.appendingPathComponent("feature")
        let admin = main.appendingPathComponent(".git/worktrees/feature")
        for folder in [admin, second, linked.appendingPathComponent("Sources")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "gitdir: ../left/app/.git/worktrees/feature\n".write(to: linked.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: admin.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        let expected = IslandTaskProject.resolve(main.path)
        XCTAssertEqual(expected.name, "app")
        XCTAssertNotEqual(expected, IslandTaskProject.resolve(second.path))
        XCTAssertNotEqual(expected, IslandTaskProject.resolve(linked.path))
        try "\(linked.path)/.git\n".write(to: admin.appendingPathComponent("gitdir"), atomically: true, encoding: .utf8)
        XCTAssertEqual(IslandTaskProject.resolve(linked.appendingPathComponent("Sources").path), expected)
        XCTAssertEqual(IslandTaskProject.resolve("app"), .ungrouped)
        XCTAssertEqual(IslandTaskProject.resolve(root.appendingPathComponent("missing").path), .ungrouped)
    }

    func testRealCheckoutMatchesWorktreeCommonDirectoryWhenLinked() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let marker = checkout.appendingPathComponent(".git")
        guard let text = try? String(contentsOf: marker, encoding: .utf8), text.hasPrefix("gitdir: /") else {
            throw XCTSkip("Requires a linked local checkout")
        }
        let admin = URL(fileURLWithPath: String(text.dropFirst(8)).trimmingCharacters(in: .newlines))
        let canonical = admin.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertNotEqual(IslandTaskProject.resolve(checkout.path), .ungrouped)
        XCTAssertEqual(IslandTaskProject.resolve(checkout.path), IslandTaskProject.resolve(canonical.path))
    }

    func testPathSourcesRequireExactTurnAndPreferLiveDesktopEvidence() throws {
        let model = IslandLiveStore(), session = UUID().uuidString.lowercased()
        model.receiveLegacy(event(.userPromptSubmit, session))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let header: [String: Any] = ["type": "session_meta", "payload": ["id": session, "source": "vscode", "cwd": "/tmp"]]
        var line = try JSONSerialization.data(withJSONObject: header)
        line.append(0x0a)
        try line.write(to: file)
        let metadata = try XCTUnwrap(CodexLocalRolloutDiscovery.readSessionMetadata(from: file))
        let fields = CodexLocalRolloutThreadMetadata(workingDirectory: metadata.workingDirectory)
        model.receiveThreadMetadata(fields, identity: .init(sessionHash: hash(session), turnHash: hash("older")))
        XCTAssertNil(model.tasks.first?.threadDirectory)
        model.receiveThreadMetadata(fields, identity: .init(sessionHash: hash(session), turnHash: hash("a")))
        XCTAssertEqual(model.tasks.first?.threadDirectory, "/tmp")
        let state: [String: Any] = ["id": session, "source": "appServer", "cwd": "/private/var", "requests": [],
            "turns": [["turnId": "a", "status": "inProgress", "items": []]]]
        let data = try JSONSerialization.data(withJSONObject: state)
        let projected = try CodexDesktopRequestProjector.project(conversationID: session, conversationStateData: data)
        model.setDesktopConnection(connected: true, epoch: 1)
        model.receiveDesktopProjection(projected, snapshot: .init(conversationID: session, hostID: "local",
            ownerClientID: "client", connectionEpoch: 1, revision: 1, conversationState: data,
            supportsUntrustedAppInput: false, requests: []))
        model.receiveThreadMetadata(fields, identity: .init(sessionHash: hash(session), turnHash: hash("a")))
        XCTAssertEqual(model.tasks.first?.workingDirectory, "/private/var")
        XCTAssertEqual(model.tasks.count, 1)
        XCTAssertTrue(model.tasks[0].requests.isEmpty)
    }

    func testProjectsPinFoldFilterAndKeepRequestsVisible() async throws {
        let suite = "IslandTaskLibrary-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = IslandLiveStore(archiveDefaults: defaults)
        let library = model.taskLibrary
        library.setGrouped(true)
        model.receiveLegacy(event(.userPromptSubmit, "one"), workingDirectory: "/tmp")
        model.receiveLegacy(event(.userPromptSubmit, "two"), workingDirectory: "/tmp")
        model.receiveLegacy(event(.userPromptSubmit, "three"))
        let cards = display(model).state.tasks
        XCTAssertEqual(cards.count, 3)
        for _ in 0..<100 where library.project(for: cards[0]) == .ungrouped {
            try await Task.sleep(for: .milliseconds(10))
        }
        let project = library.project(for: cards[0])
        XCTAssertNotEqual(project, .ungrouped)
        XCTAssertEqual(library.project(for: cards[2]), .ungrouped, "An identical workspace title is not a path")
        func rows(_ tasks: [CodexMultitaskRenderTask]) -> [IslandTaskRow] {
            library.rows(tasks, attentionOnly: false, privacy: false)
        }
        library.togglePin(cards[1])
        XCTAssertEqual(rows(cards).map(\.id), [cards[1].id, cards[0].id, cards[2].id])
        library.toggleCollapsed(project.id)
        let collapsed = rows(cards)
        XCTAssertEqual(collapsed.count, 2)
        XCTAssertFalse(collapsed[0].showsCard)
        XCTAssertEqual(collapsed[0].height(cardHeight: 64), collapsed[0].headerHeight)
        library.toggleProjectPin(project.id)
        library.rename(project.id, to: "  Project name  ")
        let other = IslandTaskLibrary(defaults: defaults, now: time)
        XCTAssertTrue(other.grouped)
        XCTAssertTrue(other.isPinned(project: project.id))
        XCTAssertTrue(other.isPinned(cards[1]))
        XCTAssertEqual(other.alias(for: project.id), "Project name")
        library.filter(IslandTaskProject.ungrouped.id)
        XCTAssertEqual(rows(cards).map(\.id), [cards[2].id])
        var pending = cards
        pending[0].hasPendingRequest = true
        XCTAssertEqual(rows(pending).map(\.id), [cards[0].id, cards[2].id])
        XCTAssertTrue(rows(pending)[0].showsCard)
        XCTAssertEqual(library.rows(pending, attentionOnly: true, privacy: false).map(\.id), [cards[0].id])
        XCTAssertEqual(library.rows(cards, attentionOnly: false, privacy: true).map(\.id), cards.map(\.id))
        XCTAssertTrue(library.rows(cards, attentionOnly: false, privacy: true).allSatisfy { $0.group == nil })
        library.filter(nil)
        library.toggleCollapsed(project.id)
        XCTAssertEqual(rows(Array(cards.reversed())).first?.group?.id, project.id)
        let data = try XCTUnwrap(defaults.data(forKey: IslandTaskLibrary.Storage.preferences))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("/tmp"))
    }

    func testUndoExpiresAndCannotChangeANewerTurnOrItsRequest() throws {
        let model = IslandLiveStore()
        model.receiveLegacy(event(.userPromptSubmit, "one"))
        model.receiveLegacy(event(.permissionRequest, "one"))
        let task = try XCTUnwrap(display(model).state.tasks.first)
        XCTAssertTrue(IslandBoardState.needsAttention(task))
        let request = model.tasks[0].requests.first?.value
        model.archiveFromIsland(task.id)
        XCTAssertTrue(display(model).state.tasks.isEmpty)
        XCTAssertEqual(model.tasks[0].requests.first?.value, request)
        model.taskLibrary.undo()
        XCTAssertEqual(display(model).state.tasks.first?.id, task.id)
        XCTAssertEqual(model.tasks[0].requests.first?.value, request)
        model.archiveFromIsland(task.id)
        model.taskLibrary.undo(now: .now.advanced(by: .seconds(6)))
        XCTAssertTrue(display(model).state.tasks.isEmpty)
        model.receiveLegacy(event(.userPromptSubmit, "one", turn: "b"))
        model.archiveFromIsland(task.id)
        model.receiveLegacy(event(.userPromptSubmit, "one", turn: "c"))
        model.taskLibrary.undo()
        XCTAssertEqual(display(model).state.tasks.first?.renderState.taskIdentity?.turnHash, hash("c"))
    }

    func testFooterUpdatesAfterInitialEmptyDisplayWithoutChangingPreferences() throws {
        let model = IslandLiveStore(), board = IslandBoardState()
        board.update(display(model), reduceMotion: true, now: time)
        let empty = board.taskFooter
        XCTAssertEqual(empty.count, board.text("0 个会话", "0 sessions"))
        model.receiveLegacy(event(.userPromptSubmit, "first"))
        board.update(display(model), reduceMotion: true, now: time)
        let populated = board.taskFooter
        XCTAssertEqual(populated.count, board.text("1 个会话", "1 session"))
        XCTAssertEqual(populated.status, "1 " + (try XCTUnwrap(board.visibleTasks.first)).renderState.statusTitle)
        XCTAssertNotEqual(empty.count, populated.count)
    }

    func testAttentionFooterCountsOnlyFilteredTasks() throws {
        let model = IslandLiveStore(), board = IslandBoardState()
        model.receiveLegacy(event(.userPromptSubmit, "one"))
        model.receiveLegacy(event(.userPromptSubmit, "two"))
        model.receiveLegacy(event(.permissionRequest, "two"))
        board.update(display(model), reduceMotion: true, now: time)
        XCTAssertEqual(board.tasks.count, 2)
        XCTAssertEqual(board.taskFooter.count, board.text("2 个会话", "2 sessions"))
        board.toggleAttention()
        XCTAssertEqual(board.visibleTasks.count, 1)
        let title = try XCTUnwrap(board.visibleTasks.first?.renderState.statusTitle)
        XCTAssertEqual(board.taskFooter.count, board.text("1 个会话", "1 session"))
        XCTAssertEqual(board.taskFooter.status, "1 \(title)")
    }

    func testOptInCompletionMetadataReloadExpiryAndNoPrivateBackfill() throws {
        let suite = "IslandTaskLibrary-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = IslandLiveStore(archiveDefaults: defaults)
        let library = model.taskLibrary
        XCTAssertEqual(library.historyHours, 0)
        model.receiveLegacy(event(.userPromptSubmit, "before"))
        model.receiveLegacy(event(.stop, "before", offset: 3))
        _ = display(model)
        library.setRetention(hours: 1, at: time.addingTimeInterval(4))
        let id = UUID(), session = id.uuidString.lowercased()
        model.receiveLegacy(event(.userPromptSubmit, session, offset: 5), workingDirectory: "/tmp/private-directory")
        model.receiveThreadMetadata(.init(title: "never-save-this-title", desktopThreadID: id),
            identity: .init(sessionHash: hash(session), turnHash: hash("a")))
        model.receiveToken(.init(sessionHash: hash(session), turnHash: hash("a"),
            cumulativeTotalTokens: 1_000, lastReportedTotalTokens: 7, directTurnTotalTokens: 57, occurredAt: time))
        model.receiveLegacy(event(.stop, session, offset: 9))
        _ = display(model)
        let receipt = try XCTUnwrap(library.history.first)
        XCTAssertEqual(library.history.count, 1)
        XCTAssertEqual(receipt.elapsedSeconds, 4)
        XCTAssertEqual(receipt.tokens, 57)
        XCTAssertTrue(receipt.isTurnUsage)
        let reloaded = IslandTaskLibrary(defaults: defaults, now: time.addingTimeInterval(10))
        reloaded.synchronize(accessible: true, directories: [:])
        XCTAssertEqual(reloaded.history, [receipt])
        XCTAssertEqual(reloaded.conversation(for: receipt, at: time.addingTimeInterval(10))?.conversationURL?.lastPathComponent, session)
        let data = try XCTUnwrap(defaults.data(forKey: IslandTaskLibrary.Storage.history))
        let serialized = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(serialized.contains("never-save-this-title"))
        XCTAssertFalse(serialized.contains("private-directory"))
        _ = display(model, privacy: true)
        XCTAssertNil(library.conversation(for: receipt, at: time.addingTimeInterval(10)))
        model.receiveLegacy(event(.userPromptSubmit, "private"))
        model.receiveLegacy(event(.stop, "private", offset: 10))
        _ = display(model, privacy: true)
        _ = display(model, after: 11)
        XCTAssertEqual(library.history, [receipt])
        library.prune(at: time.addingTimeInterval(3609))
        XCTAssertTrue(library.history.isEmpty)
        XCTAssertNil(defaults.data(forKey: IslandTaskLibrary.Storage.history))
    }

    func testRetentionLimitAndNonUUIDTargetsRemainTransient() throws {
        let library = IslandTaskLibrary()
        library.setRetention(hours: 168, at: time)
        library.synchronize(accessible: true, directories: [:])
        for index in 1...101 {
            let task = IslandLiveStore.TaskRecord(id: index, key: hash(String(index)), nativeConversation: .dsh("opaque-id"),
                turnKey: hash("turn"), activityStatus: .completed, endedAt: time.addingTimeInterval(Double(index)))
            let receipt = try XCTUnwrap(IslandTaskReceipt(task: task, provider: .dsh))
            library.record(receipt, native: task.nativeConversation, at: time.addingTimeInterval(102))
        }
        XCTAssertEqual(library.history.count, 100)
        let last = try XCTUnwrap(library.history.last)
        XCTAssertEqual(last.endedAt, time.addingTimeInterval(2))
        XCTAssertEqual(library.conversation(for: last, at: time.addingTimeInterval(102))?.nativeConversation, .dsh("opaque-id"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(last), as: UTF8.self).contains("opaque-id"))
        library.setRetention(hours: 1, at: time.addingTimeInterval(3700))
        XCTAssertEqual(library.history.count, 1)
    }

    func testClearDisableLateTokenAndFailedStop() throws {
        let model = IslandLiveStore(), library = model.taskLibrary
        library.setRetention(hours: 24, at: time)
        _ = display(model)
        model.receiveLegacy(event(.userPromptSubmit, "one", offset: 1))
        model.receiveLegacy(event(.stop, "one", offset: 4))
        _ = display(model)
        XCTAssertNil(library.history.first?.tokens)
        model.receiveToken(.init(sessionHash: hash("one"), turnHash: hash("a"),
            cumulativeTotalTokens: 25, lastReportedTotalTokens: 5, occurredAt: time))
        _ = display(model)
        XCTAssertEqual(library.history.map(\.tokens), [25])
        XCTAssertFalse(try XCTUnwrap(library.history.first).isTurnUsage)
        library.clearHistory(at: time.addingTimeInterval(8))
        _ = display(model)
        XCTAssertTrue(library.history.isEmpty)
        model.receiveLegacy(event(.userPromptSubmit, "one", turn: "b", offset: 8))
        model.receiveLegacy(.init(event: .stop, sessionHash: hash("one"), turnHash: hash("b"),
            sessionKind: .user, source: .hook, turnCompletionStatus: .failed, occurredAt: time.addingTimeInterval(9)))
        _ = display(model)
        XCTAssertTrue(library.history.isEmpty)
        model.receiveLegacy(event(.userPromptSubmit, "next", offset: 8))
        model.receiveLegacy(event(.stop, "next", offset: 9))
        _ = display(model)
        XCTAssertEqual(library.history.count, 1)
        library.setRetention(hours: 0, at: time.addingTimeInterval(10))
        XCTAssertTrue(library.history.isEmpty)
    }
}
