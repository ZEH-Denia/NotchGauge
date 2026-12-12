import Foundation
import Darwin
import SQLite3
import XCTest
@testable import NotchGaugeCore

private actor RolloutBenchmarkTimes {
    private var started: [String: TimeInterval] = [:]
    private(set) var latencies: [TimeInterval] = []
    private(set) var activeLatencies: [TimeInterval] = []

    func begin(_ thread: String) { started[thread] = ProcessInfo.processInfo.systemUptime }
    func record(_ thread: String) {
        guard let start = started.removeValue(forKey: thread) else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        if thread.hasPrefix("history-") { activeLatencies.append(elapsed) }
        else { latencies.append(elapsed) }
    }
}

final class CodexLongRolloutMetadataSmokeTests: XCTestCase {
    private func hash(_ text: String) -> String { CodexActivityPrivacy.hashIdentifier(text) }
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        return root
    }
    private func line(_ type: String, _ payload: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: ["type": type, "payload": payload])
        data.append(10); return data
    }
    private func sql(_ root: URL, _ statement: String) throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, statement, nil, nil, nil), SQLITE_OK)
    }
    private func writeThread(_ root: URL, source: Any = "vscode", long: Bool = false, busy: Bool = false, oldStartInsideTail: Bool = false) throws -> URL {
        let file = root.appendingPathComponent("sessions/user.jsonl")
        var data = try line("session_meta", ["id": "user", "source": source, "cwd": "/fixture/widget"])
        if long {
            data.append(try line("event_msg", ["type": "task_started", "turn_id": "active"]))
            data.append(try direct(999, turn: "old"))
            // Put the authoritative start outside the bounded one-MiB tail;
            // the oversized line must also remain indivisible at that boundary.
            data.append(Data(repeating: 32, count: 2 * 1_048_576)); data.append(10)
        }
        if oldStartInsideTail { data.append(try line("event_msg", ["type": "task_started", "turn_id": "old"])) }
        data.append(try context("active"))
        data.append(try direct(123))
        if busy {
            for index in 0..<250 {
                data.append(try line("response_item", ["type": "function_call", "name": "exec_command", "call_id": "tool-\(index)", "arguments": "{}"] ))
            }
            data.append(try line("response_item", ["type": "function_call_output", "call_id": "tool-249", "output": "Public result"]))
            data.append(try line("response_item", ["type": "message", "role": "assistant", "channel": "commentary",
                "content": [["type": "output_text", "text": "Recovered public progress"]]]))
            let question = "{\"questions\":[{\"title\":\"Historical question\",\"options\":[\"A\",\"B\"]}]}"
            data.append(try line("response_item", ["type": "function_call", "name": "functions.request_user_input_async", "call_id": "old-question", "arguments": question]))
        }
        try data.write(to: file)
        return file
    }
    private func context(_ turn: String, thread: String? = nil) throws -> Data {
        var payload: [String: Any] = ["turn_id": turn, "model": "gpt-6.1-sol", "effort": "ultra"]
        if let thread { payload["thread_id"] = thread }
        return try line("turn_context", payload)
    }
    private func direct(_ total: Int, turn: String = "active") throws -> Data {
        try line("token_usage_record", ["thread_id": "user", "turn_id": turn,
            "usage": ["total_tokens": 3], "turn_token_usage": ["total_tokens": total],
            "thread_token_usage": ["total_tokens": total + 10_000]])
    }
    private func metadataSQL(_ file: URL, optional: String = "title TEXT,name TEXT,model TEXT,reasoning_effort TEXT,tokens_used INTEGER",
                             values: String = "'First prompt','Real thread title','gpt-6.1-sol','ultra',987654") -> String {
        let path = file.path.replacingOccurrences(of: "'", with: "''")
        return "CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,source TEXT,thread_source TEXT,archived INTEGER,updated_at_ms INTEGER,\(optional)); INSERT INTO threads VALUES('user','\(path)','/fixture/widget','vscode','user',0,1,\(values));"
    }

    func testQuotaDayUsesOnlyAccountScopedEventsMatchingLiveWindowAndPlan() async throws {
        let home = try root()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date(timeIntervalSince1970: 1_728_043_200)
        let reset = Int(now.timeIntervalSince1970) + 86_400
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let user = try XCTUnwrap(LocalQuotaIdentity.key(for: "person"))
        let workspace = try XCTUnwrap(LocalQuotaIdentity.key(for: "personal"))
        let live = try JSONDecoder().decode(RateLimitSnapshot.self, from: Data("""
        {"limitId":"codex","planType":"prolite","primary":{"windowDurationMins":10080,"usedPercent":44,"resetsAt":\(reset)}}
        """.utf8))
        try sql(home, "CREATE TABLE threads(id TEXT,rollout_path TEXT,creator_user_id TEXT,creator_account_id TEXT,created_at INTEGER,updated_at INTEGER)")
        func event(_ seconds: Int, _ used: Double, plan: String = "prolite", shift: Int = 0, limit: String = "codex") -> Data {
            let time = now.addingTimeInterval(Double(seconds)).ISO8601Format()
            return Data(("""
            {"timestamp":"\(time)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\(limit)","plan_type":"\(plan)","secondary":{"window_minutes":10080,"used_percent":\(used),"resets_at":\(reset+shift)}}}}
            """ + "\n").utf8)
        }
        for id in ["changed", "unverified", "valid"] {
            let file = home.appendingPathComponent("sessions/\(id).jsonl")
            try sql(home, "INSERT INTO threads VALUES('\(id)','\(file.path)','person','personal',1727900000,1728043200)")
            var data = try line("session_meta", ["id": id, "account_scoped": id != "unverified",
                "creator_account_id": id == "changed" ? "other" : "personal", "creator_user_id": "person"])
            if id == "valid" {
                data += event(-86_400, 5)
                data += event(-900, 6, plan: "plus")
                data += event(-850, 7, shift: 1)
                data += event(-800, 8, limit: "codex_bengalfox")
                data += event(-790, 9.5)
                data += event(-780, -1)
                data += try line("response_item", ["text": String(repeating: "x", count: 72_000)])
                data += event(-600, 32)
                data += event(-60, 40)
            } else { data += event(-1_200, 3) }
            try data.write(to: file)
        }
        let reader = CodexDailyQuotaReader()
        let recovered = await reader.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        XCTAssertEqual(recovered, [.init(date: now.addingTimeInterval(-600), remaining: 68,
                                         minutes: 10_080, resetsAt: Date(timeIntervalSince1970: Double(reset)))])
        for (key, account) in [("different", workspace), (user, "different")] {
            let foreign = await reader.read(home: home, user: key, workspace: account, limits: live, now: now, calendar: calendar)
            XCTAssertTrue(foreign.isEmpty)
        }
    }

    func testQuotaDayResumesAfterRowAndFileLimitsAndRechecksOwner() async throws {
        let home = try root()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date(timeIntervalSince1970: 1_728_043_200)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let user = try XCTUnwrap(LocalQuotaIdentity.key(for: "person"))
        let workspace = try XCTUnwrap(LocalQuotaIdentity.key(for: "personal"))
        let live = try JSONDecoder().decode(RateLimitSnapshot.self, from: Data("""
        {"limitId":"codex","planType":"plus","primary":{"windowDurationMins":10080,"usedPercent":40,"resetsAt":1728129600}}
        """.utf8))
        let file = home.appendingPathComponent("sessions/day.jsonl")
        let skipped = (0..<64).map {
            "INSERT INTO threads VALUES('skip\($0)','/ignored','other','personal',1728000100,1728043200);"
        }.joined()
        try sql(home, """
        CREATE TABLE threads(id TEXT,rollout_path TEXT,creator_user_id TEXT,creator_account_id TEXT,created_at INTEGER,updated_at INTEGER);
        \(skipped)
        INSERT INTO threads VALUES('day','\(file.path)','person','personal',1728000100,1728043200);
        """)
        let header = try line("session_meta", ["id": "day", "account_scoped": true,
            "creator_account_id": "personal", "creator_user_id": "person"])
        let padding = try line("response_item", ["text": String(repeating: "x", count: 2_200_000)])
        func reading(_ offset: TimeInterval, _ used: Int) -> Data {
            let date = now.addingTimeInterval(offset).ISO8601Format()
            return Data(("""
            {"type":"event_msg","timestamp":"\(date)","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"plus","primary":{"window_minutes":10080,"used_percent":\(used),"resets_at":1728129600}}}}
            """ + "\n").utf8)
        }
        try (header + padding + reading(-800, 30)).write(to: file)
        let reader = CodexDailyQuotaReader()
        func refresh() async -> [CodexDailyQuotaReading] {
            await reader.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        }
        let first = await refresh()
        let second = await refresh()
        let third = await refresh()
        XCTAssertTrue(first.isEmpty)
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(third.first?.remaining, 70)

        // When reading a thread that spans midnight, retain the best partial
        // result and search earlier blocks without trusting a changed owner.
        try sql(home, "DELETE FROM threads WHERE id != 'day'; UPDATE threads SET created_at=1727900000")
        try (header + reading(-3_600, 25) + padding + reading(-800, 30)).write(to: file)
        let backwards = CodexDailyQuotaReader()
        let tail = await backwards.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        let head = await backwards.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        XCTAssertEqual(tail.first?.remaining, 70)
        XCTAssertEqual(head.first?.remaining, 75)

        let other = CodexDailyQuotaReader()
        _ = await other.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        try sql(home, "UPDATE threads SET creator_user_id='other'")
        let changed = await other.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        XCTAssertNotEqual(changed.first?.remaining, 75)

        // An initially empty account-scoped index must not be cached all day.
        let delayed = CodexDailyQuotaReader()
        let empty = await delayed.read(home: home, user: user, workspace: workspace, limits: live, now: now, calendar: calendar)
        XCTAssertTrue(empty.isEmpty)
        try sql(home, "UPDATE threads SET creator_user_id='person', created_at=1728000100")
        try (header + reading(-300, 35)).write(to: file)
        let stillWaiting = await delayed.read(home: home, user: user, workspace: workspace,
                                              limits: live, now: now.addingTimeInterval(60), calendar: calendar)
        XCTAssertTrue(stillWaiting.isEmpty)
        let recovered = await delayed.read(home: home, user: user, workspace: workspace,
                                           limits: live, now: now.addingTimeInterval(901), calendar: calendar)
        XCTAssertEqual(recovered.first?.remaining, 65)
    }

    func testUnavailableDatabaseCannotOverrideReplacedRolloutIdentity() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root)
        try sql(root, metadataSQL(file))
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        XCTAssertEqual(discovery.recentCandidates().first?.threadID, "user")
        try FileManager.default.removeItem(at: root.appendingPathComponent("state_5.sqlite"))
        try line("session_meta", ["id": "replacement", "source": "cli"]).write(to: file, options: .atomic)
        XCTAssertEqual(discovery.recentCandidates(changedFiles: [file], sweep: false).first?.threadID, "replacement")
    }

    func testHiddenRolloutPathsAreIgnoredDuringIncrementalDiscoveryAndSweep() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        XCTAssertTrue(discovery.recentCandidates().isEmpty)
        let backup = root.appendingPathComponent("sessions/.backup")
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        let hiddenPaths = [backup.appendingPathComponent("copied.jsonl"), root.appendingPathComponent("sessions/.copy.jsonl")]
        for file in hiddenPaths {
            try line("session_meta", ["id": "hidden-copy", "source": "cli"]).write(to: file)
        }
        let visible = try writeThread(root)
        XCTAssertEqual(discovery.recentCandidates(changedFiles: Set(hiddenPaths + [visible]), sweep: false).map(\.threadID), ["user"])
        XCTAssertEqual(discovery.recentCandidates().map(\.threadID), ["user"])
    }

    func testUnavailableDatabaseKeepsInternalExclusionOnlyForItsThread() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root)
        try sql(root, metadataSQL(file))
        try sql(root, "UPDATE threads SET source = 'subagent', thread_source = 'system';")
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        XCTAssertTrue(discovery.recentCandidates().isEmpty)
        try FileManager.default.removeItem(at: root.appendingPathComponent("state_5.sqlite"))
        XCTAssertTrue(discovery.recentCandidates(changedFiles: [file], sweep: false).isEmpty)
        try line("session_meta", ["id": "replacement", "source": "cli"]).write(to: file, options: .atomic)
        XCTAssertEqual(discovery.recentCandidates(changedFiles: [file], sweep: false).map(\.threadID), ["replacement"])
        XCTAssertEqual(discovery.recentCandidates().map(\.threadID), ["replacement"])
    }

    func testNewRolloutArrivesWithoutWaitingForDiscoverySweep() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let ready = expectation(description: "watching an empty sessions folder")
        let started = expectation(description: "live event from a newly dated rollout")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 0.1, candidateRefreshSeconds: 30))
        await client.start(handler: { record, _ in
            if case .activity = record.update { started.fulfill() }
        }, connectionStateHandler: { _ in }, healthHandler: { if $0 == .waitingForRecords { ready.fulfill() } })
        await fulfillment(of: [ready], timeout: 2)
        let directory = root.appendingPathComponent("sessions/2099/01/01")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try liveRollout("fresh").write(to: directory.appendingPathComponent("fresh.jsonl"), options: .atomic)
        await fulfillment(of: [started], timeout: 2)
        await client.stop()
    }

    func testDiscoveryPerformanceWithFixedHistory() async throws {
        guard ProcessInfo.processInfo.environment["QV_DISCOVERY_BENCH"] == "1" else {
            throw XCTSkip("Optional timed discovery benchmark")
        }
        for _ in 0..<3 {
            let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
            let sessions = root.appendingPathComponent("sessions")
            var inserts = "BEGIN; CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,source TEXT,archived INTEGER,updated_at_ms INTEGER);"
            for index in 0..<750 {
                let id = "history-\(index)"
                let file = sessions.appendingPathComponent("\(id).jsonl")
                try line("session_meta", ["id": id, "source": "cli"]).write(to: file)
                inserts += "INSERT INTO threads VALUES('\(id)','\(file.path)','/fixture','cli',0,\(index));"
            }
            try sql(root, inserts + "COMMIT;")
            let tracked = sessions.appendingPathComponent("history-749.jsonl")
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: tracked.path)
            let ready = expectation(description: "initial discovery complete")
            let times = RolloutBenchmarkTimes()
            let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root))
            await client.start(handler: { record, _ in
                if case .activity = record.update, let thread = record.threadIdentity?.threadID {
                    await times.record(thread)
                }
            }, connectionStateHandler: { _ in }, healthHandler: { if $0 == .ready { ready.fulfill() } })
            await fulfillment(of: [ready], timeout: 3)
            let started = ProcessInfo.processInfo.systemUptime
            let initialCPU = Self.cpuTime()
            for index in 0..<6 {
                let id = "event-\(index)"
                try await Task.sleep(for: .milliseconds(1050))
                let data = try liveRollout(id)
                await times.begin(id)
                try data.write(to: sessions.appendingPathComponent("\(id).jsonl"), options: .atomic)
                let append = try FileHandle(forWritingTo: tracked)
                try append.seekToEnd()
                await times.begin("history-749")
                try append.write(contentsOf: liveStart(id))
                try append.close()
            }
            try await Task.sleep(for: .milliseconds(1400))
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let cpu = 100 * (Self.cpuTime() - initialCPU) / elapsed
            await client.stop()
            let values = await times.latencies.sorted()
            let active = await times.activeLatencies.sorted()
            XCTAssertEqual(values.count, 6)
            XCTAssertEqual(active.count, 6)
            print("DISCOVERY_BENCH cpu=\(cpu) new_p95_ms=\((values.last ?? 0) * 1000) active_p95_ms=\((active.last ?? 0) * 1000) observed=\(values.count + active.count)")
        }
    }

    private func liveRollout(_ id: String) throws -> Data {
        try line("session_meta", ["id": id, "source": "cli"]) + liveStart(id)
    }

    private func liveStart(_ id: String) throws -> Data {
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var activity = try JSONSerialization.data(withJSONObject: ["type": "event_msg",
            "timestamp": date.string(from: Date()), "payload": ["type": "task_started", "turn_id": id]])
        activity.append(10)
        return activity
    }

    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    func testVerifiedDatabaseDisplayMetadataDoesNotRequireAnActiveTail() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root)
        try sql(root, metadataSQL(file))
        let sink = LongMetadataSink()
        let ready = expectation(description: "quiet candidate ready")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root, pollIntervalSeconds: 10))
        await client.start(handler: { record, _ in await sink.append(record) }, connectionStateHandler: { _ in },
            healthHandler: { if $0 == .ready { ready.fulfill() } })
        await fulfillment(of: [ready], timeout: 3)
        await client.stop()
        let records = await sink.records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.update, .sessionMetadata)
        let metadata = try XCTUnwrap(records.first?.threadIdentity?.threadMetadata)
        XCTAssertEqual(metadata.title, "Real thread title")
        XCTAssertTrue(metadata.titleIsExplicitName)
        XCTAssertEqual(metadata.model, "gpt-6.1-sol")
        XCTAssertEqual(metadata.reasoningEffort, "ultra")
        XCTAssertEqual(metadata.cumulativeTotalTokens, 987654)
    }

    func testOptionalDatabaseColumnsAreIndependentAndLegacySourceStillValidates() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root)
        try sql(root, "CREATE TABLE threads(id TEXT,rollout_path TEXT,cwd TEXT,archived INTEGER,updated_at_ms INTEGER,name TEXT,tokens_used INTEGER); INSERT INTO threads VALUES('user','\(file.path)','/fixture/widget',0,1,'Custom name',321);")
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        let candidate = try XCTUnwrap(discovery.recentCandidates().first)
        XCTAssertEqual(candidate.sessionKind, .user)
        XCTAssertEqual(candidate.threadMetadata?.title, "Custom name")
        XCTAssertEqual(candidate.threadMetadata?.cumulativeTotalTokens, 321)
        XCTAssertNil(candidate.threadMetadata?.model)
    }

    func testTurnContextNeedsAnExactAdmittedExecutionAndRevokesOnDifferentTurn() throws {
        var unowned = CodexLocalRolloutLineDecoder(sessionHash: hash("user"), sessionKind: .user)
        XCTAssertNil(unowned.decode(line: try context("active")))
        XCTAssertNil(unowned.decode(line: try direct(123)))
        var owned = CodexLocalRolloutLineDecoder(sessionHash: hash("user"), sessionKind: .user, metadataRecoveryTurnHash: hash("active"))
        XCTAssertNil(owned.decode(line: try context("active", thread: "foreign")))
        XCTAssertNil(owned.activeTurnHash)
        XCTAssertNil(owned.decode(line: try context("old")))
        XCTAssertNil(owned.activeTurnHash)
        XCTAssertNil(owned.decode(line: try context("active")))
        XCTAssertEqual(owned.activeTurnHash, hash("active"))
        XCTAssertTrue(owned.isMetadataRecoveredTurn)
        XCTAssertNotNil(owned.decode(line: try direct(123)))
        XCTAssertNil(owned.decode(line: try context("old")))
        XCTAssertNil(owned.activeTurnHash)
        XCTAssertNil(owned.decode(line: try direct(456)))
    }

    func testBoundedLongTailRestoresExactTokensAndModelWithoutLifecycleOrHistoricalQuestions() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root, long: true, busy: true)
        try sql(root, metadataSQL(file))
        let sink = LongMetadataSink()
        let token = expectation(description: "exact known execution tokens")
        let model = expectation(description: "model retained beyond output replay cap")
        let progress = expectation(description: "complete public progress replay received")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 10, startupTailBytes: 1_048_576))
        let expected = CodexLocalExecutionMetadata.Execution(sessionHash: hash("user"), turnHash: hash("active"))
        await client.setActiveExecutionProvider { [expected] }
        await client.setPublicContentHandler { content in
            await sink.append(content)
            if let fields = (try? JSONSerialization.jsonObject(with: content.data)) as? [String: Any],
               fields["type"] as? String == "metadata" { model.fulfill() }
            if let fields = (try? JSONSerialization.jsonObject(with: content.data)) as? [String: Any],
               fields["text"] as? String == "Recovered public progress" { progress.fulfill() }
        }
        await client.start(handler: { record, _ in
            await sink.append(record)
            if case .tokenUsageReplay = record.update { token.fulfill() }
        }, connectionStateHandler: { _ in })
        await fulfillment(of: [token, model, progress], timeout: 3)
        await client.stop()
        let records = await sink.records
        XCTAssertFalse(records.contains { if case .activity = $0.update { return true }; return false })
        let replay = try XCTUnwrap(records.first { if case .tokenUsageReplay = $0.update { return true }; return false })
        XCTAssertTrue(replay.requiresLiveConfirmation)
        guard case .tokenUsageReplay(let updates) = replay.update else { return XCTFail("usage expected") }
        XCTAssertEqual(updates.compactMap(\.directTurnTotalTokens), [123])
        XCTAssertTrue(updates.allSatisfy { $0.turnHash == expected.turnHash && $0.sessionHash == expected.sessionHash })
        let content = await sink.contents
        XCTAssertGreaterThan(content.count, 1, "Same-turn public progress is restored")
        XCTAssertLessThanOrEqual(content.count, 201, "Keep the existing bounded replay plus independent metadata")
        let recovered = content.dropFirst().compactMap { try? JSONSerialization.jsonObject(with: $0.data) as? [String: Any] }
        XCTAssertTrue(recovered.allSatisfy { $0["presentationRecovery"] as? Bool == true })
        XCTAssertFalse(recovered.contains { $0["type"] as? String == "questionRequest" || $0["type"] as? String == "questionReply" })
        XCTAssertTrue(recovered.contains { $0["text"] as? String == "Recovered public progress" })
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: content[0].data) as? [String: Any])
        XCTAssertEqual(fields["type"] as? String, "metadata")
        XCTAssertEqual(fields["model"] as? String, "gpt-6.1-sol")
        XCTAssertEqual(content[0].turnHash, expected.turnHash)
    }

    func testLateLiveAdmissionRevisitsTheSameEOFWithoutRequiringAnotherAppend() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root, long: true, oldStartInsideTail: true)
        try sql(root, metadataSQL(file))
        let eof = try XCTUnwrap((FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value)
        let provider = LongMetadataActiveProvider()
        let sink = LongMetadataSink()
        let ready = expectation(description: "initial EOF established")
        let token = expectation(description: "late admission triggers bounded recovery")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 0.1, startupTailBytes: 1_048_576))
        await client.setActiveExecutionProvider { await provider.executions }
        await client.start(handler: { record, _ in
            await sink.append(record)
            if case .tokenUsageReplay = record.update { token.fulfill() }
        }, connectionStateHandler: { _ in }, healthHandler: { if $0 == .ready { ready.fulfill() } })
        await fulfillment(of: [ready], timeout: 3)
        let before = await sink.records
        XCTAssertEqual(before.count, 2)
        XCTAssertEqual(before.first?.update, .sessionMetadata)
        guard case .activity(let oldStart) = before.last?.update else { return XCTFail("old historical decoder start expected") }
        XCTAssertEqual(oldStart.turnHash, hash("old"))
        XCTAssertTrue(before.last?.requiresLiveConfirmation == true)
        await provider.set([.init(sessionHash: hash("user"), turnHash: hash("active"))])
        // .ready precedes release of pollingGeneration. If this manual poll is
        // skipped as reentrant, maintenance must revisit the same EOF in time.
        await client.pollOnceForTesting()
        await fulfillment(of: [token], timeout: 3)
        await client.pollOnceForTesting()
        await client.stop()
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value, eof)
        let after = await sink.records
        XCTAssertEqual(after.filter { if case .tokenUsageReplay = $0.update { return true }; return false }.count, 1)
        XCTAssertEqual(after.filter { if case .activity = $0.update { return true }; return false }.count, 1,
            "The old decoder must not prevent exact new-turn recovery at EOF, or replay another lifecycle start")
    }

    func testNewPublicAppendWorksAfterMetadataTurnBinding() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root, long: true)
        let sink = LongMetadataSink()
        let initial = expectation(description: "initial recovery")
        let progress = expectation(description: "new public append")
        // The initial callback can resume this test before the startup poll releases
        // its reentrancy guard. Let maintenance observe the append if the manual
        // poll below is skipped, within the existing three-second expectation.
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 0.1, startupTailBytes: 1_048_576))
        let expected = CodexLocalExecutionMetadata.Execution(sessionHash: hash("user"), turnHash: hash("active"))
        await client.setActiveExecutionProvider { [expected] }
        await client.setPublicContentHandler { content in
            await sink.append(content)
            if let fields = (try? JSONSerialization.jsonObject(with: content.data)) as? [String: Any],
               fields["type"] as? String == "message" { progress.fulfill() }
        }
        await client.start(handler: { record, _ in if case .tokenUsageReplay = record.update { initial.fulfill() } },
            connectionStateHandler: { _ in })
        await fulfillment(of: [initial], timeout: 3)
        let message = try line("response_item", ["type": "message", "role": "assistant", "channel": "commentary",
            "content": [["type": "output_text", "text": "Fresh public progress"]]])
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd(); try handle.write(contentsOf: message); try handle.close()
        await client.pollOnceForTesting()
        await fulfillment(of: [progress], timeout: 3)
        await client.stop()
        let contents = await sink.contents
        let content = try XCTUnwrap(contents.last)
        XCTAssertEqual(content.turnHash, expected.turnHash)
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: content.data) as? [String: Any])
        XCTAssertEqual(fields["text"] as? String, "Fresh public progress")
        XCTAssertNil(fields["presentationRecovery"], "A new append is fresh public observation")
    }

    func testWrongTurnProviderAndSpecializedTasksDoNotRecoverUserActivity() async throws {
        for (source, providerTurn) in [("vscode" as Any, "old"), (["internal": "memory_consolidation"] as Any, "active"), (["internal": "guardian"] as Any, "active")] {
            let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
            let file = try writeThread(root, source: source, long: true)
            try sql(root, metadataSQL(file))
            let sink = LongMetadataSink()
            let settled = expectation(description: "bounded scan settles")
            let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
                pollIntervalSeconds: 10, startupTailBytes: 1_048_576))
            let expected = CodexLocalExecutionMetadata.Execution(sessionHash: hash("user"), turnHash: hash(providerTurn))
            await client.setActiveExecutionProvider { [expected] }
            await client.start(handler: { record, _ in await sink.append(record) }, connectionStateHandler: { _ in },
                healthHandler: { if $0 == .ready || $0 == .waitingForRecords { settled.fulfill() } })
            await fulfillment(of: [settled], timeout: 3)
            await client.stop()
            let records = await sink.records
            XCTAssertTrue(records.allSatisfy { $0.update == .sessionMetadata })
            if let identity = records.first?.threadIdentity, !(source is String) { XCTAssertEqual(identity.sessionKind, .memoryConsolidation) }
        }
    }

    func testRecoveredBindingIsRevokedWhenLiveAdmissionDisappears() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeThread(root, long: true)
        let provider = LongMetadataActiveProvider()
        await provider.set([.init(sessionHash: hash("user"), turnHash: hash("active"))])
        let sink = LongMetadataSink()
        let token = expectation(description: "initial recovery")
        let client = CodexLocalRolloutActivityClient(configuration: .init(isEnabled: true, codexHomeURL: root,
            pollIntervalSeconds: 10, startupTailBytes: 1_048_576))
        await client.setActiveExecutionProvider { await provider.executions }
        await client.start(handler: { record, _ in
            await sink.append(record)
            if case .tokenUsageReplay = record.update { token.fulfill() }
        }, connectionStateHandler: { _ in })
        await fulfillment(of: [token], timeout: 3)
        await provider.set([])
        await client.pollOnceForTesting()
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd(); try handle.write(contentsOf: direct(456)); try handle.close()
        await client.pollOnceForTesting()
        await client.stop()
        let records = await sink.records
        // The verified working directory is published before the one recovery.
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.first?.update, .sessionMetadata)
        XCTAssertEqual(records.first?.threadIdentity?.threadMetadata?.workingDirectory, "/fixture/widget")
        guard case .tokenUsageReplay(let updates) = records.last?.update else { return XCTFail("only initial recovery expected") }
        XCTAssertEqual(updates.compactMap(\.directTurnTotalTokens), [123])
    }

    func testLatestSameTurnPublicMessageSurvivesToolBurstWithinTheSharedBudget() {
        var replay = CodexLocalPublicReplayBuffer()
        func content(_ text: String, turn: String = "active") -> CodexLocalPublicContent {
            .init(sessionHash: hash("user"), turnHash: hash(turn), data: Data(text.utf8), occurredAt: .distantPast)
        }
        replay.append(content("Older progress"), isAssistantMessage: true)
        replay.append(content("Latest public progress"), isAssistantMessage: true)
        for index in 0..<250 { replay.append(content("tool-\(index)"), isAssistantMessage: false) }
        XCTAssertEqual(replay.contents.count, 200)
        XCTAssertEqual(String(decoding: replay.contents.first!.data, as: UTF8.self), "Latest public progress")
        XCTAssertFalse(replay.contents.contains { String(decoding: $0.data, as: UTF8.self) == "Older progress" })
        XCTAssertLessThanOrEqual(replay.byteCount, 2_097_152)
        // A different turn may not preserve an earlier turn's protected text.
        replay.selectTurn(hash("next"))
        for index in 0..<200 { replay.append(content("next-tool-\(index)", turn: "next"), isAssistantMessage: false) }
        XCTAssertTrue(replay.contents.allSatisfy { $0.turnHash == hash("next") })
    }

    func testLatestPublicMessageProtectionDoesNotExceedTheByteBudget() {
        var replay = CodexLocalPublicReplayBuffer()
        let session = hash("user"), turn = hash("active")
        let message = CodexLocalPublicContent(sessionHash: session, turnHash: turn,
            data: Data(repeating: 65, count: 600_000), occurredAt: .distantPast)
        replay.append(message, isAssistantMessage: true)
        for _ in 0..<4 {
            replay.append(.init(sessionHash: session, turnHash: turn,
                data: Data(repeating: 66, count: 600_000), occurredAt: .distantPast), isAssistantMessage: false)
        }
        XCTAssertEqual(replay.contents.count, 3)
        XCTAssertEqual(replay.contents.first?.data, message.data)
        XCTAssertEqual(replay.byteCount, 1_800_000)
        XCTAssertLessThanOrEqual(replay.byteCount, 2_097_152)
        replay.append(.init(sessionHash: session, turnHash: turn,
            data: Data(repeating: 67, count: 2_097_153), occurredAt: .distantPast), isAssistantMessage: true)
        XCTAssertEqual(replay.byteCount, 0, "A sole oversized protected message must also be rejected")
        XCTAssertTrue(replay.contents.isEmpty)
    }

    func testBoundedThreadMetadataRejectsInvalidDisplayValues() {
        let metadata = CodexLocalRolloutThreadMetadata(title: String(repeating: "x", count: 513), titleIsExplicitName: true,
            model: String(repeating: "x", count: 257), reasoningEffort: " ", cumulativeTotalTokens: -1)
        XCTAssertTrue(metadata.isEmpty)
        XCTAssertFalse(metadata.titleIsExplicitName)
        XCTAssertNil(metadata.cumulativeTotalTokens)
    }
}

private actor LongMetadataSink {
    var records: [CodexLocalRolloutDecodedRecord] = []
    var contents: [CodexLocalPublicContent] = []
    func append(_ record: CodexLocalRolloutDecodedRecord) { records.append(record) }
    func append(_ content: CodexLocalPublicContent) { contents.append(content) }
}
private actor LongMetadataActiveProvider {
    var executions: [CodexLocalExecutionMetadata.Execution] = []
    func set(_ value: [CodexLocalExecutionMetadata.Execution]) { executions = value }
}
