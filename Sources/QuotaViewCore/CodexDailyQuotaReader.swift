import Foundation
import SQLite3

/// Values here are process-local HMACs. Equal email addresses alone cannot
/// distinguish workspaces, and an account can have more than one user.
struct CodexQuotaLogin: Equatable, Sendable {
    let scope: String
    let user: String?

    func key(workspace: String?) -> String {
        [scope, user ?? "", workspace ?? ""].joined(separator: ":")
    }
}

/// Only a dated percentage and the window it belongs to leave the reader.
public struct CodexDailyQuotaReading: Equatable, Sendable {
    public let date: Date
    public let remaining: Int
    public let minutes: Int
    public let resetsAt: Date
}

/// Recover a day baseline, never a rate. Use the same local source as the
/// activity reader. Keep disk work off the main actor and out of UI updates.
actor CodexDailyQuotaReader {
    private struct Window: Hashable {
        let minutes: Int
        let reset: Int
    }

    private struct Scope: Equatable {
        let home: URL
        let user: String
        let workspace: String
        let start: Date
        let plan: String
        let windows: Set<Window>
    }

    private var scan: Scan?

    func read(home: URL, user: String, workspace: String, limits: RateLimitSnapshot, now: Date,
              calendar: Calendar = .autoupdatingCurrent) -> [CodexDailyQuotaReading] {
        guard !Task.isCancelled, !user.isEmpty, !workspace.isEmpty,
              limits.limitId == nil || limits.limitId == "codex",
              let plan = limits.planType, !plan.isEmpty, plan != "unknown" else { return [] }
        let windows = [limits.primary, limits.secondary].compactMap { period -> Window? in
            guard let period, let minutes = period.windowDurationMins, [300, 10_080].contains(minutes),
                  let reset = period.resetsAt, Double(reset) > now.timeIntervalSince1970,
                  let used = period.usedPercent, (0...100).contains(used) else { return nil }
            return Window(minutes: minutes, reset: reset)
        }
        guard !windows.isEmpty, Set(windows).count == windows.count else { return [] }
        let scope = Scope(home: home, user: user, workspace: workspace, start: calendar.startOfDay(for: now),
                          plan: plan, windows: Set(windows))
        if scan?.scope != scope || (scan?.now ?? now) > now {
            scan = Scan(scope: scope, now: now)
        } else if let previous = scan, let retry = previous.retryAfter, now >= retry {
            // The local index can lag the live account. Retain verified baselines
            // while checking for a missing window, without polling the disk each minute.
            scan = Scan(scope: scope, now: now, first: previous.first)
        }
        if scan?.completed == false {
            scan?.collect()
            if scan?.completed == true, scan?.first.count != scope.windows.count {
                scan?.retryAfter = now.addingTimeInterval(15 * 60)
            }
        }
        guard !Task.isCancelled, let scan else { return [] }
        return scan.first.values.sorted { $0.minutes < $1.minutes }
    }

    /// Batch boundaries are not evidence that the day's search is complete.
    /// Keep only verified results and positions between existing background polls.
    private struct Cursor {
        let session: String
        var offset: UInt64
        var missing: Set<Window>
    }

    private struct Scan {
        let scope: Scope
        let now: Date
        var first: [Window: CodexDailyQuotaReading] = [:]
        var completed = false
        var retryAfter: Date?
        var lastCreated: Int64 = .min
        var lastRow: Int64 = .min
        var partial: Cursor?
        var bytesLeft = 0
        var deadline = ContinuousClock.now
        static let maxEvent = 16_384

        var canRead: Bool {
            !Task.isCancelled && bytesLeft > Self.maxEvent + 1 && ContinuousClock.now < deadline
        }

        mutating func collect() {
            bytesLeft = 8 * 1_024 * 1_024
            deadline = ContinuousClock.now + .milliseconds(200)
            let database = scope.home.appendingPathComponent("state_5.sqlite")
            let sessions = scope.home.appendingPathComponent("sessions", isDirectory: true)
            var handle: OpaquePointer?
            defer { if let handle { sqlite3_close(handle) } }
            guard sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  let db = handle else { return }
            // Break creation-time ties without retaining raw thread IDs. A row
            // is committed only after its file has been checked to completion.
            let sql = """
            SELECT id, rollout_path, creator_user_id, creator_account_id, created_at, rowid
            FROM threads WHERE updated_at >= ? AND created_at <= ? AND (created_at, rowid) > (?, ?)
            ORDER BY created_at, rowid LIMIT 64
            """
            var statement: OpaquePointer?
            defer { if let statement { sqlite3_finalize(statement) } }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let row = statement else { return }
            sqlite3_bind_int64(row, 1, Int64(scope.start.timeIntervalSince1970))
            sqlite3_bind_int64(row, 2, Int64(now.timeIntervalSince1970))
            sqlite3_bind_int64(row, 3, lastCreated)
            sqlite3_bind_int64(row, 4, lastRow)
            func column(_ index: Int32) -> String? { sqlite3_column_text(row, index).map { String(cString: $0) } }
            for _ in 0..<64 {
                guard canRead else { return }
                let step = sqlite3_step(row)
                if step == SQLITE_DONE { completed = true; return }
                guard step == SQLITE_ROW else { return }
                let created = sqlite3_column_int64(row, 4)
                if first.count == scope.windows.count, first.values.allSatisfy({ $0.date.timeIntervalSince1970 < Double(created) }) {
                    completed = true
                    return
                }
                if let id = column(0), !id.isEmpty, let path = column(1), path.hasPrefix("/"),
                   let user = column(2), let workspace = column(3),
                   LocalQuotaIdentity.key(for: user) == scope.user,
                   LocalQuotaIdentity.key(for: workspace) == scope.workspace {
                    let file = URL(fileURLWithPath: path)
                    if CodexLocalRolloutDiscovery.isAllowedRollout(file, sessionsURL: sessions) {
                        let backwards = Double(created) < scope.start.timeIntervalSince1970
                        if !scan(file, id: id, user: user, workspace: workspace, backwards: backwards) { return }
                    }
                }
                partial = nil
                lastCreated = created
                lastRow = sqlite3_column_int64(row, 5)
            }
        }

        // Recheck the session header on every resume. Never retain a file handle,
        // a transaction or bytes from a conversation between refreshes.
        mutating func scan(_ file: URL, id: String, user: String, workspace: String, backwards: Bool) -> Bool {
            guard let session = LocalQuotaIdentity.key(for: id),
                  let handle = try? FileHandle(forReadingFrom: file) else { return true }
            defer { try? handle.close() }
            var fileBudget = min(bytesLeft, 2 * 1_024 * 1_024)
            var header = Data()
            while header.count < CodexLocalRolloutLineDecoder.maximumLineBytes {
                guard fileBudget > 0, canRead else { return false }
                guard let chunk = try? handle.read(upToCount: min(fileBudget, 32_768)), !chunk.isEmpty else { return true }
                bytesLeft -= chunk.count
                fileBudget -= chunk.count
                if let newline = chunk.firstIndex(of: 10) {
                    header.append(chunk[..<newline])
                    break
                }
                header.append(chunk)
            }
            guard let metadata = CodexRolloutEntry(header), metadata.type == "session_meta",
                  metadata.payload["id"] as? String == id,
                  metadata.payload["account_scoped"] as? Bool == true,
                  metadata.payload["creator_user_id"] as? String == user,
                  metadata.payload["creator_account_id"] as? String == workspace,
                  let size = try? handle.seekToEnd() else { return true }
            let start = UInt64(header.count + 1)
            var cursor = Cursor(session: session, offset: backwards ? size : start, missing: scope.windows)
            if let partial, partial.session == session, partial.offset >= start, partial.offset <= size {
                cursor = partial
            }

            // Threads from previous days are searched from the tail back to
            // midnight. New threads are searched from their first event forward.
            while backwards ? cursor.offset > start : cursor.offset < size {
                guard canRead, fileBudget > Self.maxEvent + 1 else {
                    partial = cursor
                    return false
                }
                // Own the records starting in [lo, hi). Read one preceding byte
                // and enough lookahead to include an event crossing the boundary.
                let span = UInt64(min(131_072, fileBudget - Self.maxEvent - 1))
                let lo = backwards ? cursor.offset - min(span, cursor.offset - start) : cursor.offset
                let hi = backwards ? cursor.offset : min(size, lo + span)
                let count = Int(min(size, hi + UInt64(Self.maxEvent)) - lo + 1)
                guard (try? handle.seek(toOffset: lo - 1)) != nil,
                      let block = try? handle.read(upToCount: count), block.count == count else { return false }
                bytesLeft -= count
                fileBudget -= count
                cursor.offset = backwards ? lo : hi
                if consume(block, ownedBytes: Int(hi - lo), backwards: backwards, missing: &cursor.missing) {
                    return true
                }
            }
            return true
        }

        private static let marker = Data("\"token_count\"".utf8)

        mutating func consume(_ block: Data, ownedBytes: Int, backwards: Bool, missing: inout Set<Window>) -> Bool {
            guard var newline = block.firstIndex(of: 10) else { return false }
            var beforeToday = false
            while newline < ownedBytes {
                let start = newline + 1
                guard let end = block[start...].firstIndex(of: 10) else { break }
                newline = end
                let line = block[start..<end]
                guard line.count <= Self.maxEvent, line.range(of: Self.marker) != nil,
                      let event = CodexRolloutEntry(Data(line)), event.type == "event_msg",
                      event.payload["type"] as? String == "token_count",
                      let date = event.timestamp, date <= now else { continue }
                if date < scope.start { beforeToday = true; continue }
                guard let limits = event.payload["rate_limits"] as? [String: Any],
                      limits["limit_id"] as? String == "codex",
                      limits["plan_type"] as? String == scope.plan else { continue }
                for slot in ["primary", "secondary"] {
                    guard let value = limits[slot] as? [String: Any],
                          let minutes = value["window_minutes"] as? Int, let reset = value["resets_at"] as? Int,
                          let used = value["used_percent"] as? NSNumber, CFGetTypeID(used) != CFBooleanGetTypeID(),
                          let percent = Int(exactly: used.doubleValue), (0...100).contains(percent) else { continue }
                    let window = Window(minutes: minutes, reset: reset)
                    guard missing.contains(window) else { continue }
                    if !backwards { missing.remove(window) }
                    if let old = first[window], old.date <= date { continue }
                    first[window] = CodexDailyQuotaReading(date: date, remaining: 100 - percent, minutes: minutes,
                                                         resetsAt: Date(timeIntervalSince1970: Double(reset)))
                }
                if missing.isEmpty { return true }
            }
            return backwards && beforeToday
        }
    }
}
