import Foundation
import NotchGaugeCore
import Observation

/// A projection of the existing reads for the island. It never replaces a provider's
/// underlying snapshot, so changing the source cannot change the reset target.
struct IslandUsageSource: Equatable {
    let provider: IslandAgentProvider
    let name: String
    let windows: [CodexQuotaWindowPresentation]
    let updatedAt: Date?
    let accountKey: String?
    let isCurrent: Bool
    var weeklyOnly = false
    var supportsForecast = true
    var dailyQuotaReadings: [CodexDailyQuotaReading] = []

    static let unavailable = IslandUsageSource(provider: .codex, name: "Codex", windows: [], updatedAt: nil,
                                                accountKey: nil, isCurrent: false)

    func availableWindows(at date: Date) -> [CodexQuotaWindowPresentation] {
        guard isCurrent else { return [] }
        return windows.filter { $0.resetsAt.map { $0 > date } ?? true }
    }

    func summary(at date: Date, lowest: Bool) -> CodexQuotaWindowPresentation? {
        let available = availableWindows(at: date)
        return lowest ? available.min { $0.remainingPercent < $1.remainingPercent } : available.first
    }

    static func read(_ display: CodexMultitaskDisplay, now: Date) -> [Self] {
        guard !display.privacyMode, display.visible else { return [] }
        var result: [Self] = []
        func append(_ provider: IslandAgentProvider, _ windows: [CodexQuotaWindowPresentation],
                    updatedAt: Date?, key: String?, current: Bool, name: String? = nil, weeklyOnly: Bool = false,
                    supportsForecast: Bool = true, dailyQuotaReadings: [CodexDailyQuotaReading] = []) {
            let age = updatedAt.map { now.timeIntervalSince($0) }
            let fresh = age.map { (0...IslandUsageHistory.maximumGap).contains($0) } ?? false
            result.append(Self(provider: provider, name: name ?? provider.quotaName,
                windows: windows.filter { (0...100).contains($0.remainingPercent) },
                updatedAt: updatedAt, accountKey: key, isCurrent: current && fresh, weeklyOnly: weeklyOnly,
                supportsForecast: supportsForecast, dailyQuotaReadings: dailyQuotaReadings))
        }
        let codex = display.usageSnapshot
        append(.codex, codex?.quotaWindows ?? [], updatedAt: codex?.lastUpdatedAt, key: codex?.quotaAccountKey,
               current: display.usageState.isCurrent, weeklyOnly: codex?.hasWeeklyOnlyQuota == true,
               dailyQuotaReadings: codex?.dailyQuotaReadings ?? [])
        if let claude = display.claudeUsage {
            let snapshot = claude.presentation
            append(.claudeCode, snapshot.quotaWindows, updatedAt: snapshot.lastUpdatedAt, key: snapshot.quotaAccountKey,
                   current: claude.quotaState == .available)
        }
        func window(_ title: String, _ percent: Int, _ reset: Date?, group: Int = 0) -> CodexQuotaWindowPresentation {
            CodexQuotaWindowPresentation(id: EntityID(rawValue: "\(group).\(title)"),
                usedPercent: 100 - min(100, max(0, percent)), remainingPercent: percent,
                windowDurationMinutes: nil, resetsAt: reset, sourceTitle: title)
        }
        if let usage = display.antigravityUsage {
            let windows = usage.account?.windows.map { window($0.title, $0.remaining, $0.resetsAt) } ?? []
            append(.antigravity, windows, updatedAt: usage.account?.updatedAt, key: nil, current: usage.account != nil)
        }
        for provider in IslandAgentProvider.allCases {
            guard let state = display.agentQuotas[provider] else { continue }
            let report = state.report
            var windows = report?.windows.map { window($0.title, $0.remaining, $0.resetsAt) } ?? []
            // Per-account rows have no verified scope. Keep names inside the usage page.
            for (index, account) in (report?.accounts ?? []).enumerated() {
                windows += account.windows.map { window($0.title, $0.remaining, $0.resetsAt, group: index + 1) }
            }
            let current: Bool
            if case .current = state { current = true } else { current = false }
            // DSH can switch between Magpie and a direct DeepSeek account.
            // Only the live report identifies which backend produced these windows.
            let isMagpie = report?.provider == "magpie"
            let name = isMagpie ? "Magpie" : provider.quotaName
            append(provider, windows, updatedAt: report?.updatedAt, key: report?.accounts.isEmpty == true ? report?.quotaAccountKey : nil,
                   current: current, name: name, supportsForecast: !isMagpie)
        }
        return result
    }
}

struct IslandUsageNotice: Equatable {
    enum Kind { case low, recovered }
    let kind: Kind
    let source: String
    let provider: IslandAgentProvider
    let window: CodexQuotaWindowPresentation
    let observedAt: Date

    func title(_ copy: AppCopy) -> String {
        let status = kind == .low ? copy.text("额度偏低", "Low quota") : copy.text("额度已恢复", "Quota recovered")
        return "\(source) · \(window.quotaTitle(copy: copy)) · \(status) \(window.remainingPercent)%"
    }
}

struct IslandUsageForecastResult: Equatable {
    enum State: Equatable {
        case stale, accountUnknown, resetUnknown, expired, sampling, unchanged, singleDecrease, exhausted, measured
    }
    let state: State
    var span: TimeInterval?
    var hourly: Double?
    var depletion: Date?
    var runway: TimeInterval?

    enum Pace { case normal, fast, atRisk }

    func pace(daily: IslandUsageHistory.DailyUsage?) -> Pace? {
        switch state {
        case .expired, .stale, .accountUnknown, .resetUnknown: return nil
        case .exhausted: return .atRisk
        default: break
        }
        if depletion != nil { return .atRisk }
        if let daily { return daily.balance < 0 ? .fast : .normal }
        return state == .measured ? .normal : nil
    }
}

/// Only actual sample timestamps enter this ledger. No timer ticks, synthetic
/// zeroes, credentials or account identifiers are written to disk.
struct IslandUsageHistory {
    struct DailyUsage {
        let since: Date
        let through: Date
        let initial: Int
        let remaining: Int
        var actual: Int { initial - remaining }
        let recommended: Double
        let endsAtReset: Bool

        // Keep the signed difference in percentage points, even when the bar is full.
        var balance: Double { recommended - Double(actual) }
        var progress: Double {
            guard recommended > 0 else { return 0 }
            return min(1, max(0, Double(actual) / recommended))
        }
    }
    static let maximumGap: TimeInterval = 15 * 60
    static let minimumSpan: TimeInterval = 5 * 60
    private struct Key: Hashable {
        let provider: IslandAgentProvider
        let account: String
        let window: EntityID
        let duration: Int?
    }
    private struct Sample {
        let date: Date
        let remaining: Int
    }
    private struct Series {
        var resetsAt: Date
        var observations: [Sample] = []
        var dayStart: Sample?
        var lastIncrease: Date?
        var threshold: Int?
        var isLow = false
        var lastNotice: IslandUsageNotice?
    }
    private var series: [Key: Series] = [:]

    private func key(_ source: IslandUsageSource, _ window: CodexQuotaWindowPresentation) -> Key? {
        guard source.supportsForecast, let account = source.accountKey, !account.isEmpty,
              source.windows.filter({ $0.id == window.id }).count == 1 else { return nil }
        return Key(provider: source.provider, account: account, window: window.id, duration: window.windowDurationMinutes)
    }

    mutating func record(_ sources: [IslandUsageSource], now: Date, threshold: Int?, snoozed: Bool,
                         calendar: Calendar = .autoupdatingCurrent) -> [IslandUsageNotice] {
        var notices: [IslandUsageNotice] = []
        var active = Set<Key>()
        for source in sources {
            for window in source.windows {
                guard let id = key(source, window), let timestamp = source.updatedAt, let reset = window.resetsAt else { continue }
                active.insert(id)
                guard source.isCurrent, timestamp <= now, timestamp < reset, now < reset,
                      now.timeIntervalSince(timestamp) <= Self.maximumGap else { continue }

                var entry = series[id] ?? Series(resetsAt: reset)
                let previous = entry.observations.last
                if let previous, timestamp < previous.date { continue }
                if entry.threshold != threshold {
                    entry.threshold = threshold
                    entry.isLow = false
                    entry.lastNotice = nil
                }
                if let previous, timestamp == previous.date {
                    series[id] = entry
                    continue
                }

                let gap = previous.map { timestamp.timeIntervalSince($0.date) > Self.maximumGap } ?? false
                if let threshold {
                    let low = window.remainingPercent <= threshold
                    if low != entry.isLow, !snoozed, low || !gap {
                        let notice = IslandUsageNotice(kind: low ? .low : .recovered, source: source.name,
                            provider: source.provider, window: window, observedAt: timestamp)
                        entry.lastNotice = notice
                        notices.append(notice)
                    }
                    entry.isLow = low
                }

                // A gap breaks the rate, but the net difference between two
                // verified readings in the same window is still observable.
                let increased = previous.map { window.remainingPercent > $0.remaining } ?? false
                if reset != entry.resetsAt || increased {
                    entry.dayStart = nil
                    entry.lastIncrease = reset == entry.resetsAt ? timestamp : nil
                }
                if gap || reset != entry.resetsAt || increased {
                    entry.observations.removeAll(keepingCapacity: true)
                    entry.resetsAt = reset
                }
                let sample = Sample(date: timestamp, remaining: window.remainingPercent)
                if entry.dayStart.map({ !calendar.isDate($0.date, inSameDayAs: timestamp) }) ?? true {
                    entry.dayStart = sample
                }
                if source.provider == .codex, let first = entry.dayStart,
                   let local = source.dailyQuotaReadings.first(where: {
                       $0.minutes == window.windowDurationMinutes && $0.resetsAt == reset
                   }), local.date < first.date, local.date >= (entry.lastIncrease ?? .distantPast),
                   calendar.isDate(local.date, inSameDayAs: timestamp), (first.remaining...100).contains(local.remaining) {
                    entry.dayStart = Sample(date: local.date, remaining: local.remaining)
                }
                entry.observations.append(sample)
                // Keep a full local day, including the longer day at a fall DST transition.
                entry.observations.removeAll { timestamp.timeIntervalSince($0.date) > 25 * 3_600 }
                if entry.observations.count > 1_501 { entry.observations.removeFirst(entry.observations.count - 1_501) }
                series[id] = entry
            }
        }
        series = series.filter { active.contains($0.key) }
        return notices
    }

    func lastNotice(for source: IslandUsageSource, window: CodexQuotaWindowPresentation) -> IslandUsageNotice? {
        key(source, window).flatMap { series[$0]?.lastNotice }
    }

    func dailyUsage(for source: IslandUsageSource, window: CodexQuotaWindowPresentation, now: Date,
                    calendar: Calendar = .autoupdatingCurrent) -> DailyUsage? {
        guard source.isCurrent, let id = key(source, window), let entry = series[id],
              entry.resetsAt == window.resetsAt, entry.resetsAt > now,
              let today = calendar.dateInterval(of: .day, for: now),
              let first = entry.dayStart, first.date >= today.start,
              let last = entry.observations.last, last.date == source.updatedAt, last.remaining == window.remainingPercent,
              last.date > first.date, (0...Self.maximumGap).contains(now.timeIntervalSince(last.date)) else { return nil }
        let untilReset = entry.resetsAt.timeIntervalSince(first.date)
        let todayInWindow = min(today.end, entry.resetsAt).timeIntervalSince(first.date)
        return DailyUsage(since: first.date, through: last.date, initial: first.remaining, remaining: last.remaining,
                          recommended: Double(first.remaining) * todayInWindow / untilReset,
                          endsAtReset: entry.resetsAt <= today.end)
    }

    // Use disjoint periods so a burst is counted only once. Until the older
    // period itself contains two drops, stick with the full observed slope.
    private func hourlyRate(_ samples: [Sample], first: Sample, last: Sample, shortWindow: Bool) -> Double {
        let elapsed = last.date.timeIntervalSince(first.date)
        let overall = Double(first.remaining - last.remaining) * 3_600 / elapsed
        let recentSpan = min(elapsed / 3, shortWindow ? 900 : 3_600)
        guard recentSpan >= Self.minimumSpan,
              let split = samples.last(where: { last.date.timeIntervalSince($0.date) >= recentSpan }),
              split.date.timeIntervalSince(first.date) >= 2 * Self.minimumSpan,
              samples.contains(where: { $0.remaining < first.remaining && $0.remaining > split.remaining })
        else { return overall }

        let baseline = Double(first.remaining - split.remaining) * 3_600 / split.date.timeIntervalSince(first.date)
        let recent = Double(split.remaining - last.remaining) * 3_600 / last.date.timeIntervalSince(split.date)
        // Cap the effect on the projection, never on the recorded daily usage.
        return 0.65 * baseline + 0.35 * min(recent, 2 * baseline)
    }

    func forecast(for source: IslandUsageSource, window: CodexQuotaWindowPresentation, now: Date) -> IslandUsageForecastResult {
        guard let reset = window.resetsAt else { return .init(state: .resetUnknown) }
        guard reset > now else { return .init(state: .expired) }
        guard source.isCurrent, let timestamp = source.updatedAt,
              (0...Self.maximumGap).contains(now.timeIntervalSince(timestamp)) else { return .init(state: .stale) }
        guard let id = key(source, window) else { return .init(state: .accountUnknown) }
        guard window.remainingPercent > 0 else { return .init(state: .exhausted) }
        let shortWindow = window.windowDurationMinutes == 300
        let lookback: TimeInterval = shortWindow ? 3_600 : 86_400
        guard let entry = series[id], entry.resetsAt == reset,
              let first = entry.observations.first(where: { timestamp.timeIntervalSince($0.date) <= lookback }),
              let last = entry.observations.last, last.date == timestamp, last.remaining == window.remainingPercent,
              last.date.timeIntervalSince(first.date) >= Self.minimumSpan else { return .init(state: .sampling) }
        let elapsed = last.date.timeIntervalSince(first.date)
        let used = Double(first.remaining - last.remaining)
        let remaining = Double(last.remaining)
        guard used > 0 else { return .init(state: .unchanged, span: elapsed) }
        // Readings are integral and monotone within the continuous segment.
        // An intermediate value confirms two distinct drops within the lookback.
        guard used >= 2, entry.observations.contains(where: {
            $0.remaining < first.remaining && $0.remaining > last.remaining
        }) else { return .init(state: .singleDecrease, span: elapsed) }
        let hourly = hourlyRate(entry.observations, first: first, last: last, shortWindow: shortWindow)
        let depletion = last.date.addingTimeInterval(remaining * 3_600 / hourly)
        guard depletion > now else { return .init(state: .stale) }
        return .init(state: .measured, span: elapsed, hourly: hourly,
            depletion: depletion < reset ? depletion : nil,
            runway: min(reset, depletion).timeIntervalSince(now))
    }
}

@MainActor
@Observable
final class IslandUsageInsights {
    static let shared = IslandUsageInsights(preferences: .shared)
    static let rotationInterval: TimeInterval = 10
    let preferences: IslandUsagePreferences
    private(set) var sources: [IslandUsageSource] = []
    private(set) var selected: IslandAgentProvider = .codex
    private(set) var manualSelection: IslandAgentProvider?
    private(set) var notice: IslandUsageNotice?
    @ObservationIgnored private(set) var history = IslandUsageHistory()
    @ObservationIgnored private var previousMode: IslandUsagePreferences.Source?
    @ObservationIgnored private var rotatedAt: Date?
    @ObservationIgnored private var pending: [IslandUsageNotice] = []
    @ObservationIgnored private var shownAt: Date?

    init(preferences: IslandUsagePreferences) {
        self.preferences = preferences
    }

    func source(for provider: IslandAgentProvider) -> IslandUsageSource? {
        sources.first { $0.provider == provider }
    }

    func choose(_ provider: IslandAgentProvider) {
        guard source(for: provider) != nil else { return }
        if preferences.source == .fixed {
            preferences.fixedProvider = provider
        } else {
            manualSelection = provider
        }
        selected = provider
    }

    func resumeAutomatic() {
        manualSelection = nil
        rotatedAt = nil
    }

    func update(_ display: inout CodexMultitaskDisplay, now: Date, snoozed: Bool, browsing: Bool, resetting: Bool) {
        let newSources = IslandUsageSource.read(display, now: now)
        if newSources != sources { sources = newSources }
        guard !sources.isEmpty else {
            if display.privacyMode {
                display.remainingPercent = nil
                display.quotaResetsAt = nil
                display.weeklyRemainingPercent = nil
            }
            history = IslandUsageHistory()
            clearNotices()
            resumeAutomatic()
            if selected != .codex { selected = .codex }
            return
        }
        updateHistory(now: now, snoozed: snoozed)
        if preferences.source != previousMode {
            previousMode = preferences.source
            resumeAutomatic()
        }
        if let manualSelection, source(for: manualSelection) == nil { resumeAutomatic() }
        if !resetting {
            let target = manualSelection ?? automaticSource(display, now: now, browsing: browsing)
            if selected != target { selected = target }
        }
        let source = source(for: selected) ?? .unavailable
        // Some presenters supply an explicit Codex percentage without the full
        // snapshot. Never apply it to any other agent or a failed/stale read.
        if selected == .codex, display.usageSnapshot == nil, display.usageState == .loading { return }
        let window = source.summary(at: now, lowest: preferences.source == .lowest && manualSelection == nil)
        display.remainingPercent = window?.remainingPercent
        display.quotaResetsAt = window?.resetsAt ?? source.windows.first?.resetsAt.flatMap { $0 <= now ? $0 : nil }
        display.weeklyRemainingPercent = source.availableWindows(at: now).first(where: \.isWeekly)?.remainingPercent
    }

    private func automaticSource(_ display: CodexMultitaskDisplay, now: Date, browsing: Bool) -> IslandAgentProvider {
        let fixed = source(for: preferences.fixedProvider) == nil ? IslandAgentProvider.codex : preferences.fixedProvider
        if preferences.source == .fixed { return fixed }
        let live = sources.compactMap { source -> (IslandAgentProvider, Int)? in
            guard let minimum = source.summary(at: now, lowest: true) else { return nil }
            return (source.provider, minimum.remainingPercent)
        }
        guard let first = live.first else { return fixed }
        switch preferences.source {
        case .fixed: return fixed
        case .active:
            let active = display.state.tasks.filter { IslandBoardState.isRunning($0) || IslandBoardState.needsAttention($0) }
            let ordered = active.filter { $0.id == display.state.selectedID } + active.filter { $0.id != display.state.selectedID }
            for task in ordered {
                let candidate = task.provider.isDevin ? IslandAgentProvider.devinDesktop : task.provider
                if live.contains(where: { $0.0 == candidate }) { return candidate }
            }
            return live.contains(where: { $0.0 == selected }) ? selected : first.0
        case .lowest:
            return live.min { $0.1 < $1.1 }?.0 ?? first.0
        case .rotate:
            guard let index = live.firstIndex(where: { $0.0 == selected }) else {
                rotatedAt = now
                return first.0
            }
            guard !browsing, let rotatedAt, rotatedAt <= now else {
                self.rotatedAt = now
                return selected
            }
            guard now.timeIntervalSince(rotatedAt) >= Self.rotationInterval else { return selected }
            self.rotatedAt = now
            return live[(index + 1) % live.count].0
        }
    }

    private func clearNotices() {
        pending.removeAll()
        shownAt = nil
        if notice != nil { notice = nil }
    }

    private func updateHistory(now: Date, snoozed: Bool) {
        guard preferences.needsSamples else {
            history = IslandUsageHistory()
            clearNotices()
            return
        }
        let threshold = preferences.alertsEnabled ? preferences.threshold : nil
        let changes = history.record(sources, now: now, threshold: threshold, snoozed: snoozed)
        guard threshold != nil, !snoozed else { clearNotices(); return }
        func valid(_ value: IslandUsageNotice) -> Bool {
            guard let source = source(for: value.provider), source.isCurrent,
                  let window = source.availableWindows(at: now).first(where: { $0.id == value.window.id }) else { return false }
            return history.lastNotice(for: source, window: window) == value
        }
        pending.removeAll { !valid($0) }
        pending += changes
        if let notice, let shownAt, valid(notice), (0..<5).contains(now.timeIntervalSince(shownAt)) { return }
        let next = pending.isEmpty ? nil : pending.removeFirst()
        if notice != next { notice = next }
        shownAt = next == nil ? nil : now
    }
}

extension IslandBoardState {
    var usageInsights: IslandUsageInsights { .shared }
    var displayedQuota: IslandUsageSource { usageInsights.source(for: usageProvider) ?? .unavailable }

    func synchronizeUsage(_ display: inout CodexMultitaskDisplay, now: Date, snoozed: Bool) {
        usageInsights.update(&display, now: now, snoozed: snoozed,
                             browsing: showsUsage, resetting: showsReset || resetTransitionInFlight)
        if usageProvider != usageInsights.selected { usageProvider = usageInsights.selected }
    }

    func chooseUsageProvider(_ provider: IslandAgentProvider) {
        guard !showsReset, !resetTransitionInFlight, display?.privacyMode == false else { return }
        usageInsights.choose(provider)
        if usageProvider != usageInsights.selected { usageProvider = usageInsights.selected }
        onChange?()
    }

    var usageHelp: String {
        let copy = AppCopy(language: language)
        guard display?.privacyMode == false else { return copy.text("隐私模式已开启", "Privacy mode is on") }
        let source = displayedQuota
        let preferences = usageInsights.preferences
        let now = floatingUsageClock.now
        var lines = [source.name]
        if preferences.source == .fixed && source.provider != preferences.fixedProvider {
            lines.append(copy.text("固定来源未接入，暂时显示 Codex。", "Fixed source unavailable. Showing Codex for now."))
        }
        if let window = source.summary(at: now, lowest: preferences.source == .lowest && usageInsights.manualSelection == nil) {
            lines.append("\(window.quotaTitle(copy: copy)) · \(window.remainingPercent)% · \(copy.quotaResetStatus(until: window.resetsAt, now: now))")
        } else {
            lines.append(copy.text("暂无当前额度", "No current quota"))
        }
        if let updatedAt = source.updatedAt {
            lines.append(copy.quotaFreshness(updatedAt, now: now, stale: !source.isCurrent)
                + " · " + updatedAt.formatted(date: .abbreviated, time: .shortened))
        }
        return lines.joined(separator: "\n")
    }
}
