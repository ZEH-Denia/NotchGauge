import CoreServices
import Darwin
import Foundation
import SQLite3

/// Actor-confined discovery. It does not decode activity, publish UI or modify Codex files.
final class CodexLocalRolloutDiscovery {
    typealias SessionMetadata = (threadID: String, sessionHash: String, workspaceName: String?,
        kind: CodexActivitySessionKind, subagentIdentity: CodexActivitySubagentIdentity?, desktopThreadID: UUID?,
        workingDirectory: String?)

    /// Use live stat values, not URL's cached attributes. Same-size rewrites and
    /// atomic replacement must invalidate the header as well as appends/truncation.
    private struct MetadataStamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int

        init?(_ file: URL) {
            var value = stat()
            guard stat(file.path, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
            device = value.st_dev; inode = value.st_ino; size = value.st_size
            modifiedSeconds = value.st_mtimespec.tv_sec; modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec; changedNanos = value.st_ctimespec.tv_nsec
        }
    }

    private struct CachedMetadata {
        let stamp: MetadataStamp
        let value: SessionMetadata
        var lastUse: UInt64
    }
    private var metadataCache: [URL: CachedMetadata] = [:]
    private var metadataAccess: UInt64 = 0
    private(set) var metadataReadCount = 0

    /// A quiet tail can skip the expensive path walk without ever authorizing
    /// a read. Any change or missing stamp goes through normal validation.
    func unchangedAtEOF(_ file: URL, offset: UInt64, device: UInt64, inode: UInt64) -> Bool {
        guard let cached = metadataCache[file], cached.stamp.size >= 0,
              UInt64(cached.stamp.size) == offset, UInt64(cached.stamp.device) == device,
              UInt64(cached.stamp.inode) == inode else { return false }
        return MetadataStamp(file) == cached.stamp
    }

    /// Shared by discovery and tail polling; mutable state stays on the client actor.
    func sessionMetadata(from file: URL) -> SessionMetadata? {
        guard let stamp = MetadataStamp(file) else {
            metadataCache.removeValue(forKey: file)
            return nil
        }
        metadataAccess &+= 1
        if var cached = metadataCache[file], cached.stamp == stamp {
            cached.lastUse = metadataAccess
            metadataCache[file] = cached
            return cached.value
        }
        metadataCache.removeValue(forKey: file)
        metadataReadCount += 1
        guard let value = Self.readSessionMetadata(from: file) else { return nil }
        // Never cache a header whose file changed while it was being read.
        if MetadataStamp(file) == stamp {
            if metadataCache.count >= 2048,
               let oldest = metadataCache.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
                metadataCache.removeValue(forKey: oldest)
            }
            metadataCache[file] = CachedMetadata(stamp: stamp, value: value, lastUse: metadataAccess)
        }
        return value
    }

    struct Candidate: Sendable, Equatable {
        let fileURL: URL
        let threadID: String
        let sessionHash: String
        let workspaceName: String?
        let sessionKind: CodexActivitySessionKind
        let metadataKind: CodexActivitySessionKind
        let title: String?
        let threadMetadata: CodexLocalRolloutThreadMetadata?
    }

    private let codexHomeURL: URL
    private let maximumCandidateCount: Int
    private let fileManager: FileManager
    private var directoryEnumerator: FileManager.DirectoryEnumerator?
    private var discoveredFiles: [URL: Date] = [:]
    private var directoryCandidates: [URL: Candidate] = [:]
    private var databaseCandidates: [URL: Candidate] = [:]
    private var databaseInternalHashes: [URL: Set<String>] = [:]
    /// Authoritative exclusions can retract an already-observed identity without
    /// admitting a new internal task to the visible activity stream.
    private(set) var excludedIdentities: [URL: CodexLocalRolloutThreadIdentity] = [:]
    private(set) var readFailed = false
    private(set) var unsupportedMetadata = false

    init(codexHomeURL: URL, maximumCandidateCount: Int, fileManager: FileManager) {
        self.codexHomeURL = codexHomeURL
        self.maximumCandidateCount = maximumCandidateCount
        self.fileManager = fileManager
    }

    func reset() {
        metadataCache.removeAll()
        directoryEnumerator = nil
        discoveredFiles.removeAll()
        directoryCandidates.removeAll()
        databaseCandidates.removeAll()
        databaseInternalHashes.removeAll()
        excludedIdentities.removeAll()
    }

    func recheck() { directoryEnumerator = nil }

    func recentCandidates(changedFiles: Set<URL> = [], sweep: Bool = true) -> [Candidate] {
        let databaseURL = codexHomeURL
            .appendingPathComponent("state_5.sqlite")
        let sessionsURL = codexHomeURL
            .appendingPathComponent("sessions", isDirectory: true)
            .standardizedFileURL
        if sweep {
            readFailed = false
            unsupportedMetadata = false
        }
        let previousInternalHashes = databaseInternalHashes
        let previousIdentities = excludedIdentities
        databaseInternalHashes.removeAll()
        excludedIdentities.removeAll()
        if let candidates = candidatesFromDatabase(databaseURL: databaseURL, sessionsURL: sessionsURL) {
            databaseCandidates = Dictionary(candidates.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first })
        } else {
            databaseInternalHashes = previousInternalHashes
            excludedIdentities = previousIdentities
            databaseCandidates = databaseCandidates.filter { file, candidate in
                guard Self.isAllowedRollout(file, sessionsURL: sessionsURL),
                      let metadata = sessionMetadata(from: file) else { return false }
                return metadata.threadID == candidate.threadID && metadata.kind == candidate.metadataKind
            }
        }
        if sweep {
            let candidates = candidatesFromSessionsDirectory(sessionsURL)
            directoryCandidates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.fileURL, $0) })
        }
        for file in changedFiles {
            directoryCandidates[file] = nil
            guard Self.isAllowedRollout(file, sessionsURL: sessionsURL) else {
                databaseCandidates[file] = nil
                discoveredFiles[file] = nil
                continue
            }
            discoveredFiles[file] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            directoryCandidates[file] = directoryCandidate(file)
        }
        let merged = directoryCandidates.merging(databaseCandidates) { _, database in database }
        let dated = merged.values.compactMap { candidate -> (Candidate, Date)? in
            let file = candidate.fileURL
            guard databaseInternalHashes[file]?.contains(candidate.sessionHash) != true,
                  excludedIdentities[file]?.sessionHash != candidate.sessionHash else { return nil }
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (candidate, date ?? .distantPast)
        }
        // Changed paths may arrive faster than the periodic directory sweep.
        // Bound the retained directory candidates and let the sweep refill them.
        let ordered = dated.sorted {
            $0.1 == $1.1 ? $0.0.fileURL.path < $1.0.fileURL.path : $0.1 > $1.1
        }
        if directoryCandidates.count > maximumCandidateCount * 2 {
            let retained = Set(ordered.prefix(maximumCandidateCount * 2).map { $0.0.fileURL })
            directoryCandidates = directoryCandidates.filter { retained.contains($0.key) }
        }
        if discoveredFiles.count > 2048 {
            discoveredFiles = Dictionary(uniqueKeysWithValues: discoveredFiles.sorted { $0.value > $1.value }
                .prefix(1024).map { ($0.key, $0.value) })
        }
        return ordered.prefix(maximumCandidateCount).map { $0.0 }
    }

    private func candidatesFromDatabase(
        databaseURL: URL,
        sessionsURL: URL
    ) -> [Candidate]? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            nil
        ) == SQLITE_OK, let database
        else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 100)

        // Columns differ across Codex releases. Project each optional field into
        // a stable position instead of making all metadata depend on one schema.
        var columns = Set<String>()
        var schema: OpaquePointer?
        if sqlite3_prepare_v2(database, "PRAGMA table_info(threads)", -1, &schema, nil) == SQLITE_OK,
           let schema {
            while sqlite3_step(schema) == SQLITE_ROW {
                if let name = sqlite3_column_text(schema, 1) { columns.insert(String(cString: name)) }
            }
        }
        if let schema { sqlite3_finalize(schema) }
        func field(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
        let sql = """
        SELECT id, rollout_path, cwd, \(field("source")), \(field("thread_source")),
               \(field("title")), \(field("name")), \(field("model")),
               \(field("reasoning_effort")), \(field("tokens_used"))
        FROM threads
        WHERE archived = 0
        ORDER BY updated_at_ms DESC, id DESC
        LIMIT ?
        """
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(database, sql, -1, &statement, nil) != SQLITE_OK {
            if let statement { sqlite3_finalize(statement) }
            return nil
        }
        guard let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(max(maximumCandidateCount, 1024)))

        var result: [Candidate] = []
        // The UI candidate cap must not truncate internal-task exclusions.
        // SQL still bounds this scan to 1024 rows.
        var row = sqlite3_step(statement)
        while row == SQLITE_ROW {
            defer { row = sqlite3_step(statement) }
            let databaseKind = CodexActivitySessionKind.classify(
                source: sqlite3_column_text(statement, 3).map { String(cString: $0) },
                threadSource: sqlite3_column_text(statement, 4).map { String(cString: $0) }
            )
            guard result.count < maximumCandidateCount || databaseKind == .internalTask else { continue }
            guard let idPointer = sqlite3_column_text(statement, 0),
                  let pathPointer = sqlite3_column_text(statement, 1)
            else {
                continue
            }
            let sessionHash = CodexActivityPrivacy.hashIdentifier(
                String(cString: idPointer)
            )
            let fileURL = URL(
                fileURLWithPath: String(cString: pathPointer)
            ).standardizedFileURL
            guard Self.isAllowedRollout(
                fileURL,
                sessionsURL: sessionsURL
            ) else {
                continue
            }
            guard databaseKind != .internalTask else {
                databaseInternalHashes[fileURL, default: []].insert(sessionHash)
                if let metadata = sessionMetadata(from: fileURL), metadata.sessionHash == sessionHash {
                    excludedIdentities[fileURL] = .init(threadID: metadata.threadID, sessionHash: sessionHash,
                                                         sessionKind: .internalTask)
                }
                continue
            }
            guard let metadata = sessionMetadata(from: fileURL),
                  metadata.sessionHash == sessionHash else { continue }
            guard metadata.kind != .internalTask else {
                excludedIdentities[fileURL] = .init(threadID: metadata.threadID, sessionHash: sessionHash,
                                                     sessionKind: .internalTask)
                continue
            }
            let kind = CodexActivitySessionKind.resolving(databaseKind, metadata.kind)
            let workspaceName: String?
            if let cwdPointer = sqlite3_column_text(statement, 2) {
                workspaceName = CodexActivityPrivacy.workspaceName(
                    from: String(cString: cwdPointer)
                )
            } else {
                workspaceName = nil
            }
            func text(_ index: Int32) -> String? {
                sqlite3_column_text(statement, index).map { String(cString: $0) }
            }
            let explicitName = text(6)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasExplicitName = explicitName.map { !$0.isEmpty && $0.utf8.count <= 512 } ?? false
            let total = sqlite3_column_type(statement, 9) == SQLITE_INTEGER
                ? sqlite3_column_int64(statement, 9) : nil
            let displayMetadata = CodexLocalRolloutThreadMetadata(
                title: hasExplicitName ? explicitName : text(5), titleIsExplicitName: hasExplicitName,
                model: text(7), reasoningEffort: text(8), cumulativeTotalTokens: total,
                desktopThreadID: kind == .user ? metadata.desktopThreadID : nil,
                workingDirectory: kind == .user ? text(2) ?? metadata.workingDirectory : nil
            )
            result.append(
                Candidate(
                    fileURL: fileURL,
                    threadID: metadata.threadID,
                    sessionHash: sessionHash,
                    workspaceName: workspaceName,
                    sessionKind: kind,
                    metadataKind: metadata.kind,
                    title: displayMetadata.title ?? metadata.subagentIdentity?.title,
                    threadMetadata: displayMetadata.isEmpty ? nil : displayMetadata
                )
            )
        }
        return row == SQLITE_DONE ? result : nil
    }

    private func candidatesFromSessionsDirectory(
        _ sessionsURL: URL
    ) -> [Candidate] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sessionsURL.path, isDirectory: &isDirectory) else {
            // Missing is normal on first install; inaccessible ancestors are not.
            var ancestor = sessionsURL.deletingLastPathComponent()
            while !fileManager.fileExists(atPath: ancestor.path), ancestor.path != "/" {
                ancestor.deleteLastPathComponent()
            }
            if !fileManager.isReadableFile(atPath: ancestor.path)
                || !fileManager.isExecutableFile(atPath: ancestor.path) { readFailed = true }
            return []
        }
        guard isDirectory.boolValue, fileManager.isReadableFile(atPath: sessionsURL.path),
              fileManager.isExecutableFile(atPath: sessionsURL.path) else {
            readFailed = true
            return []
        }
        if directoryEnumerator == nil {
            directoryEnumerator = fileManager.enumerator(
                at: sessionsURL, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in false }
            )
        }
        // Keep the traversal cursor across polls; large histories cannot block a poll
        // or permanently starve records past the first page.
        var files: [URL] = []
        for _ in 0..<512 {
            guard let next = directoryEnumerator?.nextObject() as? URL else {
                directoryEnumerator = nil
                break
            }
            if (try? next.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
               (!fileManager.isReadableFile(atPath: next.path) || !fileManager.isExecutableFile(atPath: next.path)) {
                readFailed = true
            }
            files.append(next)
        }
        // Codex's dated layout gives new tasks a fast path while history is scanned.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        for calendar in [Calendar.current, utc] {
            for offset in [0, -1] {
                let date = calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                let relative = String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
                let today = sessionsURL.appendingPathComponent(relative)
                if let scan = fileManager.enumerator(at: today, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) {
                    for _ in 0..<128 {
                        guard let next = scan.nextObject() as? URL else { break }
                        files.append(next)
                    }
                }
            }
        }
        for file in files where Self.isAllowedRollout(file, sessionsURL: sessionsURL) {
            discoveredFiles[file.standardizedFileURL] =
                (try? file.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
        }
        discoveredFiles = Dictionary(uniqueKeysWithValues: discoveredFiles.keys.compactMap { file in
            // Enumerator URLs cache resource values. Revalidate the live path after
            // Codex archives/deletes a rollout, rather than retaining a phantom file.
            var file = file
            file.removeAllCachedResourceValues()
            guard Self.isAllowedRollout(file, sessionsURL: sessionsURL) else { return nil }
            // Refresh cached metadata dates so an older task that resumes is promoted.
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return (file, date)
        })
        let recent = discoveredFiles.sorted { $0.value > $1.value }.prefix(1024)
        discoveredFiles = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        var result: [Candidate] = []
        for (file, _) in recent {
            if let candidate = directoryCandidate(file) { result.append(candidate) }
            if result.count == maximumCandidateCount { break }
        }
        return result
    }

    private func directoryCandidate(_ file: URL) -> Candidate? {
        guard fileManager.isReadableFile(atPath: file.path) else { readFailed = true; return nil }
        guard let metadata = sessionMetadata(from: file) else {
            if let line = Self.readMetadataLine(from: file),
               let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
               object["type"] as? String == "session_meta" {
                unsupportedMetadata = true
            }
            return nil
        }
        guard metadata.kind != .internalTask,
              databaseInternalHashes[file]?.contains(metadata.sessionHash) != true else {
            excludedIdentities[file] = .init(threadID: metadata.threadID, sessionHash: metadata.sessionHash,
                                             sessionKind: .internalTask)
            return nil
        }
        excludedIdentities[file] = nil
        let displayMetadata = CodexLocalRolloutThreadMetadata(desktopThreadID: metadata.desktopThreadID,
            workingDirectory: metadata.kind == .user ? metadata.workingDirectory : nil)
        return Candidate(fileURL: file, threadID: metadata.threadID, sessionHash: metadata.sessionHash,
            workspaceName: metadata.workspaceName, sessionKind: metadata.kind, metadataKind: metadata.kind,
            title: metadata.subagentIdentity?.title,
            threadMetadata: displayMetadata.isEmpty ? nil : displayMetadata)
    }

    static func readSessionMetadata(
        from fileURL: URL
    ) -> SessionMetadata? {
        guard let line = readMetadataLine(from: fileURL),
              let object = try? JSONSerialization.jsonObject(with: line),
              let envelope = object as? [String: Any],
              envelope["type"] as? String == "session_meta",
              let payload = envelope["payload"] as? [String: Any],
              let id = payload["id"] as? String,
              !id.isEmpty, id.utf8.count <= 1024
        else {
            return nil
        }
        return (
            id,
            CodexActivityPrivacy.hashIdentifier(id),
            CodexActivityPrivacy.workspaceName(
                from: payload["cwd"] as? String
            ),
            CodexActivitySessionKind.classify(metadata: payload),
            CodexActivitySubagentIdentity.decode(payload, expectedThreadID: id),
            payload["originator"] as? String == "Codex Desktop" ? UUID(uuidString: id) : nil,
            (payload["cwd"] as? String).flatMap { $0.hasPrefix("/") && $0.utf8.count <= 4096 ? $0 : nil }
        )
    }

    private static func readMetadataLine(from file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        while data.count < CodexLocalRolloutLineDecoder.maximumLineBytes {
            guard let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty else { return nil }
            data.append(chunk)
            if let newline = data.firstIndex(of: 10) { return Data(data[..<newline]) }
        }
        return nil
    }

    static func isAllowedRollout(
        _ fileURL: URL,
        sessionsURL: URL
    ) -> Bool {
        var fileURL = fileURL
        fileURL.removeAllCachedResourceValues()
        let path = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let root = sessionsURL.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard path.hasPrefix(root), fileURL.pathExtension == "jsonl",
              !path.dropFirst(root.count).split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return false }
        return (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

}

/// The kernel coalesces file notifications. The maintenance loop drains a bounded
/// inbox so a burst of events cannot enqueue work faster than the actor can read it.
final class CodexLocalRolloutFileEvents {
    static let topologyChange = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated
        | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCloned)

    struct Changes {
        var files: [URL: FSEventStreamEventFlags] = [:]
        var database = false
        var rescan = false
        var restartWatch = false
    }

    private final class Inbox {
        let root: URL
        let watchedRoot: String
        let sessions: String
        private let lock = NSLock()
        private var changes = Changes()

        init(root: URL) {
            self.root = root
            watchedRoot = Self.physicalPath(root.path) ?? root.path
            sessions = Self.physicalPath(root.appendingPathComponent("sessions").path) ?? watchedRoot + "/sessions"
        }

        private static func physicalPath(_ path: String) -> String? {
            guard let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }

        func receive(_ path: String, flags: FSEventStreamEventFlags) {
            lock.withLock {
                let lostEvents = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs
                    | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagEventIdsWrapped)
                if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 {
                    changes.restartWatch = true
                }
                let changedSessionDirectory = path.hasPrefix(sessions + "/")
                    && flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
                    && flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed) != 0
                if flags & lostEvents != 0 || path == sessions || changedSessionDirectory {
                    changes.rescan = true
                } else if path == watchedRoot + "/state_5.sqlite" || path == watchedRoot + "/state_5.sqlite-wal" {
                    changes.database = true
                } else if path.hasPrefix(sessions + "/"), path.hasSuffix(".jsonl") {
                    let relative = String(path.dropFirst(sessions.count + 1))
                    let file = root.appendingPathComponent("sessions").appendingPathComponent(relative)
                    changes.files[file, default: 0] |= flags
                    if changes.files.count > 256 {
                        changes.rescan = true
                        changes.files.removeAll()
                    }
                }
            }
        }

        func take() -> Changes {
            lock.withLock {
                let result = changes
                changes = Changes()
                return result
            }
        }
    }

    private let inbox: Inbox
    private let stream: FSEventStreamRef

    init?(root: URL) {
        let inbox = Inbox(root: root)
        let paths = inbox.sessions.hasPrefix(inbox.watchedRoot + "/")
            ? [inbox.watchedRoot] : [inbox.watchedRoot, inbox.sessions]
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(inbox).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                return UnsafeRawPointer(Unmanaged<Inbox>.fromOpaque(pointer).retain().toOpaque())
            }, release: { pointer in
                if let pointer { Unmanaged<Inbox>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            let inbox = Unmanaged<Inbox>.fromOpaque(info).takeUnretainedValue()
            let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for index in 0..<count { inbox.receive(String(cString: paths[index]), flags: flags[index]) }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else {
            return nil
        }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "NotchGauge.CodexRolloutDiscovery", qos: .utility))
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.inbox = inbox
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    func take() -> Changes { inbox.take() }
}
