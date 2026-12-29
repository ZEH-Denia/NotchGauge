import Foundation
import SQLite3

/// Some Codex background turns are intentionally neither persisted as threads
/// nor exposed by a Desktop owner. Their native start metadata is still logged.
/// This adapter reads only identity/start metadata; it never projects log text.
public enum CodexLocalExecutionMetadata {
    public struct Identity: Hashable, Sendable {
        public let threadID: String
        public let sessionHash: String
        public let turnHash: String
        public init(threadID: String, sessionHash: String, turnHash: String) {
            self.threadID = threadID; self.sessionHash = sessionHash; self.turnHash = turnHash
        }
    }
    public struct Execution: Hashable, Sendable {
        public let sessionHash: String
        public let turnHash: String?
        public init(sessionHash: String, turnHash: String?) {
            self.sessionHash = sessionHash; self.turnHash = turnHash
        }
    }
    public struct ReadResult: Sendable {
        public enum Status: Equatable, Sendable { case complete, partial, failed }
        public let identities: [Identity]
        /// These threads had their latest start checked. An absent identity
        /// means no memory proof, including an unsupported/oversized new start.
        public let resolvedSessions: Set<String>
        public let failedSessions: Set<String>
        public let status: Status
        public init(identities: [Identity], resolvedSessions: Set<String>, failedSessions: Set<String>, status: Status) {
            self.identities = identities; self.resolvedSessions = resolvedSessions
            self.failedSessions = failedSessions; self.status = status
        }
    }
    /// One service belongs to one configured directory/generation. Mapping is
    /// metadata only; it never establishes a turn or remembers a session kind.
    public actor Service {
        private let codexHome: URL
        private var threadIDs: [String: String] = [:]
        private var order: [String] = []
        private var cursor: DiscoveryCursor?
        private var preferredPivot: String?
        private let discovery = DiscoveryFrontier()
        private let snapshot = PollSnapshot()
        public init(codexHome: URL) { self.codexHome = codexHome.standardizedFileURL }
        // A native event with a known session can only match that session.
        // Hooks and periodic discovery still need the full alias search.
        func readSession(_ execution: Execution, now: Date) -> ReadResult {
            guard threadIDs[execution.sessionHash] != nil else {
                return refresh(preferred: [execution], now: now, fullSweep: false)
            }
            return CodexLocalExecutionMetadata.readMetadata(codexHome: codexHome, preferred: [execution], now: now,
                threadIDs: &threadIDs, order: &order, cursor: &cursor, preferredPivot: &preferredPivot,
                singleSession: true)
        }

        func refresh(preferred: [Execution], now: Date, fullSweep: Bool) -> ReadResult {
            if fullSweep { discovery.reset() }
            return CodexLocalExecutionMetadata.readMetadata(codexHome: codexHome, preferred: preferred, now: now,
                threadIDs: &threadIDs, order: &order, cursor: &cursor, preferredPivot: &preferredPivot,
                discovery: discovery, snapshot: snapshot, fullSweep: fullSweep)
        }

        public func read(preferred: [Execution] = [], now: Date = Date()) -> ReadResult {
            refresh(preferred: preferred, now: now, fullSweep: true)
        }
    }
    static let maximumRecordBytes = 65_536
    static let maximumReadBytes = 2_097_152
    static let maximumRecords = 128

    // One read-only handle per service. data_version is comparable only on the
    // same connection. Never keep a read transaction open between polls.
    private final class PollSnapshot {
        private var handle: OpaquePointer?
        private var file: (device: UInt64, inode: UInt64)?
        private var cached: (version: Int64, lower: Int64, upper: Int64,
                             preferred: [Execution], result: ReadResult)?

        deinit { close() }

        func close() {
            cached = nil
            if let handle { sqlite3_close_v2(handle) }
            handle = nil
            file = nil
        }

        private func identity(_ path: String) -> (device: UInt64, inode: UInt64)? {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let device = attrs[.systemNumber] as? NSNumber,
                  let inode = attrs[.systemFileNumber] as? NSNumber,
                  FileManager.default.isReadableFile(atPath: path) else { return nil }
            return (device.uint64Value, inode.uint64Value)
        }

        func open(_ path: String) -> OpaquePointer? {
            guard let current = identity(path) else { close(); return nil }
            if let handle, let file, file == current { return handle }
            close()
            guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  let after = identity(path), current == after else { close(); return nil }
            file = current
            return handle
        }

        func version() -> Int64? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(handle, "PRAGMA main.data_version", -1, &statement, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return sqlite3_column_int64(statement, 0)
        }

        func reuse(version: Int64, lower: Int64, upper: Int64, preferred: [Execution]) -> ReadResult? {
            guard let cached, cached.version == version, cached.preferred == preferred,
                  lower >= cached.lower, upper >= cached.upper, upper - cached.upper < 15 else { return nil }
            if lower == cached.lower && upper == cached.upper { return cached.result }
            // A moving 24-hour window can admit future starts or expire old
            // ones even when the database is byte-for-byte unchanged.
            let sql = """
            SELECT 1 FROM logs WHERE ts >= ? AND ts < ?
            UNION ALL SELECT 1 FROM logs WHERE ts > ? AND ts <= ? LIMIT 1
            """
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            for (index, value) in [cached.lower, lower, cached.upper, upper].enumerated() {
                sqlite3_bind_int64(statement, Int32(index + 1), value)
            }
            return sqlite3_step(statement) == SQLITE_DONE ? cached.result : nil
        }

        func save(version: Int64?, lower: Int64, upper: Int64, preferred: [Execution], result: ReadResult) {
            guard let version, result.status == .complete else { cached = nil; return }
            cached = (version, lower, upper, preferred, result)
        }
    }

    private struct DiscoveryCursor {
        let timestamp: Int64
        let nanoseconds: Int64
        let rowID: Int64
    }
    /// The log is append-only between maintenance sweeps. Check both the
    /// append frontier (including backdated inserts) and records entering the
    /// clock window. Only discovery is skipped. Every mapped thread still
    /// gets a fresh latest-start check, including edits and revocations.
    private final class DiscoveryFrontier {
        private var last: (id: Int64, upper: Int64, file: NSNumber)?
        private var searched = Set<String>()
        private var lastSweep: Int64?

        func reset() {
            last = nil
            lastSweep = nil
            searched.removeAll(keepingCapacity: true)
        }

        func needsScan(database: OpaquePointer, lower: Int64, upper: Int64, missing: Set<String>) -> Bool {
            var tail: OpaquePointer?
            defer { sqlite3_finalize(tail) }
            guard sqlite3_prepare_v2(database, "SELECT max(id) FROM logs", -1, &tail, nil) == SQLITE_OK,
                  sqlite3_step(tail) == SQLITE_ROW else { reset(); return true }
            let id = sqlite3_column_int64(tail, 0)
            guard let path = sqlite3_db_filename(database, "main"),
                  let file = try? FileManager.default.attributesOfItem(atPath: String(cString: path))[.systemFileNumber] as? NSNumber
            else { reset(); return true }
            // Hooks can run without the rollout poller. Enforce the same
            // maintenance bound here and remember interleaved alias requests.
            if let lastSweep, upper - lastSweep >= 15 { reset() }
            let previous = last
            last = (id, upper, file)
            guard let previous, file == previous.file, id >= previous.id, upper >= previous.upper else {
                searched = missing
                lastSweep = upper
                return true
            }
            if !missing.isSubset(of: searched) {
                searched.formUnion(missing)
                if searched.count > maximumRecords { searched = missing }
                return true
            }
            // Separate index ranges avoid scanning every log line for the day.
            let sql = """
            SELECT 1 FROM logs NOT INDEXED WHERE id > ? AND ts BETWEEN ? AND ?
              AND thread_id IS NOT NULL AND target = 'codex_core::session::handlers'
            UNION ALL
            SELECT 1 FROM logs WHERE ts > ? AND ts <= ?
              AND thread_id IS NOT NULL AND target = 'codex_core::session::handlers'
            LIMIT 1
            """
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { reset(); return true }
            for (index, value) in [previous.id, lower, upper, previous.upper, upper].enumerated() {
                sqlite3_bind_int64(statement, Int32(index + 1), value)
            }
            return sqlite3_step(statement) != SQLITE_DONE
        }
    }

    private final class Budget {
        let deadline: UnsafeMutablePointer<TimeInterval>
        let end: TimeInterval
        var bytes = 0
        var records = 0
        var limit = CodexLocalExecutionMetadata.maximumReadBytes
        init() {
            end = ProcessInfo.processInfo.systemUptime + 0.05
            deadline = .allocate(capacity: 1)
            deadline.initialize(to: end)
        }
        deinit { deadline.deinitialize(count: 1); deadline.deallocate() }
        var available: Bool { ProcessInfo.processInfo.systemUptime < deadline.pointee }
        func charge(_ count: Int) -> Bool {
            guard count >= 0, bytes + count <= limit, available else { return false }
            bytes += count
            return true
        }
    }

    /// Compatibility for one-shot callers. Live transports share Service so
    /// discovery can advance and preferred executions are never globally ranked.
    static func memoryIdentities(codexHome: URL, now: Date = Date()) -> [Identity] {
        var threadIDs: [String: String] = [:], order: [String] = []
        var cursor: DiscoveryCursor?, preferredPivot: String?
        return readMetadata(codexHome: codexHome, preferred: [], now: now,
            threadIDs: &threadIDs, order: &order, cursor: &cursor, preferredPivot: &preferredPivot).identities
    }

    private static func readMetadata(codexHome: URL, preferred: [Execution], now: Date,
                                     threadIDs: inout [String: String], order: inout [String],
                                     cursor: inout DiscoveryCursor?, preferredPivot: inout String?,
                                     singleSession: Bool = false, discovery: DiscoveryFrontier? = nil,
                                     snapshot: PollSnapshot? = nil, fullSweep: Bool = false) -> ReadResult {
        var wanted = Set<String>()
        let executions = preferred.prefix(maximumRecords).filter { wanted.insert($0.sessionHash).inserted }
        let pivot = preferredPivot.flatMap { hash in executions.firstIndex { $0.sessionHash == hash } }
        let prioritized = pivot.map { Array(executions[($0 + 1)...]) + Array(executions[...$0]) } ?? executions
        let connection = snapshot ?? PollSnapshot()
        guard let database = connection.open(codexHome.appendingPathComponent("logs_2.sqlite").path) else {
            discovery?.reset()
            return .init(identities: [], resolvedSessions: [], failedSessions: wanted, status: .failed)
        }
        var reusable = false
        defer { if !reusable || snapshot == nil { connection.close() } }
        sqlite3_busy_timeout(database, 20)
        let budget = Budget()
        sqlite3_progress_handler(database, 1000, { raw in
            guard let raw else { return 1 }
            return ProcessInfo.processInfo.systemUptime >= raw.assumingMemoryBound(to: TimeInterval.self).pointee ? 1 : 0
        }, budget.deadline)
        defer { sqlite3_progress_handler(database, 0, nil, nil) }
        let lower = Int64(now.timeIntervalSince1970 - 86_400), upper = Int64(now.timeIntervalSince1970 + 2)
        // All latest-start checks in a poll should see the same snapshot. Keep
        // the statement and transaction local so the next poll sees new writes
        // and an idle board never holds a WAL checkpoint open.
        guard sqlite3_exec(database, "BEGIN", nil, nil, nil) == SQLITE_OK else {
            return .init(identities: [], resolvedSessions: [], failedSessions: wanted, status: .failed)
        }
        defer {
            reusable = sqlite3_exec(database, "ROLLBACK", nil, nil, nil) == SQLITE_OK
        }
        let version = snapshot?.version()
        if !fullSweep, cursor == nil, let version,
           let result = snapshot?.reuse(version: version, lower: lower, upper: upper, preferred: executions) {
            return result
        }
        var latest: OpaquePointer?
        defer { sqlite3_finalize(latest) }
        var identities: [Identity] = [], resolved = Set<String>(), failed = Set<String>()
        func read(_ hash: String, preferredTarget: Bool = false) {
            guard !resolved.contains(hash), !failed.contains(hash), let thread = threadIDs[hash] else { return }
            guard budget.available, budget.records < maximumRecords else { return }
            if preferredTarget { preferredPivot = hash }
            switch latestStart(database: database, statement: &latest, threadID: thread, lower: lower, upper: upper, budget: budget) {
            case .resolved(let identity):
                resolved.insert(hash)
                if let identity { identities.append(identity) }
            case .failed: failed.insert(hash)
            }
        }
        if singleSession, let execution = executions.first {
            read(execution.sessionHash)
            return .init(identities: identities, resolvedSessions: resolved,
                         failedSessions: wanted.subtracting(resolved), status: resolved.isEmpty ? .failed : .complete)
        }

        // Known current executions run before discovery or unrelated requests.
        // Leave half the existing time budget for discovery/new mappings. A
        // fixed provider order cannot starve its later targets on every poll.
        if prioritized.count > 1 {
            budget.deadline.pointee = min(budget.end, ProcessInfo.processInfo.systemUptime + 0.025)
            budget.limit = maximumReadBytes - maximumRecords * (1024 + 24)
        }
        for execution in prioritized { read(execution.sessionHash, preferredTarget: true) }
        budget.deadline.pointee = budget.end; budget.limit = maximumReadBytes

        var discoveryComplete = true
        // Never cut short a history walk or rely on an incomplete mapping.
        let needsScan = cursor != nil || threadIDs.count >= maximumRecords
            || discovery?.needsScan(database: database, lower: lower, upper: upper,
                                    missing: wanted.subtracting(threadIDs.keys)) != false
        if needsScan {
            // Many discovery rows describe the same thread. Reuse only hashes,
            // never the result of classifying a turn.
            var hashes = Dictionary(uniqueKeysWithValues: threadIDs.map { ($0.value, $0.key) })
            func remember(_ thread: String) {
                let hash = hashes[thread] ?? CodexActivityPrivacy.hashIdentifier(thread)
                hashes[thread] = hash
                if threadIDs[hash] == nil, threadIDs.count >= maximumRecords {
                    guard let oldest = order.first(where: { !wanted.contains($0) }) else { return }
                    threadIDs.removeValue(forKey: oldest); order.removeAll { $0 == oldest }
                }
                threadIDs[hash] = thread
                order.removeAll { $0 == hash }; order.append(hash)
            }
            // A small head pass notices new threads; the rest walks older metadata
            // with a keyset cursor. Only IDs/clocks are read, not message payloads.
            let headCount = cursor == nil ? maximumRecords : 16
            let head = discover(database: database, lower: lower, upper: upper, cursor: nil, limit: headCount, budget: budget)
            for row in head.rows { remember(row.thread) }
            discoveryComplete = head.complete
            if let previous = cursor {
                let page = discover(database: database, lower: lower, upper: upper, cursor: previous,
                    limit: maximumRecords - headCount, budget: budget)
                for row in page.rows { remember(row.thread) }
                if let last = page.lastCursor { cursor = last }
                if page.complete, page.scannedCount < maximumRecords - headCount { cursor = nil }
                discoveryComplete = discoveryComplete && page.complete && cursor == nil
            } else {
                if let last = head.lastCursor, !head.complete || head.scannedCount == headCount { cursor = last }
                discoveryComplete = discoveryComplete && cursor == nil
            }
            if !discoveryComplete && cursor == nil { discovery?.reset() }
        }
        // Newly discovered preferred hashes also precede every other thread.
        for execution in prioritized { read(execution.sessionHash, preferredTarget: true) }
        for hash in order.reversed() { read(hash) }
        failed.formUnion(wanted.union(threadIDs.keys).subtracting(resolved))
        let complete = failed.isEmpty && discoveryComplete
        let result = ReadResult(identities: identities, resolvedSessions: resolved, failedSessions: failed,
                                status: complete ? .complete : resolved.isEmpty ? .failed : .partial)
        snapshot?.save(version: version, lower: lower, upper: upper, preferred: executions, result: result)
        return result
    }

    private enum ThreadRead { case resolved(Identity?), failed }
    private static func latestStart(database: OpaquePointer, statement prepared: inout OpaquePointer?,
                                    threadID: String, lower: Int64, upper: Int64, budget: Budget) -> ThreadRead {
        guard budget.available, budget.records < maximumRecords else { return .failed }
        budget.records += 1
        let sql = """
        SELECT
          CASE WHEN length(CAST(feedback_log_body AS BLOB)) <= 65536 THEN feedback_log_body ELSE NULL END,
          length(CAST(feedback_log_body AS BLOB)) FROM logs
        WHERE thread_id = ? AND ts >= ? AND ts <= ? AND target = 'codex_core::session::handlers'
          AND module_path = 'codex_core::session::handlers'
          AND file = 'core/src/session/handlers.rs'
          AND CAST(substr(CAST(feedback_log_body AS BLOB), 1, 2048) AS TEXT)
            LIKE 'session_loop{thread_id=%}: Submission sub=Submission { id:%op: TurnInput %'
        ORDER BY ts DESC, ts_nanos DESC, id DESC LIMIT 1
        """
        if prepared == nil {
            guard sqlite3_prepare_v2(database, sql, -1, &prepared, nil) == SQLITE_OK else { return .failed }
        }
        guard let statement = prepared else { return .failed }
        defer { sqlite3_reset(statement) }
        bind(threadID, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, lower); sqlite3_bind_int64(statement, 3, upper)
        let outcome = sqlite3_step(statement)
        if outcome == SQLITE_DONE { return .resolved(nil) }
        guard outcome == SQLITE_ROW else { return .failed }
        let count = Int(sqlite3_column_int64(statement, 1))
        // An oversized newest start invalidates this thread's old proof only.
        // NULL bodies do not consume another thread's transfer budget.
        guard count > 0, count <= maximumRecordBytes else { return .resolved(nil) }
        guard budget.charge(count), let bytes = sqlite3_column_blob(statement, 0) else { return .failed }
        guard let turn = memoryTurnID(threadID: threadID, bytes: Array(UnsafeBufferPointer(
            start: bytes.assumingMemoryBound(to: UInt8.self), count: count))) else { return .resolved(nil) }
        return .resolved(.init(threadID: threadID, sessionHash: CodexActivityPrivacy.hashIdentifier(threadID),
                              turnHash: CodexActivityPrivacy.hashIdentifier(turn)))
    }

    private struct DiscoveryRow { let thread: String; let cursor: DiscoveryCursor }
    private struct DiscoveryResult {
        var rows: [DiscoveryRow] = []
        var complete = false
        var scannedCount = 0
        var lastCursor: DiscoveryCursor?
    }
    private static func discover(database: OpaquePointer, lower: Int64, upper: Int64,
                                 cursor: DiscoveryCursor?, limit: Int, budget: Budget) -> DiscoveryResult {
        guard budget.available, limit > 0 else { return .init() }
        let older = cursor == nil ? "" : " AND (ts < ? OR (ts = ? AND (ts_nanos < ? OR (ts_nanos = ? AND id < ?))))"
        let sql = """
        SELECT thread_id, ts, ts_nanos, id FROM logs
        WHERE ts >= ? AND ts <= ? AND target = 'codex_core::session::handlers'
          AND module_path = 'codex_core::session::handlers'
          AND file = 'core/src/session/handlers.rs' AND thread_id IS NOT NULL
        \(older)
        ORDER BY ts DESC, ts_nanos DESC, id DESC LIMIT ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return .init() }
        defer { sqlite3_finalize(statement) }
        // Bound the ordered scan at the cursor rather than revisiting the
        // entire head on each page. The nanosecond/id tie-breakers still apply.
        sqlite3_bind_int64(statement, 1, lower)
        sqlite3_bind_int64(statement, 2, min(upper, cursor?.timestamp ?? upper))
        var index: Int32 = 3
        if let cursor {
            for value in [cursor.timestamp, cursor.timestamp, cursor.nanoseconds, cursor.nanoseconds, cursor.rowID] {
                sqlite3_bind_int64(statement, index, value); index += 1
            }
        }
        sqlite3_bind_int(statement, index, Int32(limit))
        var result = DiscoveryResult()
        while budget.available {
            let outcome = sqlite3_step(statement)
            if outcome == SQLITE_DONE { result.complete = true; return result }
            guard outcome == SQLITE_ROW else { return result }
            let location = DiscoveryCursor(timestamp: sqlite3_column_int64(statement, 1),
                nanoseconds: sqlite3_column_int64(statement, 2), rowID: sqlite3_column_int64(statement, 3))
            result.scannedCount += 1; result.lastCursor = location
            guard let bytes = sqlite3_column_text(statement, 0) else { continue }
            let count = Int(sqlite3_column_bytes(statement, 0))
            guard count > 0, count <= 1024 else { continue }
            guard budget.charge(count + 24) else { return result }
            let thread = String(cString: bytes)
            result.rows.append(.init(thread: thread, cursor: location))
        }
        return result
    }

    private static func bind(_ text: String, to statement: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    /// Parse the Rust Debug envelope by structure. Quoted prompt/tool content is
    /// opaque, so it cannot forge a start field or an execution identity.
    static func memoryTurnID(threadID: String, bytes: [UInt8]) -> String? {
        guard bytes.count <= maximumRecordBytes, threadID.utf8.count <= 1024 else { return nil }
        let prefix = Array("session_loop{thread_id=\(threadID)}: Submission sub=Submission { id: ".utf8)
        guard bytes.starts(with: prefix) else { return nil }
        var cursor = prefix.count
        guard let turn = quoted(bytes, cursor: &cursor), !turn.isEmpty, turn.utf8.count <= 1024 else { return nil }
        let opening = Array(", op: TurnInput { request: TurnInputRequest {".utf8)
        guard bytes[cursor...].starts(with: opening) else { return nil }
        cursor += opening.count
        var depth = 3, matches = 0
        let marker = Array("start: TurnStartOptions { turn_trigger: Some(\"memory_consolidation\"),".utf8)
        while cursor < bytes.count {
            if bytes[cursor] == 34 {
                guard skipQuoted(bytes, cursor: &cursor) else { return nil }
                continue
            }
            if depth == 3, bytes[cursor...].starts(with: marker),
               cursor == 0 || bytes[cursor - 1] == 32 || bytes[cursor - 1] == 44 {
                matches += 1
            }
            if bytes[cursor] == 123 { depth += 1 }
            else if bytes[cursor] == 125 { depth -= 1; if depth < 0 { return nil } }
            cursor += 1
        }
        return depth == 0 && matches == 1 ? turn : nil
    }

    private static func quoted(_ bytes: [UInt8], cursor: inout Int) -> String? {
        let start = cursor
        guard skipQuoted(bytes, cursor: &cursor), cursor > start + 1 else { return nil }
        let value = bytes[(start + 1)..<(cursor - 1)]
        // IDs never need escaped Rust Debug strings; reject ambiguous encodings.
        guard !value.contains(92) else { return nil }
        return String(bytes: value, encoding: .utf8)
    }

    private static func skipQuoted(_ bytes: [UInt8], cursor: inout Int) -> Bool {
        guard cursor < bytes.count, bytes[cursor] == 34 else { return false }
        cursor += 1
        while cursor < bytes.count {
            if bytes[cursor] == 92 { cursor += 2 }
            else if bytes[cursor] == 34 { cursor += 1; return true }
            else { cursor += 1 }
        }
        return false
    }
}
