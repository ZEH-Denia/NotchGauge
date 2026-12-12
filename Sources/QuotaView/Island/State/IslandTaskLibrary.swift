import Foundation
import Combine
import NotchGaugeCore

/// Derived from an admitted session's working directory. Only the digest may
/// enter preferences. Neither a title nor a folder basename establishes identity.
struct IslandTaskProject: Equatable, Sendable {
    let id: String
    let name: String
    static let ungrouped = Self(id: "ungrouped", name: "")

    static func validDirectory(_ value: String?) -> String? {
        guard let value, value.hasPrefix("/"), !value.hasPrefix("//"), value.utf8.count <= 4096,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    // Called off the main actor, never for tool command arguments or remote hosts.
    static func resolve(_ path: String) -> Self {
        guard validDirectory(path) != nil else { return .ungrouped }
        let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        // Foundation can preserve the /tmp or /var symlink in a standardized
        // URL on macOS. Look through it when checking the final directory.
        var directory: ObjCBool = false
        guard folder.path != "/", FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory),
              directory.boolValue, let info = try? folder.resourceValues(forKeys: [.volumeIsLocalKey]),
              info.volumeIsLocal != false else { return .ungrouped }
        func project(_ root: URL) -> Self {
            Self(id: CodexActivityPrivacy.hashIdentifier(root.path), name: String(root.lastPathComponent.prefix(80)))
        }
        var root = folder
        for _ in 0..<64 {
            guard root.path != "/" else { break }
            let marker = root.appendingPathComponent(".git")
            if let attributes = try? marker.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
               attributes.isSymbolicLink == false {
                if attributes.isDirectory == true { return project(root) }
                if let main = mainWorktree(marker) { return project(main) }
                break
            }
            root.deleteLastPathComponent()
        }
        return project(folder)
    }

    private static func mainWorktree(_ marker: URL) -> URL? {
        // A submodule can also have a .git file. Require both the common
        // directory and Git's backlink before associating two checkouts.
        func pointer(_ file: URL, prefix: String = "") -> URL? {
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false,
                  let size = info.fileSize, (1...4096).contains(size),
                  let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? handle.close() }
            guard let bytes = try? handle.read(upToCount: 4097), bytes.count == size,
                  let line = String(data: bytes, encoding: .utf8)?.trimmingCharacters(in: .newlines),
                  line.hasPrefix(prefix) else { return nil }
            let path = String(line.dropFirst(prefix.count))
            guard !path.isEmpty, path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return URL(fileURLWithPath: path, relativeTo: file.deletingLastPathComponent())
                .standardizedFileURL.resolvingSymlinksInPath()
        }
        guard let admin = pointer(marker, prefix: "gitdir: "),
              admin.deletingLastPathComponent().lastPathComponent == "worktrees",
              let common = pointer(admin.appendingPathComponent("commondir")), common.lastPathComponent == ".git",
              common.path == admin.deletingLastPathComponent().deletingLastPathComponent().path,
              pointer(admin.appendingPathComponent("gitdir"))?.path == marker.path else { return nil }
        return common.deletingLastPathComponent()
    }
}

/// Closed set of navigation hints. Never persist arbitrary URLs, hook payloads
/// or terminal commands. Opaque non-UUID destinations remain memory-only.
enum IslandTaskDestination: Codable, Equatable {
    case codex(UUID), claude(UUID), claudeHook(UUID, UUID?, Bool), claudeTerminal(UUID)
    case cursor(UUID), antigravity(UUID), antigravityHook(UUID), terminal(UUID)
    case dsh(UUID), devin(UUID)

    init?(provider: IslandAgentProvider, desktop: UUID?, native: IslandConversationTarget?) {
        if provider == .codex, let desktop { self = .codex(desktop); return }
        guard let native, native.provider == provider else { return nil }
        switch native {
        case .claude(let id): self = .claude(id)
        case .claudeHook(let id, let hint, let terminal): self = .claudeHook(id, hint, terminal)
        case .claudeTerminal(let id): self = .claudeTerminal(id)
        case .cursor(let id): self = .cursor(id)
        case .antigravity(let id): self = .antigravity(id)
        case .antigravityHook(let id): self = .antigravityHook(id)
        case .agentTerminal(_, let id): self = .terminal(id)
        case .dsh(let value), .devin(let value):
            guard let id = UUID(uuidString: value), id.uuidString.lowercased() == value else { return nil }
            self = provider == .dsh ? .dsh(id) : .devin(id)
        }
    }

    func target(for provider: IslandAgentProvider) -> IslandConversationTarget? {
        switch self {
        case .codex: nil
        case .claude(let id): .claude(id)
        case .claudeHook(let id, let hint, let terminal): .claudeHook(id, desktop: hint, terminal: terminal)
        case .claudeTerminal(let id): .claudeTerminal(id)
        case .cursor(let id): .cursor(id)
        case .antigravity(let id): .antigravity(id)
        case .antigravityHook(let id): .antigravityHook(id)
        case .terminal(let id): .agentTerminal(provider, id)
        case .dsh(let id): .dsh(id.uuidString.lowercased())
        case .devin(let id): .devin(id.uuidString.lowercased())
        }
    }
}

struct IslandTaskReceipt: Codable, Equatable, Identifiable {
    let id: String
    let providerID: String
    let endedAt: Date
    let elapsedSeconds: Int?
    let tokens: Int64?
    let isTurnUsage: Bool
    let destination: IslandTaskDestination?

    @MainActor
    init?(task: IslandLiveStore.TaskRecord, provider: IslandAgentProvider) {
        guard task.activityStatus == .completed, let end = task.endedAt else { return nil }
        let turn = task.turnKey ?? String(end.timeIntervalSince1970)
        id = CodexActivityPrivacy.hashIdentifier("\(provider.rawValue):\(task.key):\(turn)")
        providerID = provider.rawValue
        endedAt = end
        elapsedSeconds = task.startedAt.flatMap {
            let duration = end.timeIntervalSince($0)
            return duration >= 0 && duration < Double(Int.max) ? Int(duration) : nil
        }
        tokens = task.turnTokens ?? task.tokens
        isTurnUsage = task.turnTokens != nil || provider.isDevin
        destination = .init(provider: provider, desktop: task.desktopThreadID, native: task.nativeConversation)
    }
}

struct IslandProjectGroup: Identifiable {
    let project: IslandTaskProject
    let count: Int
    let collapsed: Bool
    let needsAttention: Bool
    var id: String { project.id }
}

struct IslandTaskRow: Identifiable {
    let task: CodexMultitaskRenderTask
    var group: IslandProjectGroup?
    var id: Int { task.id }
    var showsCard: Bool { group?.collapsed != true }
    var headerHeight: CGFloat { group == nil ? 0 : 24 }
    func height(cardHeight: @autoclosure () -> CGFloat) -> CGFloat { headerHeight + (showsCard ? cardHeight() : 0) }
}

@MainActor
final class IslandTaskLibrary: ObservableObject {
    static let shared = IslandTaskLibrary(defaults: .standard)
    static let retentionOptions = [0, 1, 24, 72, 168]

    enum Storage {
        static let preferences = "island.taskOrganization.v1"
        static let history = "island.recentCompletions.v1"
    }

    private struct Preferences: Codable {
        var grouped = false
        var collapsed: Set<String> = []
        var pinnedProjects: Set<String> = []
        var pinnedSessions: Set<String> = []
        var aliases: [String: String] = [:]
        var historyHours = 0
        var historyAfter: Date?
    }
    private let defaults: UserDefaults?
    private var preferences: Preferences
    private var directories: [String: String] = [:]
    private var resolved: [String: IslandTaskProject] = [:]
    private var lookup: Task<Void, Never>?
    private var memoryTargets: [String: IslandConversationTarget] = [:]
    private var expiry: Task<Void, Never>?
    @Published private(set) var layoutRevision = 0
    @Published private(set) var history: [IslandTaskReceipt] = []
    @Published private(set) var selectedProject: String?
    private(set) var accessible = false
    var grouped: Bool { preferences.grouped }
    var changesTaskOrder: Bool { accessible && (grouped || !preferences.pinnedSessions.isEmpty) }
    var historyHours: Int { preferences.historyHours }

    init(defaults: UserDefaults? = nil, now: Date = Date()) {
        self.defaults = defaults
        preferences = defaults?.data(forKey: Storage.preferences).flatMap {
            try? JSONDecoder().decode(Preferences.self, from: $0)
        } ?? .init()
        if !Self.retentionOptions.contains(preferences.historyHours) { preferences.historyHours = 0 }
        if let data = defaults?.data(forKey: Storage.history), data.count <= 128 * 1024,
           let receipts = try? JSONDecoder().decode([IslandTaskReceipt].self, from: data) {
            history = receipts
            prune(at: now)
            schedulePruning(now: now)
        }
    }

    private func save(layout: Bool = true) {
        if let data = try? JSONEncoder().encode(preferences) { defaults?.set(data, forKey: Storage.preferences) }
        if layout { layoutRevision &+= 1 }
    }

    func setGrouped(_ enabled: Bool) {
        preferences.grouped = enabled
        selectedProject = nil
        if enabled { resolveDirectories() }
        else { lookup?.cancel(); lookup = nil; resolved.removeAll() }
        save()
    }

    func filter(_ project: String?) {
        selectedProject = project
        if let project { preferences.collapsed.remove(project) }
        save()
    }

    func toggleCollapsed(_ project: String) {
        if !preferences.collapsed.insert(project).inserted { preferences.collapsed.remove(project) }
        save()
    }

    func isPinned(project: String) -> Bool { preferences.pinnedProjects.contains(project) }
    func toggleProjectPin(_ project: String) {
        if !preferences.pinnedProjects.insert(project).inserted { preferences.pinnedProjects.remove(project) }
        save()
    }
    func alias(for project: String) -> String? { preferences.aliases[project] }
    func rename(_ project: String, to value: String) {
        guard Self.isDigest(project) else { return }
        let name = String(value.filter { !$0.isNewline }.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        preferences.aliases[project] = name.isEmpty ? nil : name
        save()
    }

    func isPinned(_ task: CodexMultitaskRenderTask) -> Bool {
        guard let session = task.renderState.taskIdentity?.sessionHash else { return false }
        return preferences.pinnedSessions.contains(session)
    }
    func togglePin(_ task: CodexMultitaskRenderTask) {
        guard let session = task.renderState.taskIdentity?.sessionHash, Self.isDigest(session) else { return }
        if !preferences.pinnedSessions.insert(session).inserted { preferences.pinnedSessions.remove(session) }
        save()
    }
    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func synchronize(accessible: Bool, directories: [String: String]) {
        self.accessible = accessible
        let current = accessible ? directories : [:]
        guard self.directories != current else { return }
        self.directories = current
        let paths = Set(current.values)
        resolved = resolved.filter { paths.contains($0.key) }
        lookup?.cancel()
        resolveDirectories()
        if grouped { layoutRevision &+= 1 }
    }

    private func resolveDirectories() {
        guard accessible, grouped else { return }
        let missing = Set(directories.values).subtracting(resolved.keys)
        guard !missing.isEmpty else { return }
        lookup = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                var results: [String: IslandTaskProject] = [:]
                for path in missing {
                    guard !Task.isCancelled else { break }
                    results[path] = IslandTaskProject.resolve(path)
                }
                return results
            }
            let results = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, self.grouped, self.accessible else { return }
            self.resolved.merge(results) { _, new in new }
            self.layoutRevision &+= 1
        }
    }

    func project(for task: CodexMultitaskRenderTask) -> IslandTaskProject {
        guard accessible, let session = task.renderState.taskIdentity?.sessionHash,
              let path = directories[session], let project = resolved[path] else { return .ungrouped }
        return project
    }

    func rows(_ tasks: [CodexMultitaskRenderTask], attentionOnly: Bool, privacy: Bool,
              applyingFilter: Bool = true) -> [IslandTaskRow] {
        let candidates = attentionOnly ? tasks.filter { IslandBoardState.needsAttention($0) } : tasks
        if privacy || !accessible { return candidates.map { .init(task: $0) } }
        func pinnedFirst(_ cards: [CodexMultitaskRenderTask]) -> [CodexMultitaskRenderTask] {
            if preferences.pinnedSessions.isEmpty { return cards }
            return cards.filter { isPinned($0) } + cards.filter { !isPinned($0) }
        }
        guard grouped else { return pinnedFirst(candidates).map { .init(task: $0) } }
        var order: [String] = [], groups: [String: [CodexMultitaskRenderTask]] = [:]
        for task in candidates {
            let id = project(for: task).id
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(task)
        }
        let filter = applyingFilter && !attentionOnly ? selectedProject.flatMap { groups[$0] == nil ? nil : $0 } : nil
        order = order.filter { isPinned(project: $0) } + order.filter { !isPinned(project: $0) }
        var rows: [IslandTaskRow] = []
        for id in order {
            guard var cards = groups[id] else { continue }
            // A project filter or closed group can never hide a live approval.
            if let filter, filter != id { cards.removeAll { !IslandBoardState.needsAttention($0) } }
            cards = pinnedFirst(cards)
            guard let first = cards.first else { continue }
            let pending = cards.contains { IslandBoardState.needsAttention($0) }
            let header = IslandProjectGroup(project: project(for: first), count: cards.count,
                collapsed: !pending && preferences.collapsed.contains(id), needsAttention: pending)
            rows.append(.init(task: first, group: header))
            if !header.collapsed { rows.append(contentsOf: cards.dropFirst().map { .init(task: $0) }) }
        }
        return rows
    }

    func setRetention(hours: Int, at now: Date = Date()) {
        guard Self.retentionOptions.contains(hours), hours != historyHours else { return }
        if historyHours == 0 || hours == 0 { preferences.historyAfter = now }
        preferences.historyHours = hours
        save(layout: false)
        prune(at: now)
        schedulePruning(now: now)
        objectWillChange.send()
    }

    func clearHistory(at now: Date = Date()) {
        preferences.historyAfter = now
        save(layout: false)
        history.removeAll()
        memoryTargets.removeAll()
        expiry?.cancel()
        defaults?.removeObject(forKey: Storage.history)
    }

    private func retain(_ receipt: IslandTaskReceipt, at now: Date) -> Bool {
        let age = now.timeIntervalSince(receipt.endedAt)
        return historyHours > 0 && age >= 0 && age < Double(historyHours) * 3600
            && receipt.endedAt > (preferences.historyAfter ?? .distantPast)
            && IslandAgentProvider(rawValue: receipt.providerID) != nil && Self.isDigest(receipt.id)
    }

    func record(_ receipt: IslandTaskReceipt, native: IslandConversationTarget?, at now: Date) {
        guard accessible, retain(receipt, at: now) else { return }
        if receipt.destination == nil, let native, native.provider.rawValue == receipt.providerID {
            memoryTargets[receipt.id] = native
        }
        if let existing = history.first(where: { $0.id == receipt.id }), existing == receipt { return }
        var items = history.filter { $0.id != receipt.id && retain($0, at: now) }
        items.append(receipt)
        items.sort { $0.endedAt > $1.endedAt }
        history = Array(items.prefix(100))
        saveHistory()
        schedulePruning(now: now)
    }

    private func schedulePruning(now: Date) {
        expiry?.cancel()
        guard let oldest = history.last, historyHours > 0 else { return }
        let seconds = oldest.endedAt.addingTimeInterval(Double(historyHours) * 3600).timeIntervalSince(now)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, seconds))) } catch { return }
            self?.prune(at: Date())
            self?.schedulePruning(now: Date())
        }
    }

    func prune(at now: Date) {
        guard !history.isEmpty else { return }
        let kept = Array(history.filter { retain($0, at: now) }.prefix(100))
        if kept != history { history = kept; saveHistory() }
    }

    private func saveHistory() {
        let ids = Set(history.map(\.id))
        memoryTargets = memoryTargets.filter { ids.contains($0.key) }
        guard !history.isEmpty else { defaults?.removeObject(forKey: Storage.history); return }
        if let data = try? JSONEncoder().encode(history) { defaults?.set(data, forKey: Storage.history) }
    }

    func conversation(for receipt: IslandTaskReceipt, at now: Date = Date()) -> IslandTaskDetailData? {
        guard accessible, history.contains(receipt), retain(receipt, at: now),
              let provider = IslandAgentProvider(rawValue: receipt.providerID) else { return nil }
        var info = IslandTaskDetailData(entries: [], confirmation: nil, status: .completed, provider: provider)
        if case .codex(let id) = receipt.destination, provider == .codex { info.desktopThreadID = id }
        else { info.nativeConversation = receipt.destination?.target(for: provider) ?? memoryTargets[receipt.id] }
        return info.desktopThreadID == nil && info.nativeConversation == nil ? nil : info
    }

    private struct Undo {
        let id = UUID()
        let deadline: ContinuousClock.Instant
        let action: () -> Void
    }
    @Published private var undos: [Undo] = []
    var canUndo: Bool { undos.last.map { $0.deadline > .now } ?? false }

    func offerUndo(now: ContinuousClock.Instant = .now, _ action: @escaping () -> Void) {
        let item = Undo(deadline: now.advanced(by: .seconds(5)), action: action)
        undos.append(item)
        let id = item.id, deadline = item.deadline
        Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            self?.undos.removeAll { $0.id == id }
        }
    }

    func undo(now: ContinuousClock.Instant = .now) {
        guard let latest = undos.popLast(), latest.deadline > now else { return }
        latest.action()
    }
}

extension IslandBoardState {
    var taskRows: [IslandTaskRow] {
        IslandTaskLibrary.shared.rows(tasks, attentionOnly: attentionOnly, privacy: display?.privacyMode != false)
    }

    var organizedTasks: [CodexMultitaskRenderTask] {
        guard display?.privacyMode == false, IslandTaskLibrary.shared.changesTaskOrder else {
            return attentionOnly ? tasks.filter { Self.needsAttention($0) } : tasks
        }
        return taskRows.compactMap { $0.showsCard ? $0.task : nil }
    }

    func refreshTaskLayout() {
        taskScrollLink.prepareLayoutChange()
        if let detailID, !visibleTasks.contains(where: { $0.id == detailID }) { dismissDetail(); return }
        objectWillChange.send()
        onChange?()
    }
}
