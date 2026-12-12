import AppKit
import Combine
import SwiftUI

enum IslandQuietPeriod: CaseIterable {
    case fifteenMinutes, oneHour, tomorrow

    func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteenMinutes: now.addingTimeInterval(15 * 60)
        case .oneHour: now.addingTimeInterval(60 * 60)
        case .tomorrow: calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(24 * 60 * 60)
        }
    }

    func title(copy: AppCopy) -> String {
        switch self {
        case .fifteenMinutes: copy.text("15 分钟", "15 minutes")
        case .oneHour: copy.text("1 小时", "1 hour")
        case .tomorrow: copy.text("至明日", "Until tomorrow")
        }
    }
}

enum IslandPopupEvent: String, CaseIterable {
    case newTask, completion, request

    func title(copy: AppCopy) -> String {
        switch self {
        case .newTask: copy.text("新任务轻提示", "New task preview")
        case .completion: copy.text("完成时短暂展开", "Briefly show completions")
        case .request: copy.text("待确认时保持展开", "Keep pending requests open")
        }
    }
}

@MainActor
final class IslandAttentionController: NSObject, ObservableObject {
    static let shared = IslandAttentionController()

    private enum Key {
        static let popups = "preferences.island.popupEvents"
        static let requestsOnly = "preferences.island.requestsOnly"
        static let quietUntil = "preferences.island.quietUntil"
        static let shortcuts = "preferences.island.globalShortcuts"
    }

    @Published var popups: Set<IslandPopupEvent> {
        didSet {
            defaults.set(popups.map(\.rawValue).sorted(), forKey: Key.popups)
            updateBoard()
        }
    }
    @Published var requestsOnly: Bool {
        didSet {
            defaults.set(requestsOnly, forKey: Key.requestsOnly)
            updateBoard()
        }
    }
    @Published var focusOnly = false {
        didSet { if oldValue != focusOnly { updateBoard() } }
    }
    var effectivePopups: Set<IslandPopupEvent> { requestsOnly || focusOnly ? [.request] : popups }
    @Published private(set) var quietUntil: Date?
    @Published var shortcuts: Set<IslandShortcutAction> {
        didSet {
            defaults.set(shortcuts.map { Int($0.rawValue) }.sorted(), forKey: Key.shortcuts)
            updateShortcuts()
        }
    }
    @Published private(set) var failedShortcuts: Set<IslandShortcutAction> = []

    typealias Register = (Set<IslandShortcutAction>, @escaping (IslandShortcutAction) -> Void) -> Set<IslandShortcutAction>
    private let register: Register
    private let defaults: UserDefaults
    private weak var board: IslandBoardState?
    private var expiration: Timer?
    private var visibility: AnyCancellable?
    private var canUseShortcuts = false
    private var registration: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, register: Register? = nil) {
        self.defaults = defaults
        self.register = register ?? { IslandGlobalShortcuts.shared.register($0, perform: $1) }
        popups = Set(defaults.stringArray(forKey: Key.popups)?.compactMap(IslandPopupEvent.init(rawValue:))
            ?? IslandPopupEvent.allCases)
        requestsOnly = defaults.bool(forKey: Key.requestsOnly)
        quietUntil = defaults.object(forKey: Key.quietUntil) as? Date
        shortcuts = Set((defaults.array(forKey: Key.shortcuts) as? [Int] ?? []).compactMap {
            UInt32(exactly: $0).flatMap(IslandShortcutAction.init(rawValue:))
        })
        super.init()
    }

    func start(board: IslandBoardState) {
        if self.board != nil { stop() }
        self.board = board
        reconcileExpiry()
        visibility = board.$display.map { $0?.visible == true && $0?.privacyMode != true }
            .removeDuplicates()
            .sink { [weak self] visible in
                self?.canUseShortcuts = visible
                self?.updateShortcuts()
            }
    }

    func stop() {
        visibility = nil
        canUseShortcuts = false
        updateShortcuts()
        stopExpiration()
        board = nil
    }

    func reset() {
        shortcuts = []
        popups = Set(IslandPopupEvent.allCases)
        requestsOnly = false
        cancelSnooze()
    }

    func isSnoozed(at now: Date = Date()) -> Bool { quietUntil.map { now < $0 } ?? false }

    func snooze(_ period: IslandQuietPeriod, now: Date = Date()) {
        quietUntil = period.end(from: now)
        defaults.set(quietUntil, forKey: Key.quietUntil)
        reconcileExpiry(at: now)
    }

    func cancelSnooze() {
        quietUntil = nil
        defaults.removeObject(forKey: Key.quietUntil)
        stopExpiration()
        updateBoard()
    }

    private func stopExpiration() {
        expiration?.invalidate()
        expiration = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: .NSSystemClockDidChange, object: nil)
    }

    @objc nonisolated private func clockChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, board != nil else { return }
            reconcileExpiry()
        }
    }

    func reconcileExpiry(at now: Date = Date()) {
        stopExpiration()
        if let quietUntil {
            if quietUntil <= now {
                self.quietUntil = nil
                defaults.removeObject(forKey: Key.quietUntil)
            } else if board != nil {
                // One wall-clock deadline, including sleep and clock changes. No periodic polling.
                let timer = Timer(fire: quietUntil, interval: 0, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reconcileExpiry() }
                }
                expiration = timer
                RunLoop.main.add(timer, forMode: .common)
                NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clockChanged),
                    name: NSWorkspace.didWakeNotification, object: nil)
                NotificationCenter.default.addObserver(self, selector: #selector(clockChanged),
                    name: .NSSystemClockDidChange, object: nil)
            }
        }
        updateBoard(at: now)
    }

    private func updateBoard(at now: Date = Date()) {
        board?.setAttentionOptions(effectivePopups, snoozed: isSnoozed(at: now))
    }

    func updateShortcuts() {
        registration?.cancel()
        registration = nil
        guard canUseShortcuts, !shortcuts.isEmpty else {
            _ = register([]) { _ in }
            failedShortcuts = []
            return
        }
        // Leave the settings switch responsive and publish registration errors inline.
        registration = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self else { return }
            failedShortcuts = register(shortcuts) { [weak self] action in
                guard let self, canUseShortcuts, shortcuts.contains(action) else { return }
                board?.performShortcut(action)
            }
        }
    }
}

/// Only a mounted pending card ticks. The board and its layout are never invalidated by the clock.
struct IslandAttentionElapsed: View {
    let since: Date
    let language: AppPreferences.Language

    static func duration(since: Date, at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let duration = Self.duration(since: since, at: context.date)
            Text(AppCopy(language: language).text("已等待 \(duration)", "Waiting \(duration)"))
                .lineLimit(1).monospacedDigit()
        }
    }
}
